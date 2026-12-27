import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

const String kUserAgent =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15';

/// 接口备用域名，按顺序尝试，成功后记住可用的那个。
const List<String> kApiBases = <String>[
  'https://ctb09.ir95e08v.cc',
  'https://huangguoai.com',
];

/// 封面 CDN 的镜像域名，某个域名打不开时自动换下一个。
const List<String> kCoverHosts = <String>[
  'pic.bnghgs.cn',
  'new2.bnghgs.cn',
  'new.bnghgs.cn',
  'image.bnghgs.cn',
];

const String kSampleCoverPath =
    '/upload_01/upload/20260924/2026092411162272798.jpg';

/// 站点自己的图片加密协议（/static/web/js/plugins/crypto-image-protocol.js）：
/// AES-128-CBC，NoPadding，密钥与 IV 都是 16 字节 UTF-8 字符串。
const String kImageDecryptKey = 'f5d965df75336270';
const String kImageDecryptIV = '97b60394abc2fbe1';

void main() {
  runApp(const HuangguoVIPApp());
}

class HuangguoVIPApp extends StatelessWidget {
  const HuangguoVIPApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '黄果短剧 VIP版',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.amber,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

double _toDouble(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}') ?? 0;
}

int _toInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? 0;
}

bool _isTrue(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';

Map<String, dynamic> _mapDrama(Map<String, dynamic> item) {
  return <String, dynamic>{
    'id': _toInt(item['id'] ?? item['video_id']),
    'title': '${item['title'] ?? ''}',
    'cover': '${item['cover'] ?? ''}',
    'score': _toDouble(item['score']),
    'episodes': _toInt(item['episode_count'] ?? item['total_episodes'] ?? 1),
    'isFinished': _isTrue(item['is_finished']),
    'tags': item['tags'] ?? const <dynamic>[],
    'desc': '${item['description'] ?? ''}',
  };
}

String _hexHead(List<int> bytes, {int count = 4}) {
  return bytes
      .take(count)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
}

/// 简单的 API 客户端：多域名回退 + 统一请求头。
class ApiClient {
  ApiClient._();

  static final ApiClient instance = ApiClient._();

  String? _workingBase;

  List<String> get _bases {
    final b = _workingBase;
    if (b == null) return kApiBases;
    return <String>[b, ...kApiBases.where((e) => e != b)];
  }

  Map<String, String> _headers(String base, {bool json = false}) {
    return <String, String>{
      'Accept': 'application/json',
      'User-Agent': kUserAgent,
      'Referer': '$base/',
      'Origin': base,
      if (json) 'Content-Type': 'application/json',
    };
  }

  Future<Map<String, dynamic>> getJson(String path) async {
    Object? lastErr;
    for (final base in _bases) {
      try {
        final resp = await http
            .get(Uri.parse('$base$path'), headers: _headers(base))
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          final data = json.decode(utf8.decode(resp.bodyBytes));
          if (data is Map<String, dynamic>) {
            _workingBase = base;
            return data;
          }
        }
        lastErr = 'HTTP ${resp.statusCode}';
      } catch (e) {
        lastErr = e;
      }
    }
    throw Exception('请求失败: $lastErr');
  }

  Future<Map<String, dynamic>> postJson(
    String path,
    Map<String, dynamic> body,
  ) async {
    Object? lastErr;
    for (final base in _bases) {
      try {
        final resp = await http
            .post(
              Uri.parse('$base$path'),
              headers: _headers(base, json: true),
              body: json.encode(body),
            )
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          final data = json.decode(utf8.decode(resp.bodyBytes));
          if (data is Map<String, dynamic>) {
            _workingBase = base;
            return data;
          }
        }
        lastErr = 'HTTP ${resp.statusCode}';
      } catch (e) {
        lastErr = e;
      }
    }
    throw Exception('请求失败: $lastErr');
  }
}

/// 站点图片解密封装。
class CoverCodec {
  CoverCodec._();

  static final enc.Encrypter _aes = enc.Encrypter(
    enc.AES(
      enc.Key.fromUtf8(kImageDecryptKey),
      mode: enc.AESMode.cbc,
      padding: null,
    ),
  );

  static final enc.IV _iv = enc.IV.fromUtf8(kImageDecryptIV);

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
      final plain = _aes.decryptBytes(enc.Encrypted(raw), iv: _iv);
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

  static List<String> buildCandidates(String raw) {
    final url = raw.trim();
    if (url.isEmpty) return const <String>[];
    final uri = Uri.tryParse(url);
    if (uri == null) return <String>[url];
    if (uri.scheme != 'http' && uri.scheme != 'https') return <String>[url];

    final out = <String>[url];
    final clean = uri.replace(query: '').replace(fragment: '');
    if (uri.hasQuery) out.add(clean.toString());

    final isCoverHost = kCoverHosts.contains(uri.host);
    if (isCoverHost) {
      for (final h in kCoverHosts) {
        if (h == uri.host) continue;
        out.add(clean.replace(host: h).toString());
      }
      // 站点自带的 WebP 压缩通道：https://new2.bnghgs.cn + 原路径 + .webp
      final p = uri.path.toLowerCase();
      if (p.endsWith('.jpg') ||
          p.endsWith('.jpeg') ||
          p.endsWith('.png') ||
          p.endsWith('.bmp')) {
        out.add(
          Uri(scheme: 'https', host: 'new2.bnghgs.cn', path: '${uri.path}.webp')
              .toString(),
        );
      }
    }
    // 纯 http 回退（个别网络会拦 HTTPS）
    final hosts = isCoverHost ? kCoverHosts : <String>[uri.host];
    for (final h in hosts) {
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
      ).timeout(const Duration(seconds: 10));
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

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final List<Map<String, dynamic>> _dramas = <Map<String, dynamic>>[];
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _currentPage = 1;
  int _totalPages = 1;
  String _filterStatus = 'all';
  String _filterSort = 'hot';
  bool _isVIP = true;

  @override
  void initState() {
    super.initState();
    _loadVIPStatus();
    _loadDramas();
  }

  Future<void> _loadVIPStatus() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _isVIP = prefs.getBool('isVIP') ?? true);
  }

  Future<void> _loadDramas({bool append = false}) async {
    setState(() {
      if (append) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
      }
    });

    try {
      final params = <String, String>{
        'page': _currentPage.toString(),
        'sort': _filterSort,
        if (_filterStatus == 'completed') 'is_finished': '1',
        if (_filterStatus == 'unfinished') 'is_finished': '0',
      };
      final query = params.entries
          .map((e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');

      final resp = await ApiClient.instance.getJson('/api/videos?$query');
      final data = resp['data'] as Map<String, dynamic>?;
      final items = (data?['items'] as List<dynamic>?) ?? const <dynamic>[];
      final pagination = data?['pagination'] as Map<String, dynamic>?;
      final pages = _toInt(pagination?['pages']);

      final parsed = items
          .whereType<Map<String, dynamic>>()
          .map(_mapDrama)
          .toList();

      if (!mounted) return;
      setState(() {
        if (append) {
          _dramas.addAll(parsed);
        } else {
          _dramas
            ..clear()
            ..addAll(parsed);
        }
        _totalPages = pages > 0 ? pages : _currentPage;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (append) {
          if (_currentPage > 1) _currentPage--;
        } else {
          _dramas.clear();
          _error = '加载失败，请检查网络后重试';
        }
      });
      if (append) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('加载更多失败，请重试')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _loadMore() {
    if (_loadingMore || _currentPage >= _totalPages) return;
    _currentPage++;
    _loadDramas(append: true);
  }

  void _openDiagnostics() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => DiagnosticsPage(
          coverUrl: _dramas.isNotEmpty ? '${_dramas.first['cover']}' : '',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('黄果短剧'),
            if (_isVIP)
              Container(
                margin: const EdgeInsets.only(left: 8),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.amber,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'VIP',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '搜索',
            icon: const Icon(Icons.search),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const SearchPage()),
            ),
          ),
          IconButton(
            tooltip: '热门榜单',
            icon: const Icon(Icons.leaderboard_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const RankPage()),
            ),
          ),
          IconButton(
            tooltip: '筛选',
            icon: const Icon(Icons.filter_list),
            onPressed: _showFilterDialog,
          ),
          PopupMenuButton<String>(
            tooltip: '更多',
            onSelected: (value) {
              if (value == 'history') {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const HistoryPage()),
                );
              } else if (value == 'diag') {
                _openDiagnostics();
              }
            },
            itemBuilder: (context) => const <PopupMenuEntry<String>>[
              PopupMenuItem<String>(
                value: 'history',
                child: ListTile(
                  leading: Icon(Icons.history),
                  title: Text('观看历史'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem<String>(
                value: 'diag',
                child: ListTile(
                  leading: Icon(Icons.network_check),
                  title: Text('网络诊断'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_dramas.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _error != null ? Icons.cloud_off : Icons.video_library_outlined,
              size: 48,
              color: Colors.white54,
            ),
            const SizedBox(height: 12),
            Text(_error ?? '暂无内容'),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                _currentPage = 1;
                _loadDramas();
              },
              child: const Text('重新加载'),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () {
        _currentPage = 1;
        return _loadDramas();
      },
      child: GridView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          childAspectRatio: 3 / 4.6,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        padding: const EdgeInsets.all(8),
        itemCount: _dramas.length + (_currentPage < _totalPages ? 1 : 0),
        itemBuilder: (context, index) {
          if (index == _dramas.length) {
            return Center(
              child: _loadingMore
                  ? const CircularProgressIndicator()
                  : ElevatedButton(
                      onPressed: _loadMore,
                      child: const Text('加载更多'),
                    ),
            );
          }
          final drama = _dramas[index];
          return DramaCard(
            drama: drama,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => DetailPage(dramaId: drama['id'] as int),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showFilterDialog() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('筛选条件'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('状态'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterChip(
                    label: const Text('全部'),
                    selected: _filterStatus == 'all',
                    onSelected: (selected) {
                      setDialogState(() => _filterStatus = 'all');
                    },
                  ),
                  FilterChip(
                    label: const Text('已完结'),
                    selected: _filterStatus == 'completed',
                    onSelected: (selected) {
                      setDialogState(() => _filterStatus = 'completed');
                    },
                  ),
                  FilterChip(
                    label: const Text('连载中'),
                    selected: _filterStatus == 'unfinished',
                    onSelected: (selected) {
                      setDialogState(() => _filterStatus = 'unfinished');
                    },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Text('排序'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterChip(
                    label: const Text('热门'),
                    selected: _filterSort == 'hot',
                    onSelected: (selected) {
                      setDialogState(() => _filterSort = 'hot');
                    },
                  ),
                  FilterChip(
                    label: const Text('最新'),
                    selected: _filterSort == 'new',
                    onSelected: (selected) {
                      setDialogState(() => _filterSort = 'new');
                    },
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            ElevatedButton(
              onPressed: () {
                setState(() => _currentPage = 1);
                _loadDramas();
                Navigator.pop(context);
              },
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
  }
}

class DramaCard extends StatelessWidget {
  const DramaCard({super.key, required this.drama, required this.onTap});

  final Map<String, dynamic> drama;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SizedBox(
                width: double.infinity,
                child: CoverImage('${drama['cover'] ?? ''}'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${drama['title'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          (drama['score'] as double).toStringAsFixed(1),
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.black,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          drama['isFinished'] == true
                              ? '全${drama['episodes']}集'
                              : '更新至${drama['episodes']}集',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              const TextStyle(fontSize: 10, color: Colors.grey),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _controller = TextEditingController();
  final List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  List<String> _hotWords = <String>[];
  bool _loading = false;
  bool _searched = false;
  bool _loadingMore = false;
  String? _error;
  String _keyword = '';
  int _page = 1;
  int _pages = 1;

  @override
  void initState() {
    super.initState();
    _loadHotWords();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadHotWords() async {
    try {
      final resp = await ApiClient.instance.getJson('/api/search/hot');
      final data = resp['data'] as Map<String, dynamic>?;
      final items = (data?['items'] as List<dynamic>?) ?? const <dynamic>[];
      final words = items
          .whereType<Map>()
          .map((e) => '${e['word'] ?? ''}')
          .where((e) => e.isNotEmpty)
          .toList();
      if (!mounted) return;
      setState(() => _hotWords = words);
    } catch (_) {
      // 热搜词加载失败不影响搜索
    }
  }

  Future<void> _search({bool append = false}) async {
    final kw = _keyword.trim();
    if (kw.isEmpty) return;
    if (append && (_loadingMore || _page >= _pages)) return;

    final targetPage = append ? _page + 1 : 1;
    setState(() {
      if (append) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
        _searched = true;
        _items.clear();
      }
    });

    try {
      final resp = await ApiClient.instance.getJson(
        '/api/search?q=${Uri.encodeQueryComponent(kw)}&page=$targetPage',
      );
      final raw = resp['data'];
      final data = raw is Map<String, dynamic> ? raw : null;
      final items = (data?['items'] as List<dynamic>?) ?? const <dynamic>[];
      final pg = data?['pagination'] as Map<String, dynamic>?;
      final pages = _toInt(pg?['pages']);
      final parsed =
          items.whereType<Map<String, dynamic>>().map(_mapDrama).toList();
      if (!mounted) return;
      setState(() {
        _page = targetPage;
        _pages = pages > 0 ? pages : targetPage;
        _items.addAll(parsed);
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '搜索失败，请检查网络后重试');
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _searchKeyword(String word) {
    _controller.text = word;
    _controller.selection =
        TextSelection.collapsed(offset: _controller.text.length);
    _keyword = word;
    _search();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            hintText: '搜索短剧名称',
            border: InputBorder.none,
          ),
          onSubmitted: (v) {
            _keyword = v.trim();
            _search();
          },
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            onPressed: () {
              _keyword = _controller.text.trim();
              _search();
            },
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_searched) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_hotWords.isNotEmpty) ...[
            const Text(
              '热门搜索',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _hotWords
                  .map(
                    (word) => ActionChip(
                      label: Text(word),
                      onPressed: () => _searchKeyword(word),
                    ),
                  )
                  .toList(),
            ),
          ] else
            const Center(
              child: Padding(
                padding: EdgeInsets.only(top: 80),
                child: Text('输入短剧名称开始搜索',
                    style: TextStyle(color: Colors.white54)),
              ),
            ),
        ],
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_error != null ? Icons.cloud_off : Icons.search_off,
                size: 48, color: Colors.white54),
            const SizedBox(height: 12),
            Text(_error ?? '没有找到相关短剧'),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => _search(),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    return GridView.builder(
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 3 / 4.6,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      padding: const EdgeInsets.all(8),
      itemCount: _items.length + (_page < _pages ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _items.length) {
          return Center(
            child: _loadingMore
                ? const CircularProgressIndicator()
                : ElevatedButton(
                    onPressed: () => _search(append: true),
                    child: const Text('加载更多'),
                  ),
          );
        }
        final drama = _items[index];
        return DramaCard(
          drama: drama,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => DetailPage(dramaId: drama['id'] as int),
            ),
          ),
        );
      },
    );
  }
}

class RankPage extends StatefulWidget {
  const RankPage({super.key});

  @override
  State<RankPage> createState() => _RankPageState();
}

class _RankPageState extends State<RankPage> {
  List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await ApiClient.instance.getJson('/api/ranks/hot');
      final data = resp['data'] as Map<String, dynamic>?;
      final items = (data?['items'] as List<dynamic>?) ?? const <dynamic>[];
      final parsed = items
          .whereType<Map<String, dynamic>>()
          .map((e) => <String, dynamic>{
                'id': _toInt(e['video_id'] ?? e['id']),
                'rank': _toInt(e['rank']),
                'title': '${e['title'] ?? ''}',
                'cover': '${e['cover'] ?? ''}',
                'score': _toDouble(e['score']),
                'episodes': _toInt(e['episode_count'] ?? 1),
                'isFinished': _isTrue(e['is_finished']),
                'cate': '${e['cate_name'] ?? ''}',
                'metricLabel': '${e['metric_label'] ?? ''}',
                'metricValue': '${e['metric_value'] ?? ''}',
              })
          .toList();
      if (!mounted) return;
      setState(() {
        _items = parsed;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '榜单加载失败，请检查网络后重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('热门榜单')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.cloud_off,
                          size: 48, color: Colors.white54),
                      const SizedBox(height: 12),
                      Text(_error!),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _load,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                )
              : _items.isEmpty
                  ? const Center(child: Text('暂无榜单数据'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: _items.length,
                        separatorBuilder: (_, __) =>
                            const Divider(height: 1, indent: 16, endIndent: 16),
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          final rank = item['rank'] as int;
                          return InkWell(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) =>
                                    DetailPage(dramaId: item['id'] as int),
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 34,
                                    child: Text(
                                      '$rank',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                        color: rank <= 3
                                            ? Colors.amber
                                            : Colors.white70,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(6),
                                    child: SizedBox(
                                      width: 64,
                                      height: 86,
                                      child: CoverImage('${item['cover']}'),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${item['title']}',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          '${item['cate']} · ${item['isFinished'] == true ? '全' : '更新至'}${item['episodes']}集 · ${(item['score'] as double).toStringAsFixed(1)}分',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Colors.grey,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '${item['metricLabel']} ${item['metricValue']}',
                                          style: const TextStyle(
                                            fontSize: 12,
                                            color: Colors.amber,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}

class DetailPage extends StatefulWidget {
  const DetailPage({super.key, required this.dramaId});

  final int dramaId;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  Map<String, dynamic>? _drama;
  List<int> _episodes = <int>[];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp =
          await ApiClient.instance.getJson('/api/videos/${widget.dramaId}');
      final data = resp['data'] as Map<String, dynamic>?;
      if (data == null) throw Exception('no data');

      final epSet = <int>{};
      for (final e
          in (data['episodes'] as List<dynamic>? ?? const <dynamic>[])) {
        if (e is Map) {
          final n = _toInt(e['ep_num'] ?? e['episode'] ?? e['number']);
          if (n > 0) epSet.add(n);
        }
      }
      final total = _toInt(data['total_episodes'] ?? data['episode_count']);
      if (epSet.isEmpty && total > 0) {
        epSet.addAll(List<int>.generate(total, (i) => i + 1));
      }
      final list = epSet.toList()..sort();

      if (!mounted) return;
      setState(() {
        _drama = <String, dynamic>{
          'id': widget.dramaId,
          'title': '${data['title'] ?? ''}',
          'cover': '${data['cover'] ?? ''}',
          'desc': '${data['description'] ?? ''}',
          'tags': data['tags'] ?? const <dynamic>[],
          'totalEpisodes': total > 0 ? total : list.length,
          'availableEpisodes': list.length,
          'isFinished': _isTrue(data['is_finished']),
          'score': _toDouble(data['score']),
        };
        _episodes = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '详情加载失败，请检查网络后重试';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _drama?['title']?.toString() ?? '加载中...',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null || _drama == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 48, color: Colors.white54),
            const SizedBox(height: 12),
            Text(_error ?? '加载失败'),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadDetail,
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }

    final drama = _drama!;
    final tags = drama['tags'] as List<dynamic>;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            height: 240,
            child: CoverImage(
              '${drama['cover'] ?? ''}',
              fit: BoxFit.contain,
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${drama['title'] ?? ''}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      drama['isFinished'] == true ? '已完结' : '连载中',
                      style: const TextStyle(color: Colors.amber),
                    ),
                    const SizedBox(width: 16),
                    Text(
                      drama['isFinished'] == true
                          ? '全${drama['totalEpisodes']}集'
                          : '更新至${drama['availableEpisodes']}集',
                    ),
                    const SizedBox(width: 16),
                    Text('${(drama['score'] as double).toStringAsFixed(1)}分'),
                  ],
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: tags
                        .map(
                          (tag) => Chip(
                            label: Text(
                              tag is Map
                                  ? '${tag['name'] ?? tag['title'] ?? tag}'
                                  : tag.toString(),
                            ),
                            backgroundColor: Colors.amber.withOpacity(0.2),
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 16),
                Text('${drama['desc'] ?? ''}'),
                const SizedBox(height: 24),
                Text(
                  '剧集列表（${_episodes.length}）',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                if (_episodes.isEmpty)
                  const Text('暂无可播放的剧集')
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _episodes
                        .map(
                          (ep) => ElevatedButton(
                            onPressed: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => PlayerPage(
                                  dramaId: widget.dramaId,
                                  episode: ep,
                                  dramaTitle: '${drama['title'] ?? ''}',
                                ),
                              ),
                            ),
                            child: Text('第$ep集'),
                          ),
                        )
                        .toList(),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PlayerPage extends StatefulWidget {
  const PlayerPage({
    super.key,
    required this.dramaId,
    required this.episode,
    required this.dramaTitle,
  });

  final int dramaId;
  final int episode;
  final String dramaTitle;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _initPlayer();
    _startProgressTimer();
  }

  Future<void> _initPlayer() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final old = _controller;
    _controller = null;
    if (old != null) {
      await old.dispose();
    }

    try {
      final resp = await ApiClient.instance.postJson(
        '/api/videos/${widget.dramaId}/episodes/${widget.episode}/playback',
        <String, dynamic>{},
      );
      final data = resp['data'] as Map<String, dynamic>?;
      final streams = data?['streams'] as Map<String, dynamic>?;
      final url =
          '${streams?['main'] ?? streams?['preview'] ?? data?['video_url'] ?? ''}'
              .trim();
      if (url.isEmpty) throw Exception('未获取到播放地址');

      final controller = VideoPlayerController.networkUrl(
        Uri.parse(url),
        httpHeaders: const <String, String>{
          'User-Agent': kUserAgent,
          'Referer': 'https://huangguoai.com/',
        },
      );
      await controller.initialize();
      await controller.play();

      final prefs = await SharedPreferences.getInstance();
      final savedTime =
          prefs.getDouble('progress_${widget.dramaId}_${widget.episode}');
      if (savedTime != null && savedTime > 0) {
        await controller.seekTo(Duration(seconds: savedTime.toInt()));
      }

      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '视频加载失败，请检查网络后重试\n$e';
      });
    }
  }

  void _startProgressTimer() {
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      final c = _controller;
      if (c != null && c.value.isInitialized) {
        _saveProgress(c);
      }
    });
  }

  Future<void> _saveProgress(VideoPlayerController c) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(
      'progress_${widget.dramaId}_${widget.episode}',
      c.value.position.inSeconds.toDouble(),
    );
    await prefs.setInt('last_drama_id', widget.dramaId);
    await prefs.setInt('last_episode', widget.episode);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.dramaTitle} - 第${widget.episode}集',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 48, color: Colors.white54),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _initPlayer,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  ),
                )
              : c == null
                  ? const Center(child: Text('播放器未就绪'))
                  : Column(
                      children: [
                        AspectRatio(
                          aspectRatio: c.value.aspectRatio > 0
                              ? c.value.aspectRatio
                              : 16 / 9,
                          child: VideoPlayer(c),
                        ),
                        VideoProgressIndicator(c, allowScrubbing: true),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.replay_10),
                              onPressed: () => c.seekTo(
                                c.value.position - const Duration(seconds: 10),
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                c.value.isPlaying
                                    ? Icons.pause
                                    : Icons.play_arrow,
                              ),
                              onPressed: () {
                                setState(() {
                                  c.value.isPlaying ? c.pause() : c.play();
                                });
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.forward_10),
                              onPressed: () => c.seekTo(
                                c.value.position + const Duration(seconds: 10),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
    );
  }
}

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  List<Map<String, dynamic>> _history = <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final lastDramaId = prefs.getInt('last_drama_id');
    final lastEpisode = prefs.getInt('last_episode');
    if (!mounted) return;
    if (lastDramaId != null && lastEpisode != null) {
      setState(() {
        _history = <Map<String, dynamic>>[
          <String, dynamic>{
            'dramaId': lastDramaId,
            'episode': lastEpisode,
          }
        ];
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('观看历史'),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete),
            onPressed: () async {
              final prefs = await SharedPreferences.getInstance();
              await prefs.remove('last_drama_id');
              await prefs.remove('last_episode');
              if (!mounted) return;
              setState(() => _history.clear());
            },
          ),
        ],
      ),
      body: _history.isEmpty
          ? const Center(child: Text('暂无观看历史'))
          : ListView.builder(
              itemCount: _history.length,
              itemBuilder: (context, index) {
                final item = _history[index];
                return ListTile(
                  title: Text('短剧 ID: ${item['dramaId']}'),
                  subtitle: Text('第${item['episode']}集'),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) =>
                          DetailPage(dramaId: item['dramaId'] as int),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _DiagItem {
  _DiagItem(this.name, this.detail, {this.state = 0});

  final String name;
  final String detail;

  /// 0 = 测试中, 1 = 成功, -1 = 失败
  final int state;
}

class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key, required this.coverUrl});

  final String coverUrl;

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage> {
  final List<_DiagItem> _items = <_DiagItem>[];
  bool _running = true;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<Uint8List> _download(
    HttpClient client,
    String url, {
    Map<String, String>? headers,
    String? method,
    String? body,
  }) async {
    final req = await client
        .openUrl(method ?? 'GET', Uri.parse(url))
        .timeout(const Duration(seconds: 10));
    req.headers.set('User-Agent', kUserAgent);
    headers?.forEach((k, v) => req.headers.set(k, v));
    if (body != null) {
      req.headers.set('Content-Type', 'application/json');
      req.write(body);
    }
    final resp = await req.close().timeout(const Duration(seconds: 10));
    final bytes = await resp
        .fold<List<int>>(<int>[], (a, b) => a..addAll(b))
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw HttpException('HTTP ${resp.statusCode}');
    }
    return Uint8List.fromList(bytes);
  }

  Future<String> _probeJson(String url, {String? body}) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final bytes = await _download(
        client,
        url,
        headers: const <String, String>{'Accept': 'application/json'},
        method: body == null ? 'GET' : 'POST',
        body: body,
      );
      final text = utf8.decode(bytes, allowMalformed: true);
      final data = json.decode(text);
      if (data is Map && data['data'] != null) {
        return 'OK ${bytes.length}B';
      }
      return 'FAIL 返回异常 ${text.substring(0, text.length.clamp(0, 100))}';
    } catch (e) {
      return 'ERR $e';
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _probeImage(String url) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final raw = await _download(
        client,
        url,
        headers: const <String, String>{
          'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
          'Referer': 'https://huangguoai.com/',
        },
      );
      final plain = CoverCodec.decodeImageBytes(raw);
      if (raw.isEmpty) return 'FAIL 空响应';
      if (plain == null) {
        return 'FAIL 原始 ${raw.length}B 文件头 ${_hexHead(raw)} 解密/识别失败';
      }
      final isPlain = CoverCodec.looksLikeImage(raw);
      return 'OK 原始 ${raw.length}B 文件头 ${_hexHead(raw)} → ${isPlain ? '明文图片' : 'AES 解密成功'} ${plain.length}B 文件头 ${_hexHead(plain)}';
    } catch (e) {
      return 'ERR $e';
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _probe(
    String name,
    Future<String> Function() fn, {
    bool isImage = false,
  }) async {
    if (!mounted) return;
    setState(() => _items.add(_DiagItem(name, '测试中...')));
    final idx = _items.length - 1;
    String detail;
    try {
      detail = (await fn()).replaceAll('\n', ' ');
    } catch (e) {
      detail = 'ERR $e';
    }
    final ok = !detail.startsWith('ERR') && !detail.startsWith('FAIL');
    if (!mounted) return;
    setState(() {
      _items[idx] = _DiagItem(
        name,
        detail.length > 260 ? detail.substring(0, 260) : detail,
        state: ok ? 1 : -1,
      );
    });
  }

  Future<void> _run() async {
    setState(() {
      _items.clear();
      _running = true;
    });

    await _probe(
      '列表接口 ctb09.ir95e08v.cc',
      () => _probeJson('https://ctb09.ir95e08v.cc/api/videos?page=1&sort=hot'),
    );
    await _probe(
      '列表接口 huangguoai.com',
      () => _probeJson('https://huangguoai.com/api/videos?page=1&sort=hot'),
    );
    await _probe(
      '搜索接口 /api/search?q=女友',
      () => _probeJson(
        'https://ctb09.ir95e08v.cc/api/search?q=${Uri.encodeQueryComponent('女友')}',
      ),
    );
    await _probe(
      '热搜词接口 /api/search/hot',
      () => _probeJson('https://ctb09.ir95e08v.cc/api/search/hot'),
    );
    await _probe(
      '榜单接口 /api/ranks/hot',
      () => _probeJson('https://ctb09.ir95e08v.cc/api/ranks/hot'),
    );

    final raw = widget.coverUrl.trim().isNotEmpty
        ? widget.coverUrl.trim()
        : 'https://pic.bnghgs.cn$kSampleCoverPath';
    final uri = Uri.tryParse(raw);
    final path = (uri != null && uri.path.isNotEmpty)
        ? uri.path
        : kSampleCoverPath;

    await _probe(
      '封面原地址（含签名参数）',
      () => _probeImage(raw),
      isImage: true,
    );
    for (final h in kCoverHosts) {
      if (uri != null && h == uri.host) continue;
      await _probe(
        '封面镜像 https://$h（去签名）',
        () => _probeImage('https://$h$path'),
        isImage: true,
      );
    }
    await _probe(
      '封面 WebP 镜像 new2.bnghgs.cn',
      () => _probeImage('https://new2.bnghgs.cn$path.webp'),
      isImage: true,
    );
    await _probe(
      '封面纯 HTTP 镜像 new2.bnghgs.cn',
      () => _probeImage('http://new2.bnghgs.cn$path'),
      isImage: true,
    );
    await _probe(
      '播放接口（第1集）',
      () => _probeJson(
        'https://ctb09.ir95e08v.cc/api/videos/12/episodes/1/playback',
        body: '{}',
      ),
    );

    if (mounted) {
      setState(() => _running = false);
    }
  }

  Future<void> _copyAll() async {
    final text = _items
        .map((e) =>
            '${e.state == 1 ? '[OK]' : e.state == -1 ? '[FAIL]' : '[..]'} ${e.name}: ${e.detail}')
        .join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('诊断结果已复制到剪贴板')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('网络诊断'),
        actions: [
          IconButton(
            tooltip: '复制结果',
            icon: const Icon(Icons.copy),
            onPressed: _copyAll,
          ),
          IconButton(
            tooltip: '重新测试',
            icon: const Icon(Icons.refresh),
            onPressed: _running ? null : _run,
          ),
        ],
      ),
      body: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 8),
        itemCount: _items.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final it = _items[index];
          final Widget icon = it.state == 0
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  it.state == 1 ? Icons.check_circle : Icons.error,
                  color: it.state == 1 ? Colors.green : Colors.red,
                );
          return ListTile(
            leading: icon,
            title: Text(it.name),
            subtitle: Text(it.detail, style: const TextStyle(fontSize: 12)),
          );
        },
      ),
    );
  }
}
