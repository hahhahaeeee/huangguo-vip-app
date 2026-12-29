import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'core.dart';

/// 站点自己的图片加密协议默认凭据（/static/web/js/plugins/crypto-image-protocol.js）。
const String kDefaultImageKey = 'f5d965df75336270';
const String kDefaultImageIV = '97b60394abc2fbe1';

const String kSampleCoverPath =
    '/upload_01/upload/20260924/2026092411162272798.jpg';

/// 封面 CDN 域名会不定期轮换（如 bnghgs.cn → efzstic.cn），
/// 这里在启动时从站点页面动态读取最新的镜像域名、WebP 通道以及解密密钥。
class CoverConfig {
  CoverConfig._();

  static List<String> hosts = <String>[
    'pic.efzstic.cn',
    'new2.efzstic.cn',
    'new.efzstic.cn',
    'image.efzstic.cn',
    'pic.bnghgs.cn',
    'new2.bnghgs.cn',
  ];

  static String webpBase = 'https://new2.efzstic.cn';
  static String decryptKey = kDefaultImageKey;
  static String decryptIV = kDefaultImageIV;

  static Future<void>? _initFuture;
  static bool _refreshing = false;

  static Future<void> ensureLoaded() {
    return _initFuture ??= _init();
  }

  static Future<void> _init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('cover_config_v1');
      var fresh = false;
      if (raw != null) {
        try {
          final m = json.decode(raw);
          if (m is Map) {
            final savedAt = DateTime.tryParse('${m['savedAt'] ?? ''}');
            if (savedAt != null &&
                DateTime.now().difference(savedAt) <
                    const Duration(hours: 12)) {
              fresh = true;
              _applyMap(Map<String, dynamic>.from(m));
            }
          }
        } catch (_) {}
      }
      if (fresh) {
        // 缓存还新鲜：后台静默刷新一份，失败也不影响使用
        _refresh();
      } else {
        await _refresh();
      }
    } catch (_) {}
  }

  static void _applyMap(Map<String, dynamic> m) {
    final hs = m['hosts'];
    if (hs is List) {
      final parsed = hs
          .map((e) => '$e'.trim().toLowerCase())
          .where((e) => e.isNotEmpty)
          .toList();
      if (parsed.isNotEmpty) hosts = parsed;
    }
    final base = '${m['webpBase'] ?? ''}'.trim();
    if (base.startsWith('http')) {
      webpBase = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    }
    final k = '${m['key'] ?? ''}';
    final iv = '${m['iv'] ?? ''}';
    if (k.length == 16) decryptKey = k;
    if (iv.length == 16) decryptIV = iv;
  }

  static Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      final results = await Future.wait<String?>(<Future<String?>>[
        ApiClient.instance.fetchText('/'),
        ApiClient.instance.fetchText(
          '/static/web/js/plugins/crypto-image-protocol.js',
        ),
      ]);
      final html = results[0];
      final proto = results[1];
      var changed = false;

      if (html != null) {
        final m = RegExp(
          r'<script[^>]*id="crypto-image-config"[^>]*>([\s\S]*?)</script>',
        ).firstMatch(html);
        if (m != null) {
          try {
            final cfg = json.decode(m.group(1)!.trim());
            if (cfg is Map) {
              final cdn = cfg['cdn'];
              if (cdn is Map) {
                final webp = cdn['webp'];
                if (webp is Map && webp['enabled'] == true) {
                  final b = '${webp['base'] ?? ''}'.trim();
                  if (b.startsWith('http')) {
                    final base =
                        b.endsWith('/') ? b.substring(0, b.length - 1) : b;
                    webpBase = base;
                    changed = true;
                    final host = Uri.tryParse(base)?.host.toLowerCase() ?? '';
                    final hs = webp['hosts'];
                    final parsed = <String>[];
                    if (hs is List) {
                      for (final e in hs) {
                        final h = '$e'.trim().toLowerCase();
                        if (h.isNotEmpty && !parsed.contains(h)) parsed.add(h);
                      }
                    }
                    if (host.isNotEmpty && !parsed.contains(host)) {
                      parsed.add(host);
                    }
                    if (parsed.isNotEmpty) hosts = parsed;
                  }
                }
              }
            }
          } catch (_) {}
        }
        final im = RegExp(
          r'"imageOrigin"\s*:\s*"https?://([^"/]+)"',
        ).firstMatch(html);
        if (im != null) {
          final host = im.group(1)!.toLowerCase();
          if (host.isNotEmpty && !hosts.contains(host)) {
            hosts = <String>[host, ...hosts];
          }
        }
      }

      if (proto != null) {
        final km =
            RegExp(r'"decryptKey"\s*:\s*"([^"]{16})"').firstMatch(proto);
        final im =
            RegExp(r'"decryptIV"\s*:\s*"([^"]{16})"').firstMatch(proto);
        if (km != null) {
          decryptKey = km.group(1)!;
          changed = true;
        }
        if (im != null) {
          decryptIV = im.group(1)!;
          changed = true;
        }
      }

      if (changed) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            'cover_config_v1',
            json.encode(<String, dynamic>{
              'savedAt': DateTime.now().toIso8601String(),
              'hosts': hosts,
              'webpBase': webpBase,
              'key': decryptKey,
              'iv': decryptIV,
            }),
          );
        } catch (_) {}
      }
    } catch (_) {
      // 保持现有配置
    } finally {
      _refreshing = false;
    }
  }
}

/// 站点图片解密封装。
class CoverCodec {
  CoverCodec._();

  static String? _encKey;
  static String? _encIV;
  static enc.Encrypter? _encrypter;
  static enc.IV? _encIv;

  // AES-128-CBC / NoPadding：填充由 stripPkcs7 自己处理。
  static enc.Encrypter _encrypterForCurrent() {
    if (_encrypter == null ||
        _encKey != CoverConfig.decryptKey ||
        _encIV != CoverConfig.decryptIV) {
      _encKey = CoverConfig.decryptKey;
      _encIV = CoverConfig.decryptIV;
      _encIv = enc.IV.fromUtf8(CoverConfig.decryptIV);
      _encrypter = enc.Encrypter(
        enc.AES(
          enc.Key.fromUtf8(CoverConfig.decryptKey),
          mode: enc.AESMode.cbc,
          padding: null,
        ),
      );
    }
    return _encrypter!;
  }

  /// 常见图片文件头判断（解密后用它确认结果是不是图片）。
  static bool looksLikeImage(Uint8List b) {
    if (b.length < 12) return false;
    if (b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) return true;
    if (b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) {
      return true;
    }
    if (b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) return true;
    if (b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return true;
    }
    if (b[0] == 0x42 && b[1] == 0x4D) return true;
    if (b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70) {
      return true;
    }
    return false;
  }

  /// 去掉 AES 加密时补上的 PKCS#7 填充字节。
  static Uint8List stripPkcs7(Uint8List b) {
    if (b.isEmpty) return b;
    final p = b[b.length - 1];
    if (p < 1 || p > 16 || p > b.length) return b;
    for (var i = b.length - p; i < b.length; i++) {
      if (b[i] != p) return b;
    }
    return Uint8List.sublistView(b, 0, b.length - p);
  }

  /// 把 CDN 返回的字节还原成真正的图片（明文则直接用，密文则解密）。
  /// 无法识别时返回 null。
  static Uint8List? decodeImageBytes(Uint8List raw) {
    if (raw.isEmpty) return null;
    if (looksLikeImage(raw)) return raw;
    try {
      final encrypter = _encrypterForCurrent();
      final plain = encrypter.decryptBytes(enc.Encrypted(raw), iv: _encIv);
      final out = stripPkcs7(Uint8List.fromList(plain));
      if (looksLikeImage(out)) return out;
    } catch (_) {
      // 不是合法密文，按失败处理
    }
    return null;
  }
}

/// 封面加载器：候选 URL 逐个尝试 → 下载 → 解密 → 内存缓存。
class CoverLoader {
  CoverLoader._();

  static final LinkedHashMap<String, Uint8List> _cache =
      LinkedHashMap<String, Uint8List>();
  static const int _maxCacheEntries = 100;

  static String _cacheKey(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return raw.trim();
    return '${uri.host}${uri.path}'.toLowerCase();
  }

  static bool _isCoverPath(String path) {
    return path.toLowerCase().startsWith('/upload');
  }

  static List<String> buildCandidates(String raw) {
    final url = raw.trim();
    if (url.isEmpty) return const <String>[];
    final uri = Uri.tryParse(url);
    if (uri == null) return <String>[url];
    if (uri.scheme != 'http' && uri.scheme != 'https') return <String>[url];

    final host = uri.host.toLowerCase();
    final out = <String>[url];
    final clean = uri.replace(query: '').replace(fragment: '');
    if (uri.hasQuery) out.add(clean.toString());

    if (!_isCoverPath(uri.path)) {
      if (uri.scheme == 'https') {
        out.add(Uri(scheme: 'http', host: uri.host, path: uri.path).toString());
      }
      return out.toSet().toList();
    }

    // 动态镜像域名
    var addedMirrors = 0;
    for (final h in CoverConfig.hosts) {
      if (h == host) continue;
      out.add(clean.replace(host: h).toString());
      addedMirrors++;
      if (addedMirrors >= 4) break;
    }

    // 站点自带的 WebP 压缩通道：webpBase + 原路径 + .webp
    final p = uri.path.toLowerCase();
    if (p.endsWith('.jpg') ||
        p.endsWith('.jpeg') ||
        p.endsWith('.png') ||
        p.endsWith('.bmp') ||
        p.endsWith('.webp')) {
      final base = CoverConfig.webpBase.replaceAll(RegExp(r'/+$'), '');
      if (base.startsWith('http')) {
        out.add('$base${uri.path}${p.endsWith('.webp') ? '' : '.webp'}');
      }
    }

    // 纯 HTTP 回退（个别网络会拦 HTTPS）
    final httpHosts = <String>[
      host,
      ...CoverConfig.hosts.where((h) => h != host).take(2),
    ];
    for (final h in httpHosts) {
      out.add(Uri(scheme: 'http', host: h, path: uri.path).toString());
    }
    return out.toSet().toList();
  }

  static Future<Uint8List?> _fetchOne(String url) async {
    try {
      final resp = await http.get(
        Uri.parse(url),
        headers: const <String, String>{
          'User-Agent': kUserAgent,
          'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
          'Referer': 'https://huangguoai.com/',
        },
      ).timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      return CoverCodec.decodeImageBytes(resp.bodyBytes);
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> load(String raw, {bool force = false}) async {
    final key = _cacheKey(raw);
    if (!force) {
      final hit = _cache.remove(key);
      if (hit != null) {
        _cache[key] = hit; // 访问过的挪到末尾，实现简单 LRU
        return hit;
      }
    }
    await CoverConfig.ensureLoaded();
    for (final candidate in buildCandidates(raw)) {
      final bytes = await _fetchOne(candidate);
      if (bytes != null) {
        _cache.remove(key);
        _cache[key] = bytes;
        while (_cache.length > _maxCacheEntries) {
          _cache.remove(_cache.keys.first);
        }
        return bytes;
      }
    }
    return null;
  }
}

/// 封面图组件：自动下载并解密 CDN 图片，失败可点击重试。
class CoverImage extends StatefulWidget {
  const CoverImage(
    this.url, {
    super.key,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
  });

  final String url;
  final BoxFit fit;
  final double? width;
  final double? height;

  @override
  State<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<CoverImage> {
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _future = CoverLoader.load(widget.url);
  }

  @override
  void didUpdateWidget(covariant CoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _future = CoverLoader.load(widget.url);
    }
  }

  void _retry() {
    if (!mounted) return;
    setState(() {
      _future = CoverLoader.load(widget.url, force: true);
    });
  }

  Widget _box({Widget? child}) {
    return Container(
      width: widget.width,
      height: widget.height,
      color: const Color(0xFF2B2B2B),
      alignment: Alignment.center,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return _box(
            child: const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        final bytes = snap.data;
        if (bytes != null) {
          return Image.memory(
            bytes,
            fit: widget.fit,
            width: widget.width,
            height: widget.height,
            gaplessPlayback: true,
            errorBuilder: (context, error, stackTrace) {
              return GestureDetector(
                onTap: _retry,
                child: _box(
                  child: const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white38,
                  ),
                ),
              );
            },
          );
        }
        return GestureDetector(
          onTap: _retry,
          child: _box(
            child: const Icon(
              Icons.broken_image_outlined,
              color: Colors.white38,
            ),
          ),
        );
      },
    );
  }
}
