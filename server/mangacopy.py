"""manga-copy 站点解析：章节页 -> 图片 URL 列表。

页面里的 contentKey 结构：前 16 个字符是 IV（UTF-8），后面的十六进制是
AES-128-CBC 密文，密钥是页面里的 cct（UTF-8，16 字节），解密后是 JSON 数组，
每项 {"url": ...} 是一页漫画原图的地址。

依赖：requests（可选，没有则用 urllib）、pycryptodome。
"""

import base64
import http.client
import json
import os
import re
import ssl
import threading
import time
import urllib.parse
import urllib.request

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)
SITE_HOST_SUFFIXES = (
    "manga-copy.com",
    "mangacopy.com",
    "copymanga.tv",
    "copy-manga.com",
    "copy20.com",
    "2025copy.com",
    "2026copy.com",
)
IMAGE_HOST_SUFFIXES = (
    "mangafunb.fun",
    "mangafuna.xyz",
    "rsc.cdn77.org",
    "mangacopy.com",
    "manga-copy.com",
)


def _get_proxy() -> str | None:
    """代理地址：环境变量优先；不主动用 Windows 注册表里的系统代理，
    避免代理软件已关闭/节点失效时连不上（直连失败时仍会回退尝试）。"""
    for env in ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"):
        v = os.environ.get(env)
        if v:
            return v
    return None


_tls = threading.local()


def _conns() -> dict:
    d = getattr(_tls, "conns", None)
    if d is None:
        d = {}
        _tls.conns = d
    return d


def _make_conn(u: urllib.parse.SplitResult, mode: str, timeout: int, proxy: str | None):
    host = u.hostname
    port = u.port or (443 if u.scheme == "https" else 80)
    if mode == "proxy" and proxy:
        pu = urllib.parse.urlsplit(proxy)
        p_host, p_port = pu.hostname, pu.port or (443 if pu.scheme == "https" else 80)
        if u.scheme == "https":
            c = http.client.HTTPSConnection(p_host, p_port, timeout=timeout,
                                            context=ssl.create_default_context())
        else:
            c = http.client.HTTPConnection(p_host, p_port, timeout=timeout)
        c.set_tunnel(host, port)
        return c
    if u.scheme == "https":
        return http.client.HTTPSConnection(host, port, timeout=timeout,
                                           context=ssl.create_default_context())
    return http.client.HTTPConnection(host, port, timeout=timeout)


def _fetch(url: str, headers: dict, timeout: int = 30, retries: int = 3,
           max_redirects: int = 4) -> tuple[bytes, dict]:
    """带连接复用、直连优先/代理回退、自动重试的 GET。"""
    proxy = _get_proxy()
    modes = ["direct"] + (["proxy"] if proxy else [])
    last_err = None
    for attempt in range(retries):
        for mode in modes:
            u = urllib.parse.urlsplit(url)
            key = (mode, u.scheme, u.hostname, u.port)
            conns = _conns()
            conn = conns.get(key)
            try:
                if conn is None:
                    conn = _make_conn(u, mode, timeout, proxy)
                    conns[key] = conn
                path = u.path or "/"
                if u.query:
                    path += "?" + u.query
                req_headers = dict(headers)
                req_headers.setdefault("Connection", "keep-alive")
                conn.request("GET", path, headers=req_headers)
                resp = conn.getresponse()
                if resp.status in (301, 302, 303, 307, 308):
                    loc = resp.getheader("Location")
                    resp.read()
                    if loc and max_redirects > 0:
                        return _fetch(urllib.parse.urljoin(url, loc), headers, timeout,
                                      retries, max_redirects - 1)
                    raise RuntimeError("重定向次数过多")
                if resp.status >= 400:
                    body = resp.read(200)
                    raise RuntimeError(f"HTTP {resp.status}: {body[:100]!r}")
                data = resp.read()
                return data, {k.lower(): v for k, v in resp.getheaders()}
            except Exception as ex:  # noqa: BLE001
                last_err = ex
                old = conns.pop(key, None)
                if old is not None:
                    try:
                        old.close()
                    except Exception:
                        pass
                if mode == "direct" and proxy:
                    continue  # 直连失败，换代理再试
        time.sleep(0.4 * (attempt + 1))
    raise RuntimeError(f"网络请求失败（已重试 {retries} 次）: {last_err}")


def fetch_text(url: str, timeout: int = 30, referer: str | None = None) -> str:
    headers = {
        "User-Agent": USER_AGENT,
        "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        "Accept-Language": "zh-CN,zh;q=0.9,zh-TW;q=0.8,ja;q=0.7",
    }
    if referer:
        headers["Referer"] = referer
    raw, hdrs = _fetch(url, headers, timeout=timeout)
    charset = "utf-8"
    ct = hdrs.get("content-type", "")
    m = re.search(r"charset=([\w-]+)", ct, re.I)
    if m:
        charset = m.group(1)
    return raw.decode(charset, errors="replace")


def is_chapter_url(url: str) -> bool:
    try:
        u = urllib.parse.urlsplit(url)
    except ValueError:
        return False
    if not any(u.hostname == s or u.hostname.endswith("." + s) for s in SITE_HOST_SUFFIXES):
        return False
    return "/comic/" in u.path and "/chapter/" in u.path


def _aes_decrypt(key: bytes, iv: bytes, data: bytes) -> bytes:
    try:
        from Crypto.Cipher import AES
    except ImportError as ex:  # noqa: F811
        raise RuntimeError("缺少 pycryptodome：先执行 pip install pycryptodome") from ex
    cipher = AES.new(key, AES.MODE_CBC, iv)
    plain = cipher.decrypt(data)
    pad = plain[-1]
    if 1 <= pad <= 16 and plain[-pad:] == bytes([pad]) * pad:
        plain = plain[:-pad]
    return plain


def _decrypt_content_key(cct: str, content_key: str) -> list[dict]:
    if len(content_key) <= 16:
        raise ValueError("contentKey 结构不符合预期")
    iv = content_key[:16].encode("utf-8")
    try:
        data = bytes.fromhex(content_key[16:])
    except ValueError:
        data = base64.b64decode(content_key[16:])
    key = cct.encode("utf-8")
    plain = _aes_decrypt(key, iv, data)
    text = plain.decode("utf-8")
    items = json.loads(text)
    if isinstance(items, dict):
        # 某些版本可能是 {"list": [...]}
        for k in ("list", "data", "items", "urls"):
            if isinstance(items.get(k), list):
                items = items[k]
                break
    return items if isinstance(items, list) else []


def parse_chapter_html(html: str) -> dict:
    """从章节页 HTML 解出页面信息。"""
    m_cct = re.search(r"var\s+cct\s*=\s*'([^']*)'", html) or re.search(r'var\s+cct\s*=\s*"([^"]*)"', html)
    m_ck = re.search(r"var\s+contentKey\s*=\s*'([^']*)'", html) or re.search(
        r'var\s+contentKey\s*=\s*"([^"]*)"', html
    )
    if not m_cct or not m_ck:
        raise ValueError("页面里没有找到 cct / contentKey，可能不是章节页或站点已改版")

    cct = m_cct.group(1)
    content_key = m_ck.group(1)
    items = _decrypt_content_key(cct, content_key)
    urls: list[str] = []
    for it in items:
        if isinstance(it, dict):
            u = it.get("url") or it.get("src")
            if u:
                urls.append(u)
        elif isinstance(it, str):
            urls.append(it)
    return {
        "cct": cct,
        "urls": urls,
    }


def clean_title(title: str) -> str:
    """把站点标题整理成简洁书名/话数。"""
    title = re.sub(r"\s+", " ", title or "").strip()
    if not title:
        return ""
    parts = [p.strip() for p in title.split(" - ") if p.strip()]
    head = parts[0] if parts else title
    bits = [b.strip() for b in head.split("-") if b.strip()]
    if len(bits) >= 2 and bits[1].startswith(bits[0]):
        return bits[0]
    if len(bits) >= 2:
        return f"{bits[0]} - {bits[1]}"
    if len(parts) >= 2:
        return f"{parts[0]} - {parts[1]}"
    return head or title


def parse_title(html: str) -> str:
    m = re.search(r"<title[^>]*>(.*?)</title>", html, re.S | re.I)
    if not m:
        return ""
    return clean_title(m.group(1))


def get_chapter_info(chapter_url: str) -> dict:
    html = fetch_text(chapter_url, referer=chapter_url)
    info = parse_chapter_html(html)
    info["title"] = parse_title(html)
    info["url"] = chapter_url
    # 相邻章节链接
    info["prev"] = _find_nav_link(html, "prev")
    info["next"] = _find_nav_link(html, "next")
    info["toc"] = _find_toc_link(html)
    return info


def _find_nav_link(html: str, which: str) -> str | None:
    # 形如 <div class="comicContent-next"><a href="/comic/.../chapter/...">下一話</a></div>
    m = re.search(
        rf'<div[^>]*class="[^"]*comicContent-{which}[^"]*"[^>]*>\s*<a[^>]*href="([^"]+)"',
        html,
        re.S | re.I,
    )
    if not m:
        return None
    href = m.group(1).strip()
    if not href or "null" in href:
        return None
    return urllib.parse.urljoin("https://www.manga-copy.com/", href)


def _find_toc_link(html: str) -> str | None:
    m = re.search(r'<div[^>]*class="[^"]*comicContent-prev\s+list[^"]*"[^>]*>\s*<a[^>]*href="([^"]+)"', html, re.S | re.I)
    if not m:
        return None
    return urllib.parse.urljoin("https://www.manga-copy.com/", m.group(1).strip())


def image_host_allowed(url: str) -> bool:
    try:
        u = urllib.parse.urlsplit(url)
    except ValueError:
        return False
    if u.scheme not in ("http", "https") or not u.hostname:
        return False
    host = u.hostname.lower()
    return any(host == s or host.endswith("." + s) for s in IMAGE_HOST_SUFFIXES)


def download_image(url: str, timeout: int = 30, referer: str = "https://www.manga-copy.com/") -> bytes:
    if not image_host_allowed(url):
        raise ValueError(f"不允许的图片域名: {url}")
    headers = {
        "User-Agent": USER_AGENT,
        "Referer": referer,
        "Accept": "image/avif,image/webp,image/apng,image/*,*/*;q=0.8",
    }
    data, _hdrs = _fetch(url, headers, timeout=timeout, retries=3)
    if len(data) < 32:
        raise RuntimeError("图片内容为空")
    return data
