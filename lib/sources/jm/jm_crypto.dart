import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// JMComic 移动端接口的签名与 AES-256-ECB 解密工具。
///
/// 采用纯 Dart 实现（GF(2^8) 动态生成 S-Box），不额外引入三方加密依赖。
class JmCrypto {
  JmCrypto._();

  static const String appVersion = '2.1.15';
  static const String appTokenSecret = '185Hcomic3PAPP7R';
  static const String appTokenSecretChapter = '18comicAPPContent';
  static const String appDataSecret = '185Hcomic3PAPP7R';
  static const String domainServerSecret = 'diosfjckwpqpdfjkvnqQjsik';

  /// 生成请求头 `tokenparam`：`<timestamp>,<appVersion>`。
  static String buildTokenParam(int timestampSeconds, {String? version}) {
    return '$timestampSeconds,${version ?? appVersion}';
  }

  /// 生成请求头 `token`：`md5("$timestampSeconds$secret")`。
  static String buildToken(
    int timestampSeconds, {
    String secret = appTokenSecret,
  }) {
    return md5Hex('$timestampSeconds$secret');
  }

  static String md5Hex(String input) {
    return md5.convert(utf8.encode(input)).toString();
  }

  /// 解密常规 API 响应里的 `data` 字段（Base64 密文）。
  static String decryptApiData(
    String base64Ciphertext,
    int timestampSeconds, {
    String secret = appDataSecret,
  }) {
    final keyHex = md5Hex('$timestampSeconds$secret');
    final keyBytes = Uint8List.fromList(utf8.encode(keyHex));
    final cipherBytes = base64.decode(_normalizeBase64(base64Ciphertext));
    final plainBytes = aes256EcbDecrypt(cipherBytes, keyBytes);
    return utf8.decode(plainBytes);
  }

  /// 解密域名下发服务返回的加密文本。
  static String decryptDomainServerText(
    String base64Ciphertext, {
    String secret = domainServerSecret,
  }) {
    final keyHex = md5Hex(secret);
    final keyBytes = Uint8List.fromList(utf8.encode(keyHex));
    final cipherBytes = base64.decode(_normalizeBase64(base64Ciphertext));
    final plainBytes = aes256EcbDecrypt(cipherBytes, keyBytes);
    return utf8.decode(plainBytes);
  }

  static String _normalizeBase64(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'\s+'), '');
    final rem = cleaned.length % 4;
    if (rem == 0) return cleaned;
    return cleaned.padRight(cleaned.length + (4 - rem), '=');
  }

  /// AES-256-ECB 解密并去除 PKCS#7 填充。
  static Uint8List aes256EcbDecrypt(Uint8List ciphertext, Uint8List key) {
    if (key.length != 32) {
      throw ArgumentError('AES-256 密钥长度必须为 32 字节，当前 ${key.length}');
    }
    if (ciphertext.isEmpty || ciphertext.length % 16 != 0) {
      throw ArgumentError('AES 密文长度必须是 16 的正整数倍，当前 ${ciphertext.length}');
    }
    final roundKeys = _expandKey256(key);
    final output = Uint8List(ciphertext.length);
    final block = Uint8List(16);
    for (var offset = 0; offset < ciphertext.length; offset += 16) {
      block.setRange(0, 16, ciphertext, offset);
      _decryptBlock(block, roundKeys);
      output.setRange(offset, offset + 16, block);
    }
    return _unpadPkcs7(output);
  }

  /// AES-256-ECB 加密（含 PKCS#7 填充），主要供单元测试验证往返一致。
  static Uint8List aes256EcbEncrypt(Uint8List plaintext, Uint8List key) {
    if (key.length != 32) {
      throw ArgumentError('AES-256 密钥长度必须为 32 字节，当前 ${key.length}');
    }
    final padLen = 16 - (plaintext.length % 16);
    final padded = Uint8List(plaintext.length + padLen);
    padded.setRange(0, plaintext.length, plaintext);
    padded.fillRange(plaintext.length, padded.length, padLen);

    final roundKeys = _expandKey256(key);
    final output = Uint8List(padded.length);
    final block = Uint8List(16);
    for (var offset = 0; offset < padded.length; offset += 16) {
      block.setRange(0, 16, padded, offset);
      _encryptBlock(block, roundKeys);
      output.setRange(offset, offset + 16, block);
    }
    return output;
  }

  static Uint8List _unpadPkcs7(Uint8List data) {
    if (data.isEmpty) return data;
    final pad = data.last;
    if (pad <= 0 || pad > 16 || pad > data.length) {
      throw const FormatException('PKCS#7 填充无效');
    }
    for (var i = data.length - pad; i < data.length; i++) {
      if (data[i] != pad) {
        throw const FormatException('PKCS#7 填充校验失败');
      }
    }
    return Uint8List.sublistView(data, 0, data.length - pad);
  }

  // ---- GF(2^8) 与 AES-256 核心 ----

  static final Uint8List _sbox = _buildSbox();
  static final Uint8List _invSbox = _buildInvSbox(_sbox);

  static int _gfMul(int a, int b) {
    var p = 0;
    var aa = a & 0xff;
    var bb = b & 0xff;
    for (var i = 0; i < 8; i++) {
      if ((bb & 1) != 0) p ^= aa;
      final hiBit = (aa & 0x80) != 0;
      aa = (aa << 1) & 0xff;
      if (hiBit) aa ^= 0x1b;
      bb >>= 1;
    }
    return p;
  }

  static int _gfInv(int a) {
    if (a == 0) return 0;
    // a^254 in GF(2^8)
    var res = 1;
    var base = a & 0xff;
    var exp = 254;
    while (exp > 0) {
      if ((exp & 1) != 0) res = _gfMul(res, base);
      base = _gfMul(base, base);
      exp >>= 1;
    }
    return res;
  }

  static int _rotl8(int x, int shift) =>
      ((x << shift) | (x >> (8 - shift))) & 0xff;

  static Uint8List _buildSbox() {
    final box = Uint8List(256);
    for (var i = 0; i < 256; i++) {
      final inv = _gfInv(i);
      box[i] =
          inv ^
          _rotl8(inv, 1) ^
          _rotl8(inv, 2) ^
          _rotl8(inv, 3) ^
          _rotl8(inv, 4) ^
          0x63;
    }
    return box;
  }

  static Uint8List _buildInvSbox(Uint8List sbox) {
    final inv = Uint8List(256);
    for (var i = 0; i < 256; i++) {
      inv[sbox[i]] = i;
    }
    return inv;
  }

  static Uint8List _expandKey256(Uint8List key) {
    // 14 rounds -> 15 round keys * 16 bytes = 240 bytes
    final w = Uint8List(240);
    w.setRange(0, 32, key);
    var rcon = 1;
    var i = 32;
    final temp = Uint8List(4);
    while (i < 240) {
      temp[0] = w[i - 4];
      temp[1] = w[i - 3];
      temp[2] = w[i - 2];
      temp[3] = w[i - 1];
      if (i % 32 == 0) {
        final t = temp[0];
        temp[0] = _sbox[temp[1]] ^ rcon;
        temp[1] = _sbox[temp[2]];
        temp[2] = _sbox[temp[3]];
        temp[3] = _sbox[t];
        rcon = _gfMul(rcon, 2);
      } else if (i % 32 == 16) {
        temp[0] = _sbox[temp[0]];
        temp[1] = _sbox[temp[1]];
        temp[2] = _sbox[temp[2]];
        temp[3] = _sbox[temp[3]];
      }
      for (var k = 0; k < 4; k++) {
        w[i + k] = w[i - 32 + k] ^ temp[k];
      }
      i += 4;
    }
    return w;
  }

  static void _addRoundKey(Uint8List state, Uint8List roundKeys, int round) {
    final base = round * 16;
    for (var i = 0; i < 16; i++) {
      state[i] ^= roundKeys[base + i];
    }
  }

  static void _encryptBlock(Uint8List s, Uint8List roundKeys) {
    _addRoundKey(s, roundKeys, 0);
    for (var round = 1; round <= 14; round++) {
      for (var i = 0; i < 16; i++) {
        s[i] = _sbox[s[i]];
      }
      _shiftRows(s);
      if (round < 14) _mixColumns(s);
      _addRoundKey(s, roundKeys, round);
    }
  }

  static void _decryptBlock(Uint8List s, Uint8List roundKeys) {
    _addRoundKey(s, roundKeys, 14);
    for (var round = 13; round >= 0; round--) {
      _invShiftRows(s);
      for (var i = 0; i < 16; i++) {
        s[i] = _invSbox[s[i]];
      }
      _addRoundKey(s, roundKeys, round);
      if (round > 0) _invMixColumns(s);
    }
  }

  static void _shiftRows(Uint8List s) {
    var t = s[1];
    s[1] = s[5];
    s[5] = s[9];
    s[9] = s[13];
    s[13] = t;

    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;

    t = s[15];
    s[15] = s[11];
    s[11] = s[7];
    s[7] = s[3];
    s[3] = t;
  }

  static void _invShiftRows(Uint8List s) {
    var t = s[13];
    s[13] = s[9];
    s[9] = s[5];
    s[5] = s[1];
    s[1] = t;

    t = s[2];
    s[2] = s[10];
    s[10] = t;
    t = s[6];
    s[6] = s[14];
    s[14] = t;

    t = s[3];
    s[3] = s[7];
    s[7] = s[11];
    s[11] = s[15];
    s[15] = t;
  }

  static void _mixColumns(Uint8List s) {
    for (var c = 0; c < 4; c++) {
      final i = c * 4;
      final a0 = s[i];
      final a1 = s[i + 1];
      final a2 = s[i + 2];
      final a3 = s[i + 3];
      s[i] = _gfMul(a0, 2) ^ _gfMul(a1, 3) ^ a2 ^ a3;
      s[i + 1] = a0 ^ _gfMul(a1, 2) ^ _gfMul(a2, 3) ^ a3;
      s[i + 2] = a0 ^ a1 ^ _gfMul(a2, 2) ^ _gfMul(a3, 3);
      s[i + 3] = _gfMul(a0, 3) ^ a1 ^ a2 ^ _gfMul(a3, 2);
    }
  }

  static void _invMixColumns(Uint8List s) {
    for (var c = 0; c < 4; c++) {
      final i = c * 4;
      final a0 = s[i];
      final a1 = s[i + 1];
      final a2 = s[i + 2];
      final a3 = s[i + 3];
      s[i] = _gfMul(a0, 14) ^ _gfMul(a1, 11) ^ _gfMul(a2, 13) ^ _gfMul(a3, 9);
      s[i + 1] =
          _gfMul(a0, 9) ^ _gfMul(a1, 14) ^ _gfMul(a2, 11) ^ _gfMul(a3, 13);
      s[i + 2] =
          _gfMul(a0, 13) ^ _gfMul(a1, 9) ^ _gfMul(a2, 14) ^ _gfMul(a3, 11);
      s[i + 3] =
          _gfMul(a0, 11) ^ _gfMul(a1, 13) ^ _gfMul(a2, 9) ^ _gfMul(a3, 14);
    }
  }
}
