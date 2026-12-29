import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'core.dart';

/// 屏蔽设置页里提供的常用标签（可自行添加其它标签）。
const List<String> kCuratedTags = <String>[
  '男同',
  '耽美',
  '男男',
  '双男',
  '乱伦',
  '母子',
  '父女',
  '兄妹',
  '姐弟',
  '绿帽',
  'ntr',
  'sm',
  '群交',
  '3P',
  '换妻',
  '公媳',
  '后宫',
  '人妻',
  '性转',
  '虐恋',
];

/// 默认屏蔽「男同」标签，可在屏蔽设置中随时修改。
const List<String> kDefaultBlockedTags = <String>['男同'];

class BlockRules {
  BlockRules(this.tags, this.keywords);

  final Set<String> tags;
  final List<String> keywords;

  bool blocks(Map<String, dynamic> drama) {
    final title = '${drama['title'] ?? ''}'.toLowerCase();
    for (final k in keywords) {
      final kw = k.trim().toLowerCase();
      if (kw.isNotEmpty && title.contains(kw)) return true;
    }
    final rawTags = drama['tags'];
    if (rawTags is List) {
      for (final t in rawTags) {
        final name = (t is Map
                ? '${t['name'] ?? t['title'] ?? ''}'
                : '$t')
            .trim()
            .toLowerCase();
        if (name.isEmpty) continue;
        for (final b in tags) {
          final bl = b.trim().toLowerCase();
          if (bl.isNotEmpty && name == bl) return true;
        }
      }
    }
    return false;
  }
}

class BlockStore {
  BlockStore._();

  static const String _tagsKey = 'blocked_tags_v1';
  static const String _kwKey = 'blocked_keywords_v1';

  static Future<Set<String>> loadTags() async {
    final prefs = await SharedPreferences.getInstance();
    if (!prefs.containsKey(_tagsKey)) {
      return kDefaultBlockedTags.toSet();
    }
    return (prefs.getStringList(_tagsKey) ?? const <String>[]).toSet();
  }

  static Future<List<String>> loadKeywords() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_kwKey) ?? const <String>[];
  }

  static Future<BlockRules> loadRules() async {
    return BlockRules(await loadTags(), await loadKeywords());
  }

  static Future<void> saveTags(Set<String> tags) async {
    final prefs = await SharedPreferences.getInstance();
    final list = tags.map((e) => e.trim()).where((e) => e.isNotEmpty).toList()
      ..sort();
    await prefs.setStringList(_tagsKey, list);
  }

  static Future<void> saveKeywords(List<String> keywords) async {
    final prefs = await SharedPreferences.getInstance();
    final list = keywords
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    await prefs.setStringList(_kwKey, list);
  }

  static Future<void> resetDefault() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tagsKey);
    await prefs.remove(_kwKey);
  }
}

class FollowedDrama {
  FollowedDrama({
    required this.id,
    required this.title,
    required this.cover,
    required this.knownEpisodes,
    required this.latestEpisodes,
    required this.isFinished,
    required this.hasUpdate,
  });

  final int id;
  String title;
  String cover;
  int knownEpisodes;
  int latestEpisodes;
  bool isFinished;
  bool hasUpdate;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'cover': cover,
        'knownEpisodes': knownEpisodes,
        'latestEpisodes': latestEpisodes,
        'isFinished': isFinished,
        'hasUpdate': hasUpdate,
      };

  factory FollowedDrama.fromJson(Map<String, dynamic> m) => FollowedDrama(
        id: toInt(m['id']),
        title: '${m['title'] ?? ''}',
        cover: '${m['cover'] ?? ''}',
        knownEpisodes: toInt(m['knownEpisodes']),
        latestEpisodes: toInt(m['latestEpisodes']),
        isFinished: isTrue(m['isFinished']),
        hasUpdate: isTrue(m['hasUpdate']),
      );
}

/// 本地追剧列表 + 更新检查。
class FollowStore {
  FollowStore._();

  static const String _key = 'followed_dramas_v1';

  static Future<List<FollowedDrama>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return <FollowedDrama>[];
    try {
      final data = json.decode(raw);
      if (data is List) {
        return data
            .whereType<Map>()
            .map((e) => FollowedDrama.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {}
    return <FollowedDrama>[];
  }

  static Future<void> _save(List<FollowedDrama> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      json.encode(list.map((e) => e.toJson()).toList()),
    );
  }

  static Future<bool> isFollowed(int id) async {
    return (await load()).any((e) => e.id == id);
  }

  static Future<void> follow({
    required int id,
    required String title,
    required String cover,
    required int episodes,
    required bool isFinished,
  }) async {
    final list = await load();
    final existing = list.where((e) => e.id == id).toList();
    if (existing.isNotEmpty) {
      final d = existing.first;
      if (title.isNotEmpty) d.title = title;
      if (cover.isNotEmpty) d.cover = cover;
      d.knownEpisodes = episodes;
      d.latestEpisodes = episodes;
      d.isFinished = isFinished;
      d.hasUpdate = false;
    } else {
      list.insert(
        0,
        FollowedDrama(
          id: id,
          title: title,
          cover: cover,
          knownEpisodes: episodes,
          latestEpisodes: episodes,
          isFinished: isFinished,
          hasUpdate: false,
        ),
      );
    }
    await _save(list);
  }

  static Future<void> unfollow(int id) async {
    final list = await load();
    list.removeWhere((e) => e.id == id);
    await _save(list);
  }

  /// 打开详情页后把该剧标记为已看，清除更新红点。
  static Future<void> markSeen({
    required int id,
    required String title,
    required String cover,
    required int episodes,
    required bool isFinished,
  }) async {
    final list = await load();
    var changed = false;
    for (final d in list) {
      if (d.id == id) {
        final target = episodes > d.knownEpisodes ? episodes : d.knownEpisodes;
        if (title.isNotEmpty) d.title = title;
        if (cover.isNotEmpty) d.cover = cover;
        d.knownEpisodes = target;
        d.latestEpisodes = target;
        d.isFinished = isFinished;
        d.hasUpdate = false;
        changed = true;
        break;
      }
    }
    if (changed) await _save(list);
  }

  /// 联网检查所有追剧是否有新剧集，返回有更新的部数。
  static Future<int> checkUpdates() async {
    final list = await load();
    if (list.isEmpty) return 0;
    final results = await Future.wait(list.map((d) async {
      try {
        final resp = await ApiClient.instance.getJson('/api/videos/${d.id}');
        final data = resp['data'];
        if (data is Map<String, dynamic>) {
          final eps = (data['episodes'] as List<dynamic>?)?.length ?? 0;
          var latest = toInt(data['episode_count'] ?? data['total_episodes']);
          final total = toInt(data['total_episodes']);
          if (total > latest) latest = total;
          if (eps > latest) latest = eps;
          return <String, dynamic>{
            'id': d.id,
            'latest': latest,
            'isFinished': isTrue(data['is_finished']),
            'title': '${data['title'] ?? ''}',
            'cover': '${data['cover'] ?? ''}',
          };
        }
      } catch (_) {}
      return null;
    }));

    var updates = 0;
    for (final r in results) {
      if (r == null) continue;
      final id = toInt(r['id']);
      final latest = toInt(r['latest']);
      final finished = isTrue(r['isFinished']);
      for (final d in list) {
        if (d.id != id) continue;
        if (latest > d.knownEpisodes) {
          d.latestEpisodes = latest;
          d.hasUpdate = true;
        } else if (latest > 0) {
          d.latestEpisodes = latest;
        }
        d.isFinished = finished;
        final t = '${r['title'] ?? ''}';
        if (t.isNotEmpty) d.title = t;
        final c = '${r['cover'] ?? ''}';
        if (c.isNotEmpty) d.cover = c;
        if (d.hasUpdate) updates++;
        break;
      }
    }
    await _save(list);
    return updates;
  }
}
