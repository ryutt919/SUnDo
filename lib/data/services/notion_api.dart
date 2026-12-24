import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../domain/models/notion_models.dart';

/// 노션이 요청을 거절했거나 연결하지 못했을 때 던진다.
class NotionException implements Exception {
  const NotionException(this.message, {this.status = 0});
  final String message;
  final int status;

  @override
  String toString() => message;
}

/// 노션 연결이 끊겨 다시 로그인해야 할 때 던진다.
class NotionDisconnected extends NotionException {
  const NotionDisconnected() : super('노션 연결이 끊겼어요. 다시 연결해 주세요', status: 401);
}

/// 노션 할 일 표를 읽고 쓴다. 테스트에서는 가짜로 바꿔 끼운다.
abstract interface class NotionApi {
  /// 링크가 가리키는 표들. 한 데이터베이스에 표가 여러 개일 수 있다.
  Future<List<({String id, String title})>> tablesOf(String link);
  Future<NotionTable> table(String tableId);
  /// 사용자가 루티닝에 허용한 표들. 최근에 고친 표가 먼저 온다.
  Future<List<NotionTable>> tables();

  /// 사용자의 노션 개인 페이지에 새 할 일 표를 만든다.
  Future<String> createTable();
  Future<void> addProperty(String tableId, String name, String type);

  /// 날짜가 [from] 이후인 페이지와, [editedSince] 이후에 고친 페이지.
  Future<List<NotionPage>> pagesFrom(NotionConfig c, String from);
  Future<List<NotionPage>> pagesEdited(NotionConfig c, DateTime editedSince);

  /// 없거나 볼 수 없는 페이지면 null.
  Future<NotionPage?> page(NotionConfig c, String pageId);
  Future<String> create(NotionConfig c, NotionValues v);

  /// null이 아닌 값만 고친다. [schedule]은 [old]의 기간 길이를 유지한다.
  Future<void> update(NotionConfig c, NotionPage old, {String? text, bool? done, NotionValues? schedule});
  Future<void> trash(String pageId);
}

class NotionHttpApi implements NotionApi {
  NotionHttpApi(this._token, {http.Client? client, this.gap = const Duration(milliseconds: 350)})
    : _client = client ?? http.Client();

  /// 접근 토큰을 준다. [stale]을 넘기면 그 토큰이 거절됐다는 뜻이라 새 토큰을 준다.
  final Future<String> Function({String? stale}) _token;
  final http.Client _client;

  /// 요청 사이 간격. 노션은 초당 3회 정도만 받는다.
  final Duration gap;

  static const _version = '2026-03-11';
  Future<void> _queue = Future.value();

  Future<Map<String, dynamic>> _send(String method, String path, [Object? body]) {
    final result = _queue.then((_) => _request(method, path, body));
    _queue = result.then<void>((_) {}, onError: (_) {}).then((_) => Future<void>.delayed(gap));
    return result;
  }

  Future<Map<String, dynamic>> _request(String method, String path, Object? body) async {
    String? stale;
    for (var attempt = 0; ; attempt++) {
      final token = await _token(stale: stale);
      final http.Response res;
      try {
        final req = http.Request(method, Uri.parse('https://api.notion.com/v1/$path'))
          ..headers.addAll({
            'Authorization': 'Bearer $token',
            'Notion-Version': _version,
            'Content-Type': 'application/json',
          });
        if (body != null) req.body = jsonEncode(body);
        res = await http.Response.fromStream(await _client.send(req)).timeout(const Duration(seconds: 30));
      } on http.ClientException {
        throw const NotionException('인터넷 연결을 확인해 주세요');
      } on TimeoutException {
        throw const NotionException('노션이 응답하지 않아요. 잠시 뒤에 다시 시도해 주세요');
      }
      if (res.statusCode == 401) {
        if (stale != null) throw const NotionDisconnected();
        stale = token;
        continue;
      }
      if (res.statusCode == 429 && attempt < 3) {
        final wait = int.tryParse(res.headers['retry-after'] ?? '') ?? 5;
        if (wait <= 60) {
          await Future<void>.delayed(Duration(seconds: wait));
          continue;
        }
      }
      Object? json;
      try {
        json = jsonDecode(utf8.decode(res.bodyBytes));
      } on FormatException {
        json = null;
      }
      if (res.statusCode >= 200 && res.statusCode < 300 && json is Map<String, dynamic>) return json;
      throw NotionException(_message(res.statusCode, json), status: res.statusCode);
    }
  }

  static String _message(int status, Object? json) => switch (status) {
    403 => '루티닝에 이 작업을 할 권한이 없어요. 노션 연결 권한을 확인해 주세요',
    404 => '노션에서 찾지 못했어요. 링크와 연결 권한을 확인해 주세요',
    429 => '노션 요청이 많아 잠시 쉬고 있어요',
    >= 500 => '노션 서버에 문제가 있어요. 잠시 뒤에 다시 시도해 주세요',
    _ => '노션이 요청을 거절했어요 (${json is Map ? json['message'] : status})',
  };

  static String _plain(Object? rich) => rich is List ? [for (final t in rich) '${t['plain_text'] ?? ''}'].join() : '';
  static String _named(String s) => s.trim().isEmpty ? '제목 없음' : s.trim();

  Future<List<Map<String, dynamic>>> _all(String path, Map<String, dynamic> body) async {
    final out = <Map<String, dynamic>>[];
    String? cursor;
    do {
      final r = await _send('POST', path, {...body, 'page_size': 100, 'start_cursor': ?cursor});
      out.addAll((r['results'] as List).cast<Map<String, dynamic>>());
      cursor = r['has_more'] == true ? r['next_cursor'] as String? : null;
    } while (cursor != null);
    return out;
  }

  @override
  Future<List<({String id, String title})>> tablesOf(String link) async {
    final id = notionIdFromLink(link);
    if (id == null) throw const NotionException('노션 표 링크를 붙여 넣어 주세요');
    try {
      final db = await _send('GET', 'databases/$id');
      final title = _named(_plain(db['title']));
      return [
        for (final s in db['data_sources'] as List)
          (id: '${s['id']}', title: '${s['name'] ?? ''}'.trim().isEmpty ? title : '${s['name']}'),
      ];
    } on NotionException catch (e) {
      if (e.status != 404 && e.status != 400) rethrow;
      throw const NotionException(
        '이 링크의 표를 열지 못했어요. 표를 전체 페이지로 연 링크인지, 노션에서 루티닝에 이 표를 허용했는지 확인해 주세요',
        status: 404,
      );
    }
  }

  @override
  Future<NotionTable> table(String tableId) async => _table(await _send('GET', 'data_sources/$tableId'));

  static NotionTable _table(Map<String, dynamic> j) {
    final parent = j['parent'];
    final db = parent is Map ? '${parent['database_id'] ?? j['id']}' : '${j['id']}';
    return NotionTable(
      id: '${j['id']}',
      title: _named(_plain(j['title'])),
      url: 'https://www.notion.so/${db.replaceAll('-', '')}',
      props: [
        for (final e in (j['properties'] as Map).entries)
          NotionProp.fromJson('${e.key}', (e.value as Map).cast<String, dynamic>()),
      ],
    );
  }

  @override
  Future<List<NotionTable>> tables() async {
    final r = await _send('POST', 'search', {
      'filter': {'property': 'object', 'value': 'data_source'},
      'sort': {'direction': 'descending', 'timestamp': 'last_edited_time'},
      'page_size': 100,
    });
    return [
      for (final j in (r['results'] as List).cast<Map<String, dynamic>>())
        if (j['in_trash'] != true) _table(j),
    ];
  }

  @override
  Future<String> createTable() async {
    final db = await _send('POST', 'databases', {
      'parent': {'type': 'workspace', 'workspace': true},
      'title': _rich('루티닝 할 일'),
      'initial_data_source': {
        'properties': {
          '할 일': {'title': <String, dynamic>{}},
          '완료': {'checkbox': <String, dynamic>{}},
          '날짜': {'date': <String, dynamic>{}},
        },
      },
    });
    return '${(db['data_sources'] as List).first['id']}';
  }

  @override
  Future<void> addProperty(String tableId, String name, String type) => _send('PATCH', 'data_sources/$tableId', {
    'properties': {
      name: {type: <String, dynamic>{}},
    },
  });

  Future<List<NotionPage>> _query(NotionConfig c, Map<String, dynamic> filter) async => [
    for (final p in await _all('data_sources/${c.tableId}/query', {'filter': filter})) NotionPage.fromJson(p, c),
  ];

  @override
  Future<List<NotionPage>> pagesFrom(NotionConfig c, String from) => _query(c, {
    'property': c.dateId,
    'date': {'on_or_after': from},
  });

  @override
  Future<List<NotionPage>> pagesEdited(NotionConfig c, DateTime editedSince) => _query(c, {
    'timestamp': 'last_edited_time',
    'last_edited_time': {'on_or_after': editedSince.toUtc().toIso8601String()},
  });

  @override
  Future<NotionPage?> page(NotionConfig c, String pageId) async {
    try {
      return NotionPage.fromJson(await _send('GET', 'pages/$pageId'), c);
    } on NotionException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// 노션은 글 조각 하나에 2000자까지만 받는다.
  static List<Map<String, dynamic>> _rich(String s) => [
    for (var i = 0; i < s.length; i += 2000)
      {
        'text': {'content': s.substring(i, i + 2000 > s.length ? s.length : i + 2000)},
      },
  ];

  @override
  Future<String> create(NotionConfig c, NotionValues v) async {
    final r = await _send('POST', 'pages', {
      'parent': {'type': 'data_source_id', 'data_source_id': c.tableId},
      'properties': {
        if (c.filter != null) c.filter!.id: c.filter!.write(),
        'title': {'title': _rich(v.text)},
        c.dateId: {'date': notionDate(v.date, v.time)},
        c.done.id: c.done.write(v.done),
      },
    });
    return '${r['id']}';
  }

  @override
  Future<void> update(NotionConfig c, NotionPage old, {String? text, bool? done, NotionValues? schedule}) =>
      _send('PATCH', 'pages/${old.id}', {
        'properties': {
          if (text != null) 'title': {'title': _rich(text)},
          if (done != null) c.done.id: c.done.write(done),
          if (schedule != null) c.dateId: {'date': notionDate(schedule.date, schedule.time, old: old)},
        },
      });

  @override
  Future<void> trash(String pageId) async {
    try {
      await _send('PATCH', 'pages/$pageId', {'in_trash': true});
    } on NotionException catch (e) {
      if (e.status != 404) rethrow; // 이미 없으면 지운 것과 같다
    }
  }
}
