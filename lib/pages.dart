import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import 'core.dart';
import 'cover.dart';
import 'stores.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final List<Map<String, dynamic>> _dramas = <Map<String, dynamic>>[];
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  bool _noMore = false;
  int _nextPage = 1;
  int _totalPages = 1;
  String _filterStatus = 'all';
  String _filterSort = 'hot';
  bool _isVIP = true;
  int _updates = 0;
  DateTime? _lastCheck;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadVIPStatus();
    CoverConfig.ensureLoaded();
    _loadDramas();
    _checkUpdates();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkUpdates();
    }
  }

  Future<void> _loadVIPStatus() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _isVIP = prefs.getBool('isVIP') ?? true);
  }

  Future<void> _checkUpdates({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _lastCheck != null &&
        now.difference(_lastCheck!) < const Duration(seconds: 10)) {
      return;
    }
    _lastCheck = now;
    try {
      final n = await FollowStore.checkUpdates();
      if (!mounted) return;
      setState(() => _updates = n);
    } catch (_) {
      // 检查失败不影响首页
    }
  }

  Future<void> _loadDramas({bool append = false}) async {
    if (append && (_loadingMore || _loading || _noMore)) return;
    setState(() {
      if (append) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
        _dramas.clear();
        _nextPage = 1;
        _totalPages = 1;
        _noMore = false;
      }
    });

    try {
      final rules = await BlockStore.loadRules();
      final collected = <Map<String, dynamic>>[];
      var requests = 0;
      Object? lastErr;

      while (requests < 8) {
        final page = _nextPage;
        if (page > _totalPages) break;
        try {
          final resp = await ApiClient.instance
              .getJson('/api/videos?page=$page&sort=$_filterSort');
          requests++;
          final data = resp['data'] as Map<String, dynamic>?;
          final items =
              (data?['items'] as List<dynamic>?) ?? const <dynamic>[];
          final pagination = data?['pagination'] as Map<String, dynamic>?;
          final pages = toInt(pagination?['pages']);
          _totalPages = pages > 0 ? pages : page;
          _nextPage = page + 1;
          for (final e in items) {
            if (e is! Map<String, dynamic>) continue;
            final d = mapDrama(e);
            if (_filterStatus == 'completed' && d['isFinished'] != true) {
              continue;
            }
            if (_filterStatus == 'unfinished' && d['isFinished'] == true) {
              continue;
            }
            if (rules.blocks(d)) continue;
            collected.add(d);
          }
          if (_nextPage > _totalPages) break;
          if (collected.length >= 12) break;
          if (requests >= 4 && collected.isNotEmpty) break;
        } catch (e) {
          lastErr = e;
          break;
        }
      }

      if (!mounted) return;
      setState(() {
        if (_nextPage > _totalPages) _noMore = true;
        _dramas.addAll(collected);
        if (collected.isEmpty && lastErr != null) {
          _error = '加载失败，请检查网络后重试';
        } else {
          _error = null;
        }
      });
      if (append && collected.isEmpty && lastErr != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('加载更多失败，请重试')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      if (!append) {
        setState(() => _error = '加载失败，请检查网络后重试');
      } else {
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
    if (_loadingMore || _noMore) return;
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

  Future<void> _openFollow() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const FollowPage()),
    );
    if (!mounted) return;
    _checkUpdates(force: true);
    _loadDramas();
  }

  Future<void> _openBlockSettings() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const BlockSettingsPage()),
    );
    if (!mounted) return;
    _loadDramas();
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
            tooltip: '排行榜',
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
              if (value == 'follow') {
                _openFollow();
              } else if (value == 'block') {
                _openBlockSettings();
              } else if (value == 'history') {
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
                value: 'follow',
                child: ListTile(
                  leading: Icon(Icons.favorite),
                  title: Text('我的追剧'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              PopupMenuItem<String>(
                value: 'block',
                child: ListTile(
                  leading: Icon(Icons.block),
                  title: Text('屏蔽设置'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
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
      final msg = _error ??
          (_filterStatus != 'all'
              ? '没有符合条件的内容，试试切换筛选或在「屏蔽设置」里调整'
              : '暂无内容，可能被屏蔽设置过滤了');
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                _error != null ? Icons.cloud_off : Icons.video_library_outlined,
                size: 48,
                color: Colors.white54,
              ),
              const SizedBox(height: 12),
              Text(msg, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                children: [
                  ElevatedButton(
                    onPressed: () => _loadDramas(),
                    child: const Text('重新加载'),
                  ),
                  OutlinedButton(
                    onPressed: _openBlockSettings,
                    child: const Text('屏蔽设置'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final grid = RefreshIndicator(
      onRefresh: () async {
        await _loadDramas();
        await _checkUpdates(force: true);
      },
      child: GridView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          childAspectRatio: 3 / 4.5,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        padding: const EdgeInsets.all(8),
        itemCount: _dramas.length +
            (!_noMore && _nextPage <= _totalPages ? 1 : 0),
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
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => DetailPage(dramaId: drama['id'] as int),
                ),
              );
              if (!mounted) return;
              _checkUpdates();
              _loadDramas();
            },
          );
        },
      ),
    );
    if (_updates <= 0) return grid;
    return Column(
      children: [
        Material(
          color: Colors.amber.withOpacity(0.18),
          child: InkWell(
            onTap: _openFollow,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.notifications_active,
                      color: Colors.amber, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '有 $_updates 部追剧更新了，点击查看',
                      style: const TextStyle(color: Colors.amber, fontSize: 13),
                    ),
                  ),
                  const Icon(Icons.chevron_right,
                      color: Colors.amber, size: 18),
                ],
              ),
            ),
          ),
        ),
        Expanded(child: grid),
      ],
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
                    label: const Text('最近上新'),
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
                setState(() {
                  _nextPage = 1;
                  _totalPages = 1;
                  _noMore = false;
                });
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
  BlockRules _rules = BlockRules(<String>{}, <String>[]);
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
    _loadRules();
    _loadHotWords();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadRules() async {
    final rules = await BlockStore.loadRules();
    if (!mounted) return;
    _rules = rules;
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

    final startPage = append ? _page + 1 : 1;
    setState(() {
      if (append) {
        _loadingMore = true;
      } else {
        _loading = true;
        _error = null;
        _searched = true;
        _items.clear();
        _page = 1;
        _pages = 1;
      }
    });

    try {
      final collected = <Map<String, dynamic>>[];
      var page = startPage;
      var pages = _pages;
      Object? lastErr;
      while (page - startPage < 5) {
        try {
          final resp = await ApiClient.instance.getJson(
            '/api/search?q=${Uri.encodeQueryComponent(kw)}&page=$page',
          );
          final raw = resp['data'];
          final data = raw is Map<String, dynamic> ? raw : null;
          final items = (data?['items'] as List<dynamic>?) ?? const <dynamic>[];
          final pg = data?['pagination'] as Map<String, dynamic>?;
          final total = toInt(pg?['pages']);
          pages = total > 0 ? total : page;
          for (final e in items) {
            if (e is! Map<String, dynamic>) continue;
            final d = mapDrama(e);
            if (_rules.blocks(d)) continue;
            collected.add(d);
          }
          if (collected.isNotEmpty || page >= pages) break;
          page++;
        } catch (e) {
          lastErr = e;
          break;
        }
      }
      if (!mounted) return;
      setState(() {
        _page = page;
        _pages = pages;
        if (append) {
          _items.addAll(collected);
        } else {
          _items
            ..clear()
            ..addAll(collected);
        }
        _error = (lastErr != null && collected.isEmpty)
            ? '搜索失败，请检查网络后重试'
            : null;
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
        childAspectRatio: 3 / 4.5,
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
  String _type = 'hot';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final type = _type;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rules = await BlockStore.loadRules();
      final resp = await ApiClient.instance.getJson('/api/ranks/$type');
      final data = resp['data'] as Map<String, dynamic>?;
      final items = (data?['items'] as List<dynamic>?) ?? const <dynamic>[];
      final parsed = <Map<String, dynamic>>[];
      for (final e in items) {
        if (e is! Map<String, dynamic>) continue;
        final m = <String, dynamic>{
          'id': toInt(e['video_id'] ?? e['id']),
          'rank': toInt(e['rank']),
          'title': '${e['title'] ?? ''}',
          'cover': '${e['cover'] ?? ''}',
          'score': toDouble(e['score']),
          'episodes': toInt(e['episode_count'] ?? 1),
          'isFinished': isTrue(e['is_finished']),
          'cate': '${e['cate_name'] ?? ''}',
          'metricLabel': '${e['metric_label'] ?? ''}',
          'metricValue': '${e['metric_value'] ?? ''}',
          'tags': e['tags'] ?? const <dynamic>[],
        };
        if (rules.blocks(m)) continue;
        parsed.add(m);
      }
      if (!mounted) return;
      if (type != _type) return;
      setState(() {
        _items = parsed;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      if (type != _type) return;
      setState(() {
        _loading = false;
        _error = '榜单加载失败，请检查网络后重试';
      });
    }
  }

  Widget _buildList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 48, color: Colors.white54),
            const SizedBox(height: 12),
            Text(_error!),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _load,
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return const Center(child: Text('暂无榜单数据，可能被屏蔽设置过滤了'));
    }
    return RefreshIndicator(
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
                builder: (context) => DetailPage(dramaId: item['id'] as int),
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
                        color:
                            rank <= 3 ? Colors.amber : Colors.white70,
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
                      crossAxisAlignment: CrossAxisAlignment.start,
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
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('排行榜')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: SegmentedButton<String>(
              segments: const <ButtonSegment<String>>[
                ButtonSegment<String>(
                  value: 'hot',
                  label: Text('热榜'),
                  icon: Icon(Icons.local_fire_department),
                ),
                ButtonSegment<String>(
                  value: 'potential',
                  label: Text('潜力榜'),
                  icon: Icon(Icons.trending_up),
                ),
                ButtonSegment<String>(
                  value: 'recommend',
                  label: Text('推荐榜'),
                  icon: Icon(Icons.recommend),
                ),
              ],
              selected: <String>{_type},
              onSelectionChanged: (value) {
                final next = value.first;
                if (next == _type) return;
                setState(() {
                  _type = next;
                  _items = <Map<String, dynamic>>[];
                });
                _load();
              },
            ),
          ),
          Expanded(child: _buildList()),
        ],
      ),
    );
  }
}

class FollowPage extends StatefulWidget {
  const FollowPage({super.key});

  @override
  State<FollowPage> createState() => _FollowPageState();
}

class _FollowPageState extends State<FollowPage> {
  List<FollowedDrama> _items = <FollowedDrama>[];
  bool _loading = true;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await FollowStore.load();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    var n = 0;
    try {
      n = await FollowStore.checkUpdates();
    } catch (_) {}
    await _reload();
    if (!mounted) return;
    setState(() => _checking = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(n > 0 ? '检查完成：$n 部剧有更新' : '检查完成：全部都是最新剧集'),
      ),
    );
  }

  Future<void> _unfollow(FollowedDrama d) async {
    await FollowStore.unfollow(d.id);
    await _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已取消追剧《${d.title}》')),
    );
  }

  Future<void> _open(FollowedDrama d) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => DetailPage(dramaId: d.id)),
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的追剧'),
        actions: [
          if (_checking)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else
            IconButton(
              tooltip: '检查更新',
              icon: const Icon(Icons.refresh),
              onPressed: _check,
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      '还没有追剧\n\n打开任意短剧详情页，点右上角的 ♡ 即可追剧。\n有新剧集时会在首页提醒你。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _check,
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, indent: 16, endIndent: 16),
                    itemBuilder: (context, index) {
                      final d = _items[index];
                      final diff = d.latestEpisodes - d.knownEpisodes;
                      final status = d.isFinished
                          ? '已完结 · 全${d.latestEpisodes}集'
                          : '更新至第${d.latestEpisodes}集';
                      return InkWell(
                        onTap: () => _open(d),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: SizedBox(
                                  width: 60,
                                  height: 84,
                                  child: CoverImage(d.cover),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      d.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      status,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                      ),
                                    ),
                                    if (d.hasUpdate) ...[
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.amber,
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          diff > 0 ? '有更新 +$diff集' : '有更新',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Colors.black,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: '取消追剧',
                                icon: const Icon(Icons.remove_circle_outline),
                                onPressed: () => _unfollow(d),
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

class BlockSettingsPage extends StatefulWidget {
  const BlockSettingsPage({super.key});

  @override
  State<BlockSettingsPage> createState() => _BlockSettingsPageState();
}

class _BlockSettingsPageState extends State<BlockSettingsPage> {
  Set<String> _tags = <String>{};
  List<String> _keywords = <String>[];
  bool _loading = true;
  final TextEditingController _tagInput = TextEditingController();
  final TextEditingController _kwInput = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _tagInput.dispose();
    _kwInput.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final tags = await BlockStore.loadTags();
    final kws = await BlockStore.loadKeywords();
    if (!mounted) return;
    setState(() {
      _tags = tags;
      _keywords = kws;
      _loading = false;
    });
  }

  Future<void> _toggleTag(String tag, bool selected) async {
    setState(() {
      if (selected) {
        _tags.add(tag);
      } else {
        _tags.remove(tag);
      }
    });
    await BlockStore.saveTags(_tags);
  }

  Future<void> _addCustomTag() async {
    final t = _tagInput.text.trim();
    if (t.isEmpty) return;
    _tagInput.clear();
    if (_tags.contains(t)) return;
    setState(() => _tags.add(t));
    await BlockStore.saveTags(_tags);
  }

  Future<void> _addKeyword() async {
    final k = _kwInput.text.trim();
    if (k.isEmpty) return;
    _kwInput.clear();
    if (_keywords.contains(k)) return;
    setState(() => _keywords.add(k));
    await BlockStore.saveKeywords(_keywords);
  }

  Future<void> _removeKeyword(String k) async {
    setState(() => _keywords.remove(k));
    await BlockStore.saveKeywords(_keywords);
  }

  Future<void> _reset() async {
    await BlockStore.resetDefault();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已恢复默认：只屏蔽「男同」')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final allTags = <String>{...kCuratedTags, ..._tags}.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('屏蔽设置'),
        actions: [
          TextButton(
            onPressed: _reset,
            child: const Text('恢复默认'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const Text(
                  '屏蔽标签（首页、搜索、排行榜、我的追剧都会自动过滤）',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                const Text(
                  '默认已屏蔽「男同」，可继续勾选其它不想看的标签，点选后自动保存。',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: allTags
                      .map(
                        (tag) => FilterChip(
                          label: Text(tag),
                          selected: _tags.contains(tag),
                          onSelected: (v) => _toggleTag(tag, v),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _tagInput,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          hintText: '添加自定义标签，如：耽美',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _addCustomTag(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _addCustomTag,
                      child: const Text('添加'),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                const Text(
                  '屏蔽标题关键词（标题包含关键词的短剧会被隐藏）',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                if (_keywords.isNotEmpty) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _keywords
                        .map(
                          (k) => InputChip(
                            label: Text(k),
                            onDeleted: () => _removeKeyword(k),
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _kwInput,
                        textInputAction: TextInputAction.done,
                        decoration: const InputDecoration(
                          hintText: '输入要屏蔽的标题关键词',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _addKeyword(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _addKeyword,
                      child: const Text('添加'),
                    ),
                  ],
                ),
              ],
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
  int _latestEpisodes = 0;
  bool _loading = true;
  bool _followed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final followed = await FollowStore.isFollowed(widget.dramaId);
    if (!mounted) return;
    setState(() => _followed = followed);
    await _loadDetail();
  }

  Future<void> _loadDetail() async {
    if (_drama == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final resp =
          await ApiClient.instance.getJson('/api/videos/${widget.dramaId}');
      final data = resp['data'] as Map<String, dynamic>?;
      if (data == null) throw Exception('no data');

      final epSet = <int>{};
      for (final e
          in (data['episodes'] as List<dynamic>? ?? const <dynamic>[])) {
        if (e is Map) {
          final n = toInt(e['ep_num'] ?? e['episode'] ?? e['number']);
          if (n > 0) epSet.add(n);
        }
      }
      final totalFromApi = toInt(data['total_episodes']);
      final countFromApi = toInt(data['episode_count']);
      if (epSet.isEmpty) {
        final total = totalFromApi > 0 ? totalFromApi : countFromApi;
        if (total > 0) {
          epSet.addAll(List<int>.generate(total, (i) => i + 1));
        }
      }
      final list = epSet.toList()..sort();
      var latest = countFromApi;
      if (totalFromApi > latest) latest = totalFromApi;
      if (list.length > latest) latest = list.length;
      if (latest <= 0) latest = list.length;

      final title = '${data['title'] ?? ''}';
      final cover = '${data['cover'] ?? ''}';
      final finished = isTrue(data['is_finished']);
      if (!mounted) return;
      setState(() {
        _drama = <String, dynamic>{
          'id': widget.dramaId,
          'title': title,
          'cover': cover,
          'desc': '${data['description'] ?? ''}',
          'tags': data['tags'] ?? const <dynamic>[],
          'totalEpisodes': latest,
          'availableEpisodes': list.length,
          'isFinished': finished,
          'score': toDouble(data['score']),
        };
        _episodes = list;
        _latestEpisodes = latest;
        _loading = false;
        _error = null;
      });
      if (_followed) {
        await FollowStore.markSeen(
          id: widget.dramaId,
          title: title,
          cover: cover,
          episodes: latest,
          isFinished: finished,
        );
      }
    } catch (e) {
      if (!mounted) return;
      final hadData = _drama != null;
      setState(() {
        _loading = false;
        if (!hadData) _error = '详情加载失败，请检查网络后重试';
      });
      if (hadData) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('刷新失败，请检查网络')),
        );
      }
    }
  }

  Future<void> _toggleFollow() async {
    final drama = _drama;
    if (drama == null) return;
    final was = _followed;
    setState(() => _followed = !was);
    if (was) {
      await FollowStore.unfollow(widget.dramaId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已取消追剧')),
      );
    } else {
      await FollowStore.follow(
        id: widget.dramaId,
        title: '${drama['title'] ?? ''}',
        cover: '${drama['cover'] ?? ''}',
        episodes: _latestEpisodes,
        isFinished: drama['isFinished'] == true,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            drama['isFinished'] == true
                ? '已追剧，之后有新剧集也会提醒'
                : '已追剧，有更新会在首页提醒',
          ),
        ),
      );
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
        actions: [
          IconButton(
            tooltip: _followed ? '取消追剧' : '追剧',
            icon: Icon(
              _followed ? Icons.favorite : Icons.favorite_border,
              color: _followed ? Colors.redAccent : null,
            ),
            onPressed: _drama == null ? null : _toggleFollow,
          ),
          IconButton(
            tooltip: '刷新剧集',
            icon: const Icon(Icons.refresh),
            onPressed: _loadDetail,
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
    return RefreshIndicator(
      onRefresh: _loadDetail,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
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
                            ? '全$_latestEpisodes集'
                            : '更新至第$_latestEpisodes集',
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '${(drama['score'] as double).toStringAsFixed(1)}分',
                      ),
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
                                    episodes: _episodes,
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
    this.episodes = const <int>[],
  });

  final int dramaId;
  final int episode;
  final String dramaTitle;
  final List<int> episodes;

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  static const List<String> _qualities = <String>['main', 'hevc'];
  static const List<double> _speeds = <double>[0.75, 1.0, 1.25, 1.5, 2.0];

  VideoPlayerController? _controller;
  bool _loading = true;
  String? _error;
  Timer? _timer;
  Timer? _hideControlsTimer;
  List<int> _episodes = <int>[];
  int _index = 0;
  bool _advancing = false;
  Map<String, String> _streams = <String, String>{};
  String _quality = 'main';
  double _speed = 1.0;
  bool _fullscreen = false;
  bool _controlsVisible = true;
  bool _fitCover = false;
  int _loadToken = 0;

  int get _currentEpisode =>
      _episodes.isNotEmpty ? _episodes[_index] : widget.episode;

  @override
  void initState() {
    super.initState();
    _episodes = widget.episodes.isEmpty
        ? <int>[widget.episode]
        : List<int>.from(widget.episodes);
    var i = _episodes.indexOf(widget.episode);
    if (i < 0) {
      _episodes = <int>[widget.episode];
      i = 0;
    }
    _index = i;
    _bootstrap();
    _startProgressTimer();
  }

  Future<void> _bootstrap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _quality = prefs.getString('player_quality_v1') ?? 'main';
      _speed = prefs.getDouble('player_speed_v1') ?? 1.0;
    } catch (_) {}
    if (!mounted) return;
    await _initPlayer(refetch: true);
  }

  Future<void> _initPlayer({bool refetch = true, double? resumeAt}) async {
    final token = ++_loadToken;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    final old = _controller;
    _controller = null;
    if (old != null) {
      old.removeListener(_onPlayerValue);
      try {
        await old.dispose();
      } catch (_) {}
    }
    if (!mounted) return;
    final ep = _currentEpisode;
    try {
      if (refetch || _streams.isEmpty) {
        final resp = await ApiClient.instance.postJson(
          '/api/videos/${widget.dramaId}/episodes/$ep/playback',
          <String, dynamic>{},
        );
        final data = resp['data'] as Map<String, dynamic>?;
        final streams = data?['streams'] as Map<String, dynamic>?;
        final parsed = <String, String>{};
        if (streams != null) {
          for (final q in _qualities) {
            final u = '${streams[q] ?? ''}'.trim();
            if (u.isNotEmpty) parsed[q] = u;
          }
        }
        final fallback = '${data?['video_url'] ?? ''}'.trim();
        if (parsed.isEmpty && fallback.isNotEmpty) parsed['main'] = fallback;
        _streams = parsed;
      }
      if (_streams.isEmpty) throw Exception('未获取到播放地址');
      if (!_streams.containsKey(_quality)) _quality = _streams.keys.first;

      var startAt = resumeAt ?? 0.0;
      if (resumeAt == null) {
        try {
          final prefs = await SharedPreferences.getInstance();
          startAt = prefs.getDouble('progress_${widget.dramaId}_$ep') ?? 0.0;
        } catch (_) {}
      }

      try {
        await _startController(_streams[_quality]!, startAt, token);
      } catch (e) {
        if (_quality == 'hevc' && _streams.containsKey('main')) {
          _quality = 'main';
          await _saveQuality();
          if (mounted && token == _loadToken) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('H.265 播放失败，已自动切回 H.264 原画'),
              ),
            );
          }
          await _startController(_streams['main']!, startAt, token);
        } else {
          rethrow;
        }
      }
    } catch (e) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loading = false;
        _error = '视频加载失败，请检查网络后重试\n$e';
      });
    }
  }

  Future<void> _startController(
    String url,
    double startSeconds,
    int token,
  ) async {
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(url),
      httpHeaders: const <String, String>{
        'User-Agent': kUserAgent,
        'Referer': 'https://huangguoai.com/',
      },
    );
    try {
      await controller.initialize().timeout(const Duration(seconds: 25));
      if (!mounted || token != _loadToken) {
        await controller.dispose();
        return;
      }
      await controller.setPlaybackSpeed(_speed);
      if (startSeconds > 0) {
        final dur = controller.value.duration;
        if (dur > Duration.zero && startSeconds < dur.inSeconds - 3) {
          try {
            await controller.seekTo(
              Duration(seconds: startSeconds.round()),
            );
          } catch (_) {}
        }
      }
      await controller.play();
      if (!mounted || token != _loadToken) {
        await controller.dispose();
        return;
      }
      controller.addListener(_onPlayerValue);
      setState(() {
        _controller = controller;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      try {
        await controller.dispose();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> _saveQuality() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('player_quality_v1', _quality);
    } catch (_) {}
  }

  Future<void> _switchQuality(String q) async {
    if (q == _quality) return;
    if (!_streams.containsKey(q)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前剧集暂未提供 H.265 转码，只有 H.264 原画')),
      );
      return;
    }
    final pos = _controller?.value.position.inSeconds.toDouble() ?? 0.0;
    _quality = q;
    await _saveQuality();
    if (!mounted) return;
    await _initPlayer(refetch: false, resumeAt: pos);
  }

  Future<void> _setSpeed(double v) async {
    _speed = v;
    if (mounted) setState(() {});
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('player_speed_v1', v);
    } catch (_) {}
    try {
      await _controller?.setPlaybackSpeed(v);
    } catch (_) {}
  }

  String _qualityLabel(String q) {
    if (q == 'hevc') return 'H.265 省流';
    if (q == 'main') return 'H.264 原画';
    return q;
  }

  String _formatSpeed(double v) {
    if (v == v.roundToDouble()) return '${v.toStringAsFixed(1)}x';
    return '${v}x';
  }

  String _fmtDuration(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    final mm = m.toString().padLeft(2, '0');
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:$mm:$ss' : '$mm:$ss';
  }

  void _onPlayerValue() {
    final c = _controller;
    if (c == null || _advancing) return;
    final v = c.value;
    if (!v.isInitialized || v.duration <= Duration.zero) return;
    if (v.position >= v.duration - const Duration(milliseconds: 400)) {
      if (_index < _episodes.length - 1) {
        _advancing = true;
        _nextEpisode();
      }
    }
  }

  Future<void> _nextEpisode() async {
    if (_index >= _episodes.length - 1 || _loading) {
      _advancing = false;
      return;
    }
    _streams = <String, String>{};
    setState(() => _index++);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('正在播放第$_currentEpisode集'),
          duration: const Duration(seconds: 2),
        ),
      );
    }
    await _initPlayer(refetch: true);
    _advancing = false;
  }

  void _togglePlay(VideoPlayerController c) {
    if (c.value.isPlaying) {
      c.pause();
    } else {
      c.play();
    }
    if (_fullscreen) _scheduleHideControls();
  }

  void _scheduleHideControls() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _fullscreen) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    if (!_fullscreen) return;
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHideControls();
  }

  Future<void> _enterFullscreen() async {
    setState(() {
      _fullscreen = true;
      _controlsVisible = true;
    });
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _scheduleHideControls();
  }

  Future<void> _exitFullscreen() async {
    _hideControlsTimer?.cancel();
    if (mounted) {
      setState(() {
        _fullscreen = false;
        _controlsVisible = true;
      });
    }
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _showQualitySheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                '清晰度',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: Icon(
                _quality == 'main'
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
              ),
              title: const Text('H.264 原画（码率最高，推荐）'),
              subtitle: const Text('兼容性最好，所有剧集都可用'),
              onTap: () {
                Navigator.pop(ctx);
                _switchQuality('main');
              },
            ),
            ListTile(
              enabled: _streams.containsKey('hevc'),
              leading: Icon(
                _quality == 'hevc'
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
              ),
              title: const Text('H.265（HEVC 省流）'),
              subtitle: Text(
                _streams.containsKey('hevc')
                    ? '同等分辨率下更省流量，部分剧集提供'
                    : '当前剧集暂无 H.265 转码',
              ),
              onTap: _streams.containsKey('hevc')
                  ? () {
                      Navigator.pop(ctx);
                      _switchQuality('hevc');
                    }
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  void _showSpeedSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              title: Text(
                '播放倍速',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _speeds
                  .map(
                    (v) => ChoiceChip(
                      label: Text(_formatSpeed(v)),
                      selected: (_speed - v).abs() < 0.001,
                      onSelected: (_) {
                        Navigator.pop(ctx);
                        _setSpeed(v);
                      },
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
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
    try {
      final prefs = await SharedPreferences.getInstance();
      final ep = _currentEpisode;
      await prefs.setDouble(
        'progress_${widget.dramaId}_$ep',
        c.value.position.inSeconds.toDouble(),
      );
      await prefs.setInt('last_drama_id', widget.dramaId);
      await prefs.setInt('last_episode', ep);
    } catch (_) {}
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _timer?.cancel();
    _controller?.removeListener(_onPlayerValue);
    _controller?.dispose();
    if (_fullscreen) {
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.portraitUp,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  Widget _buildVideoSurface(
    VideoPlayerController c, {
    required bool fullscreen,
  }) {
    final ratio = c.value.aspectRatio > 0 ? c.value.aspectRatio : 16 / 9;
    if (!fullscreen) {
      return AspectRatio(aspectRatio: ratio, child: VideoPlayer(c));
    }
    if (_fitCover) {
      final size = c.value.size;
      final w = size.width > 0 ? size.width : 720.0;
      final h = size.height > 0 ? size.height : 1280.0;
      return ClipRect(
        child: SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: w,
              height: h,
              child: VideoPlayer(c),
            ),
          ),
        ),
      );
    }
    return Center(
      child: AspectRatio(aspectRatio: ratio, child: VideoPlayer(c)),
    );
  }

  Widget _buildFullscreenOverlay(VideoPlayerController c) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[
            Colors.black54,
            Colors.transparent,
            Colors.transparent,
            Colors.black54,
          ],
          stops: <double>[0.0, 0.25, 0.7, 1.0],
        ),
      ),
      child: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '退出全屏',
                  icon: const Icon(Icons.fullscreen_exit, color: Colors.white),
                  onPressed: _exitFullscreen,
                ),
                Expanded(
                  child: Text(
                    '${widget.dramaTitle} · 第$_currentEpisode集',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    _showQualitySheet();
                    _scheduleHideControls();
                  },
                  child: Text(
                    _qualityLabel(_quality),
                    style: const TextStyle(color: Colors.amber),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    _showSpeedSheet();
                    _scheduleHideControls();
                  },
                  child: Text(
                    _formatSpeed(_speed),
                    style: const TextStyle(color: Colors.amber),
                  ),
                ),
                IconButton(
                  tooltip: _fitCover ? '适应屏幕' : '铺满屏幕',
                  icon: Icon(
                    _fitCover ? Icons.fit_screen : Icons.crop_free,
                    color: Colors.white,
                  ),
                  onPressed: () {
                    setState(() => _fitCover = !_fitCover);
                    _scheduleHideControls();
                  },
                ),
              ],
            ),
            const Spacer(),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: c,
              builder: (context, v, _) {
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      iconSize: 38,
                      icon: const Icon(Icons.replay_10, color: Colors.white),
                      onPressed: () {
                        c.seekTo(v.position - const Duration(seconds: 10));
                        _scheduleHideControls();
                      },
                    ),
                    IconButton(
                      iconSize: 56,
                      icon: Icon(
                        v.isPlaying
                            ? Icons.pause_circle_filled
                            : Icons.play_circle_filled,
                        color: Colors.white,
                      ),
                      onPressed: () => _togglePlay(c),
                    ),
                    IconButton(
                      iconSize: 38,
                      icon: const Icon(Icons.forward_10, color: Colors.white),
                      onPressed: () {
                        c.seekTo(v.position + const Duration(seconds: 10));
                        _scheduleHideControls();
                      },
                    ),
                    if (_index < _episodes.length - 1)
                      IconButton(
                        iconSize: 34,
                        tooltip: '下一集',
                        icon: const Icon(Icons.skip_next, color: Colors.white),
                        onPressed: _nextEpisode,
                      ),
                  ],
                );
              },
            ),
            const Spacer(),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: c,
              builder: (context, v, _) {
                final dur = v.duration.inMilliseconds <= 0
                    ? 1
                    : v.duration.inMilliseconds;
                final pos =
                    v.position.inMilliseconds.clamp(0, dur).toDouble();
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Text(
                        _fmtDuration(v.position),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                      Expanded(
                        child: Slider(
                          value: pos,
                          min: 0,
                          max: dur.toDouble(),
                          onChanged: (val) {
                            c.seekTo(Duration(milliseconds: val.round()));
                          },
                          onChangeEnd: (_) => _scheduleHideControls(),
                        ),
                      ),
                      Text(
                        _fmtDuration(v.duration),
                        style:
                            const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }

  Widget _buildFullscreen() {
    final c = _controller;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _exitFullscreen();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: c == null || _loading || _error != null
            ? Stack(
                children: [
                  Center(
                    child: _loading
                        ? const CircularProgressIndicator()
                        : Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              _error ?? '播放器未就绪',
                              style: const TextStyle(color: Colors.white),
                              textAlign: TextAlign.center,
                            ),
                          ),
                  ),
                  SafeArea(
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: IconButton(
                        tooltip: '退出全屏',
                        icon: const Icon(
                          Icons.fullscreen_exit,
                          color: Colors.white,
                        ),
                        onPressed: _exitFullscreen,
                      ),
                    ),
                  ),
                ],
              )
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleControls,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildVideoSurface(c, fullscreen: true),
                    if (_controlsVisible) _buildFullscreenOverlay(c),
                  ],
                ),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_fullscreen) return _buildFullscreen();
    final c = _controller;
    final hasNext = _index < _episodes.length - 1;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${widget.dramaTitle} - 第$_currentEpisode集',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: '刷新本集',
            icon: const Icon(Icons.refresh),
            onPressed: _loading
                ? null
                : () {
                    _streams = <String, String>{};
                    _initPlayer(refetch: true);
                  },
          ),
        ],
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
                        const Icon(
                          Icons.error_outline,
                          size: 48,
                          color: Colors.white54,
                        ),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: () {
                            _streams = <String, String>{};
                            _initPlayer(refetch: true);
                          },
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
                        _buildVideoSurface(c, fullscreen: false),
                        VideoProgressIndicator(
                          c,
                          allowScrubbing: true,
                          padding: const EdgeInsets.symmetric(vertical: 6),
                        ),
                        ValueListenableBuilder<VideoPlayerValue>(
                          valueListenable: c,
                          builder: (context, v, _) => Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.replay_10),
                                onPressed: () => c.seekTo(
                                  v.position - const Duration(seconds: 10),
                                ),
                              ),
                              IconButton(
                                iconSize: 36,
                                icon: Icon(
                                  v.isPlaying
                                      ? Icons.pause
                                      : Icons.play_arrow,
                                ),
                                onPressed: () => _togglePlay(c),
                              ),
                              IconButton(
                                icon: const Icon(Icons.forward_10),
                                onPressed: () => c.seekTo(
                                  v.position + const Duration(seconds: 10),
                                ),
                              ),
                              IconButton(
                                tooltip: '下一集',
                                icon: const Icon(Icons.skip_next),
                                onPressed: hasNext ? _nextEpisode : null,
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              TextButton.icon(
                                onPressed: _showQualitySheet,
                                icon: const Icon(Icons.hd_outlined, size: 18),
                                label: Text(_qualityLabel(_quality)),
                              ),
                              TextButton.icon(
                                onPressed: _showSpeedSheet,
                                icon: const Icon(Icons.speed, size: 18),
                                label: Text(_formatSpeed(_speed)),
                              ),
                              TextButton.icon(
                                onPressed: _enterFullscreen,
                                icon: const Icon(Icons.fullscreen, size: 18),
                                label: const Text('全屏'),
                              ),
                            ],
                          ),
                        ),
                        if (hasNext)
                          TextButton.icon(
                            onPressed: _nextEpisode,
                            icon: const Icon(Icons.skip_next),
                            label: Text(
                              '下一集：第${_episodes[_index + 1]}集',
                            ),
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
        final msg = '${data['msg'] ?? ''}';
        return 'OK ${bytes.length}B${msg.isEmpty || msg == 'null' ? '' : ' msg=$msg'}';
      }
      final preview = text.length > 100 ? text.substring(0, 100) : text;
      return 'FAIL 返回异常 $preview';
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
        return 'FAIL 原始 ${raw.length}B 文件头 ${hexHead(raw)} 解密/识别失败';
      }
      final isPlain = CoverCodec.looksLikeImage(raw);
      return 'OK 原始 ${raw.length}B 文件头 ${hexHead(raw)} → ${isPlain ? '明文图片' : 'AES 解密成功'} ${plain.length}B 文件头 ${hexHead(plain)}';
    } catch (e) {
      return 'ERR $e';
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _probe(String name, Future<String> Function() fn) async {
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
    await CoverConfig.ensureLoaded();
    if (mounted) {
      setState(() {
        _items.add(
          _DiagItem(
            '当前封面配置',
            'hosts=${CoverConfig.hosts.join(',')} | webpBase=${CoverConfig.webpBase} | key=${CoverConfig.decryptKey}',
            state: 1,
          ),
        );
      });
    }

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
      '热榜接口 /api/ranks/hot',
      () => _probeJson('https://ctb09.ir95e08v.cc/api/ranks/hot'),
    );
    await _probe(
      '潜力榜接口 /api/ranks/potential',
      () => _probeJson('https://ctb09.ir95e08v.cc/api/ranks/potential'),
    );
    await _probe(
      '推荐榜接口 /api/ranks/recommend',
      () => _probeJson('https://ctb09.ir95e08v.cc/api/ranks/recommend'),
    );

    final raw = widget.coverUrl.trim().isNotEmpty
        ? widget.coverUrl.trim()
        : 'https://${CoverConfig.hosts.first}$kSampleCoverPath';
    final uri = Uri.tryParse(raw);
    final path =
        (uri != null && uri.path.isNotEmpty) ? uri.path : kSampleCoverPath;
    final rawHost = uri?.host.toLowerCase() ?? '';

    await _probe(
      '封面原地址（含签名参数）',
      () => _probeImage(raw),
    );
    var mirrors = 0;
    for (final h in CoverConfig.hosts) {
      if (h == rawHost) continue;
      await _probe(
        '封面镜像 https://$h（去签名）',
        () => _probeImage('https://$h$path'),
      );
      mirrors++;
      if (mirrors >= 3) break;
    }
    await _probe(
      '封面 WebP 通道',
      () => _probeImage(
        '${CoverConfig.webpBase.replaceAll(RegExp(r'/+$'), '')}$path.webp',
      ),
    );
    await _probe(
      '封面纯 HTTP 镜像',
      () => _probeImage('http://${CoverConfig.hosts.first}$path'),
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
