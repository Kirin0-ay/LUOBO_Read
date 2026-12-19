# 自定义漫画源配置

LUOBO Read 支持在运行时导入声明式 JSON 源配置，入口：`我的 → 漫画源管理 → 右上角导入`。配置保存在本机，不执行任意脚本。

## 配置格式

```json
{
  "format": 1,
  "id": "demo",
  "displayName": "示例源",
  "apiHosts": ["api.example.com"],
  "imageHosts": ["img.example.com", "cdn.example.com"],
  "headers": {
    "Accept": "application/json",
    "User-Agent": "DemoReader/1.0"
  },
  "imageHeaders": {
    "User-Agent": "DemoReader/1.0"
  },
  "imageReferer": "https://example.com/",
  "rateLimit": {
    "maxConcurrent": 2,
    "minIntervalMs": 500,
    "maxAttempts": 3,
    "backoffBaseMs": 1000,
    "backoffMaxMs": 30000
  },
  "capabilities": {
    "search": true,
    "discovery": false,
    "comments": false
  },
  "endpoints": [
    {
      "name": "search",
      "method": "GET",
      "path": "/api/search/{query}",
      "query": { "page": "{page}", "limit": "{limit}" },
      "headers": { "X-Page": "{page}" },
      "responseListPath": "data.list",
      "responseTotalPath": "data.total",
      "fieldMap": {
        "id": "path_word",
        "title": "name",
        "cover": "cover",
        "authors": "author",
        "description": "brief",
        "latestChapter": "last_chapter_name"
      }
    }
  ]
}
```

## 约定

- `id`：小写字母、数字、`_`、`-`，不能与内置源 `hot` / `copy` 重名。
- `apiHosts` / `imageHosts`：只填域名，不带协议和路径；`imageHosts` 省略时沿用 `apiHosts`。
- 模板占位符：`{comicId}`、`{chapterId}`、`{group}`、`{query}`、`{page}`、`{offset}`、`{limit}`。
- 字段路径用点号分隔，可读取嵌套 JSON，例如 `comic.name`；列表中的对象可按 `author.name` 读取。
- 请求自动经过按源限速、并发控制和失败重试，GET 结果按 `cacheTtlSeconds` 缓存（默认 300 秒）。
- 已实现的接口名：`home`、`search`、`detail`、`chapters`、`chapterPages`；详情接口可用 `responseObjectPath` 指定响应中的对象路径。

## 电脑端超分服务图片域名配置

`server/source_profiles.json` 可添加相同来源的图片域名与请求头，服务端按文件修改时间热加载：

```json
{
  "sources": [
    {
      "id": "demo",
      "imageHosts": ["img.example.com"],
      "imageReferer": "https://example.com/",
      "headers": { "User-Agent": "DemoReader/1.0" }
    }
  ]
}
```
