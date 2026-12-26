import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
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
  'new2.bnghgs.cn',
  'new.bnghgs.cn',
  'image.bnghgs.cn',
  'pic.bnghgs.cn',
];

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
        if (resp.statusCode == 200) {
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
        if (resp.statusCode == 200) {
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

/// 带镜像回退的封面图：加载失败自动换域名重试。
class FallbackImage extends StatefulWidget {
  const FallbackImage(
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
  State<FallbackImage> createState() => _FallbackImageState();
}

class _FallbackImageState extends State<FallbackImage> {
  late List<String> _candidates;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _candidates = _buildCandidates(widget.url);
  }

  @override
  void didUpdateWidget(covariant FallbackImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _candidates = _buildCandidates(widget.url);
      _index = 0;
    }
  }

  static List<String> _buildCandidates(String raw) {
    final url = raw.trim();
    if (url.isEmpty) return <String>[];
    final uri = Uri.tryParse(url);
    if (uri == null) return <String>[url];

    final out = <String>[url];
    if (kCoverHosts.contains(uri.host)) {
      for (final h in kCoverHosts) {
        if (h != uri.host) out.add(uri.replace(host: h).toString());
      }
    }
    // 去掉签名参数再试一次
    if (uri.query.isNotEmpty) {
      out.add(uri.replace(query: '').toString());
    }
    return out.toSet().toList();
  }

  Widget _placeholder() {
    return Container(
      color: Colors.grey[800],
      alignment: Alignment.center,
      child: const Icon(Icons.movie_creation_outlined, color: Colors.white54),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_candidates.isEmpty) return _placeholder();
    return Image.network(
      _candidates[_index],
      fit: widget.fit,
      width: widget.width,
      height: widget.height,
      headers: const <String, String>{
        'User-Agent': kUserAgent,
        'Referer': 'https://huangguoai.com/',
      },
      errorBuilder: (context, error, stackTrace) {
        if (_index < _candidates.length - 1) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _index < _candidates.length - 1) {
              setState(() => _index++);
            }
          });
        }
        return _placeholder();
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
  final List<Map<String, dynamic>> _dramas = [];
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
        if (_filterSort == 'hot') 'sort': 'hot',
        if (_filterSort == 'new') 'sort': 'new',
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
          .map((item) => <String, dynamic>{
                'id': _toInt(item['id']),
                'title': '${item['title'] ?? ''}',
                'cover': '${item['cover'] ?? ''}',
                'score': _toDouble(item['score']),
                'episodes': _toInt(
                    item['episode_count'] ?? item['total_episodes'] ?? 1),
                'isFinished': _isTrue(item['is_finished']),
                'tags': item['tags'] ?? const <dynamic>[],
                'desc': '${item['description'] ?? ''}',
              })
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
            icon: const Icon(Icons.filter_list),
            onPressed: _showFilterDialog,
          ),
          IconButton(
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const HistoryPage()),
            ),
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
      builder: (context) => AlertDialog(
        title: const Text('筛选条件'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('状态'),
            Row(
              children: [
                FilterChip(
                  label: const Text('全部'),
                  selected: _filterStatus == 'all',
                  onSelected: (selected) {
                    setState(() => _filterStatus = 'all');
                  },
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('已完结'),
                  selected: _filterStatus == 'completed',
                  onSelected: (selected) {
                    setState(() => _filterStatus = 'completed');
                  },
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('连载中'),
                  selected: _filterStatus == 'unfinished',
                  onSelected: (selected) {
                    setState(() => _filterStatus = 'unfinished');
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            const Text('排序'),
            Row(
              children: [
                FilterChip(
                  label: const Text('热门'),
                  selected: _filterSort == 'hot',
                  onSelected: (selected) {
                    setState(() => _filterSort = 'hot');
                  },
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('最新'),
                  selected: _filterSort == 'new',
                  onSelected: (selected) {
                    setState(() => _filterSort = 'new');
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
                child: FallbackImage('${drama['cover'] ?? ''}'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${drama['title'] ?? ''}',
                    maxLines: 2,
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
      final resp = await ApiClient.instance.getJson('/api/videos/${widget.dramaId}');
      final data = resp['data'] as Map<String, dynamic>?;
      if (data == null) throw Exception('no data');

      final epSet = <int>{};
      for (final e in (data['episodes'] as List<dynamic>? ?? const <dynamic>[])) {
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
            child: FallbackImage(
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
      final url = '${streams?['main'] ?? streams?['preview'] ?? data?['video_url'] ?? ''}'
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
