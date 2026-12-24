import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../domain/models/notion_models.dart';
import 'notion_api.dart';

/// 투두와 노션 페이지의 짝 한 줄. [pageId]가 null이면 어떤 기기가 페이지를 만드는 중이다.
class NotionLinkRow {
  const NotionLinkRow({
    required this.todoId,
    required this.pageId,
    required this.status,
    required this.base,
    required this.claimedAt,
    required this.updatedAt,
  });
  final String todoId;
  final String? pageId;
  final String status; // linked | kept | trashed
  final NotionValues? base;
  final DateTime claimedAt;
  final String updatedAt;
}

/// 노션 로그인과, 같은 계정의 기기가 함께 쓰는 연결 정보를 맡는 서버. 테스트에서는 가짜로 바꿔 끼운다.
abstract interface class NotionServer {
  /// 루티닝 계정. 로그인하지 않았으면 null.
  String? get userId;

  /// 노션 로그인이 끝날 때마다 알린다. 성공하면 null, 실패하면 이유.
  Stream<String?> get logins;

  /// 노션 로그인 화면을 브라우저로 연다. 결과는 [logins]로 온다.
  Future<void> login();
  Future<void> logout();

  /// 연결한 워크스페이스 이름. 연결되지 않았으면 [NotionDisconnected]를 던진다.
  Future<String> workspace();
  Future<String> token({String? stale});

  Future<NotionConfig?> loadConfig();
  Future<void> saveConfig(NotionConfig? c);

  Future<List<NotionLinkRow>> links(String connectionId, {String? since});

  /// 투두를 이 기기가 맡는다. 다른 기기가 먼저 맡았거나 페이지가 이미 짝이 있으면 false.
  Future<bool> claim(String connectionId, String todoId, {String? pageId});

  /// 페이지를 만들다 멈춘 투두를 넘겨받는다.
  Future<bool> reclaim(String connectionId, String todoId, DateTime claimedAt);
  Future<void> saveLink(String connectionId, String todoId, {String? pageId, String? status, NotionValues? base});

  /// 페이지와의 짝을 풀고, 투두를 새 페이지로 다시 만들 수 있게 한다.
  Future<void> releasePage(String connectionId, String todoId);
  Future<void> clearBases(String connectionId);
  Future<void> dropLinks(String connectionId);
}

class SupabaseNotionServer implements NotionServer {
  SupabaseNotionServer(this._client);

  final SupabaseClient _client;
  final _logins = StreamController<String?>.broadcast();
  StreamSubscription<Uri>? _links;
  HttpServer? _loopback;
  String? _token;
  String? _tokenUser;
  String _workspace = '';

  @override
  String? get userId => _client.auth.currentUser?.id;

  @override
  Stream<String?> get logins {
    // 폰과 맥은 앱 링크로 돌아온다. 로그인하는 동안 앱이 꺼졌다 켜져도 첫 링크로 마저 끝낸다.
    if (!Platform.isWindows) _links ??= AppLinks().uriLinkStream.listen(_finish);
    return _logins.stream;
  }

  Future<Map<String, dynamic>> _call(String action, [Map<String, dynamic> body = const {}]) async {
    try {
      final r = await _client.functions.invoke('notion/$action', body: body);
      return (r.data as Map).cast<String, dynamic>();
    } on FunctionException catch (e) {
      final code = e.details is Map ? e.details['error'] : null;
      switch (code) {
        case 'not_connected':
          throw const NotionDisconnected();
        case 'not_configured':
          throw const NotionException('노션 연동을 아직 준비하고 있어요', status: 503);
        case 'expired':
          throw const NotionException('연결 시간이 지났어요. 다시 시도해 주세요', status: 400);
      }
      debugPrint('노션 서버 함수 실패: $action ${e.status} $code');
      throw NotionException(e.status == 0 ? '인터넷 연결을 확인해 주세요' : '노션 연결 서버에 문제가 있어요. 잠시 뒤에 다시 시도해 주세요');
    }
  }

  @override
  Future<void> login() async {
    int? port;
    if (Platform.isWindows) {
      await _loopback?.close(force: true);
      final server = _loopback = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;
      unawaited(_waitOnLoopback(server));
      Timer(const Duration(minutes: 10), () => server.close(force: true));
    }
    final url = '${(await _call('start', {'port': ?port}))['url']}';
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
      throw const NotionException('브라우저를 열지 못했어요');
    }
  }

  Future<void> _waitOnLoopback(HttpServer server) async {
    await for (final req in server) {
      final ours = req.uri.queryParameters.containsKey('notion_state');
      req.response
        ..statusCode = ours ? 200 : 404
        ..headers.contentType = ContentType.html
        ..write(ours ? '<meta charset="utf-8"><title>루티닝</title><p>루티닝으로 돌아가 주세요. 이 창은 닫아도 돼요.</p>' : '');
      await req.response.close();
      if (!ours) continue;
      await server.close();
      await _finish(req.uri);
    }
  }

  Future<void> _finish(Uri uri) async {
    final q = uri.queryParameters;
    if (!q.containsKey('notion_state')) return;
    if (!q.containsKey('notion_code')) return _logins.add('노션 연결을 취소했어요');
    try {
      await _call('finish', {'state': q['notion_state'], 'code': q['notion_code']});
      _token = null;
      _logins.add(null);
    } on NotionException catch (e) {
      _logins.add(e.message);
    }
  }

  @override
  Future<void> logout() async {
    _token = null;
    await _call('disconnect');
  }

  @override
  Future<String> workspace() async {
    _token = null;
    await token();
    return _workspace;
  }

  @override
  Future<String> token({String? stale}) async {
    final cached = _token;
    if (cached != null && cached != stale && _tokenUser == userId) return cached;
    final r = await _call('token', {'stale': ?stale});
    _tokenUser = userId;
    _workspace = '${r['workspace'] ?? ''}';
    return _token = '${r['token']}';
  }

  @override
  Future<NotionConfig?> loadConfig() async =>
      NotionConfig.fromJson((await _client.from('notion_config').select('config').maybeSingle())?['config']);

  @override
  Future<void> saveConfig(NotionConfig? c) => c == null
      ? _client.from('notion_config').delete().eq('user_id', userId!)
      : _client.from('notion_config').upsert({'user_id': userId!, 'config': c.toJson()});

  @override
  Future<List<NotionLinkRow>> links(String connectionId, {String? since}) async {
    const size = 1000; // 서버가 한 번에 주는 최대 줄 수
    final out = <NotionLinkRow>[];
    for (var from = 0; ; from += size) {
      var q = _client.from('notion_links').select().eq('connection_id', connectionId);
      if (since != null) q = q.gte('updated_at', since);
      final rows = await q.order('updated_at').order('todo_id').range(from, from + size - 1);
      for (final r in rows) {
        out.add(
          NotionLinkRow(
            todoId: '${r['todo_id']}',
            pageId: r['page_id'] as String?,
            status: '${r['status']}',
            base: NotionValues.fromJson(r['base']),
            claimedAt: DateTime.parse('${r['claimed_at']}'),
            updatedAt: '${r['updated_at']}',
          ),
        );
      }
      if (rows.length < size) return out;
    }
  }

  @override
  Future<bool> claim(String connectionId, String todoId, {String? pageId}) async {
    try {
      await _client.from('notion_links').insert({
        'connection_id': connectionId,
        'todo_id': todoId,
        'page_id': pageId,
      });
      return true;
    } on PostgrestException catch (e) {
      if (e.code == '23505') return false; // 이미 있는 짝
      rethrow;
    }
  }

  @override
  Future<bool> reclaim(String connectionId, String todoId, DateTime claimedAt) async {
    final rows = await _client
        .from('notion_links')
        .update({'claimed_at': DateTime.now().toUtc().toIso8601String()})
        .eq('connection_id', connectionId)
        .eq('todo_id', todoId)
        .eq('claimed_at', claimedAt.toUtc().toIso8601String())
        .isFilter('page_id', null)
        .select('todo_id');
    return rows.isNotEmpty;
  }

  @override
  Future<void> saveLink(String connectionId, String todoId, {String? pageId, String? status, NotionValues? base}) =>
      _client
          .from('notion_links')
          .update({'page_id': ?pageId, 'status': ?status, 'base': ?base?.toJson()})
          .eq('connection_id', connectionId)
          .eq('todo_id', todoId);

  @override
  Future<void> releasePage(String connectionId, String todoId) => _client
      .from('notion_links')
      .update({'page_id': null, 'base': null, 'claimed_at': DateTime.utc(2000).toIso8601String()})
      .eq('connection_id', connectionId)
      .eq('todo_id', todoId);

  @override
  Future<void> clearBases(String connectionId) =>
      _client.from('notion_links').update({'base': null}).eq('connection_id', connectionId);

  @override
  Future<void> dropLinks(String connectionId) =>
      _client.from('notion_links').delete().eq('connection_id', connectionId);
}
