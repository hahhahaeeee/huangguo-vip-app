import 'dart:convert';

import 'package:http/http.dart' as http;

const String kUserAgent =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15';

/// 接口备用域名，按顺序尝试，成功后记住可用的那个。
const List<String> kApiBases = <String>[
  'https://ctb09.ir95e08v.cc',
  'https://huangguoai.com',
];

double toDouble(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}') ?? 0;
}

int toInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? 0;
}

bool isTrue(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';

Map<String, dynamic> mapDrama(Map<String, dynamic> item) {
  return <String, dynamic>{
    'id': toInt(item['id'] ?? item['video_id']),
    'title': '${item['title'] ?? ''}',
    'cover': '${item['cover'] ?? ''}',
    'score': toDouble(item['score']),
    'episodes': toInt(item['episode_count'] ?? item['total_episodes'] ?? 1),
    'isFinished': isTrue(item['is_finished']),
    'tags': item['tags'] ?? const <dynamic>[],
    'desc': '${item['description'] ?? ''}',
  };
}

String hexHead(List<int> bytes, {int count = 4}) {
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

  /// 抓取文本资源（站点页面 / 前端 JS），失败返回 null。
  Future<String?> fetchText(String path) async {
    for (final base in _bases) {
      try {
        final resp = await http.get(
          Uri.parse('$base$path'),
          headers: <String, String>{
            'User-Agent': kUserAgent,
            'Accept': 'text/html,application/javascript,*/*',
          },
        ).timeout(const Duration(seconds: 10));
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          _workingBase = base;
          return utf8.decode(resp.bodyBytes, allowMalformed: true);
        }
      } catch (_) {
        // 换下一个域名
      }
    }
    return null;
  }
}
