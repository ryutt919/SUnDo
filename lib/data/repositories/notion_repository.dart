import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/models/date_key.dart';
import '../../domain/models/id.dart';
import '../../domain/models/journal_models.dart';
import '../../domain/models/notion_models.dart';
import '../services/notion_api.dart';
import '../services/notion_server.dart';
import '../services/storage_service.dart';
import 'journal_repository.dart';

/// 투두와 노션 표를 양방향으로 맞춘다.
///
/// 투두마다 노션 페이지와의 짝과 마지막으로 맞춘 값(기준)을 기억해 두고 세 갈래로 비교한다.
///  - 투두만 바뀌었으면 노션을 고친다. 노션만 바뀌었으면 투두를 고친다. 둘 다 바뀌었으면 투두가 이긴다.
/// 폰과 PC가 함께 돌기 때문에 짝은 서버(notion_links)에 둔다. 같은 투두로 페이지를 두 번 만들거나
/// 같은 페이지를 두 번 가져오는 일은 서버의 유일 제약이 막는다.
///
/// 짝이 있는데 투두가 이 기기에 없다고 해서 지운 것으로 보지 않는다. 다른 기기의 투두가 아직 안 왔거나
/// 백업을 불러왔을 수 있다. 노션 페이지는 사용자가 "노션에서도 지우기"를 고른 경우에만 지운다.
class NotionRepository extends ChangeNotifier {
  NotionRepository(this._store, this._server, this._api, this._journal);

  static const _key = 'notion';
  static const _windowDays = 7;
  static const _firstWindowDays = 90;
  static const _maxLookups = 30; // 한 번 맞출 때 페이지를 하나씩 확인하는 최대 개수
  static const _claimTimeout = Duration(minutes: 2);

  final StorageService _store;
  final NotionServer _server;
  final NotionApi _api;
  final JournalRepository _journal;

  String? _user;
  NotionConfig? _config;
  Map<String, _Link> _links = {};
  String? _cursor; // 서버에서 받은 짝의 마지막 수정 시각
  DateTime? _editedSince; // 이 시각 이후에 고친 페이지를 다음에 받는다. null이면 처음 맞추는 것이다
  Map<String, bool> _pending = {}; // 지운 투두 → 노션에서도 지울지
  Map<String, String> _asks = {}; // 캘린더에서 지워져 노션도 지울지 물어볼 투두 → 제목
  Set<String> _importing = {}; // 짝은 만들었지만 아직 투두로 저장하지 못한 것

  bool _tableChecked = false;
  final _unseen = <String>{}; // 볼 수 없는 페이지. 앱을 다시 켤 때까지 다시 묻지 않는다
  final _noDate = <String>{}; // 노션에서 날짜를 지운 투두
  StreamSubscription<String?>? _loginSub;
  Future<void> _running = Future.value();
  Future<void>? _queued;

  /// 노션 로그인 상태. 아직 확인하지 못했으면 null.
  bool? connected;
  String workspace = '';
  bool waitingForLogin = false;

  /// 방금 로그인했고 아직 표를 고르지 않았다. 설정 화면이 바로 표를 고르게 한다.
  bool needsTable = false;
  bool busy = false;
  DateTime? lastSyncedAt;
  String? lastError;

  bool get signedIn => _server.userId != null;
  NotionConfig? get config => signedIn && _user == _server.userId ? _config : null;
  Map<String, String> get asks => config == null ? const {} : Map.unmodifiable(_asks);

  bool isLinked(String todoId) => pageUrl(todoId) != null;

  /// 투두와 이어진 노션 페이지 주소. 없으면 null.
  String? pageUrl(String todoId) {
    final l = config == null ? null : _links[todoId];
    if (l?.pageId == null || l!.status != 'linked') return null;
    return 'https://www.notion.so/${l.pageId!.replaceAll('-', '')}';
  }

  // ---- 저장 ----
  Future<void> load() async {
    final v = _store.readJson(_key);
    if (v is! Map) return;
    _user = v['user'] as String?;
    _config = NotionConfig.fromJson(v['config']);
    _cursor = v['cursor'] as String?;
    _editedSince = DateTime.tryParse('${v['editedSince'] ?? ''}');
    lastSyncedAt = DateTime.tryParse('${v['lastSyncedAt'] ?? ''}');
    _links = {
      for (final e in (v['links'] as Map? ?? const {}).entries) '${e.key}': _Link.fromJson(e.value as Map),
    };
    _pending = {for (final e in (v['pending'] as Map? ?? const {}).entries) '${e.key}': e.value == true};
    _asks = {for (final e in (v['asks'] as Map? ?? const {}).entries) '${e.key}': '${e.value}'};
    _importing = {for (final e in (v['importing'] as List? ?? const [])) '$e'};
    notifyListeners();
  }

  Future<void> _save() => _store.writeJson(_key, {
    'user': _user,
    'config': _config?.toJson(),
    'cursor': _cursor,
    'editedSince': _editedSince?.toIso8601String(),
    'lastSyncedAt': lastSyncedAt?.toIso8601String(),
    'links': _links.map((k, v) => MapEntry(k, v.toJson())),
    'pending': _pending,
    'asks': _asks,
    'importing': _importing.toList(),
  });

  void _forget() {
    _config = null;
    _links = {};
    _cursor = null;
    _editedSince = null;
    _pending = {};
    _asks = {};
    _importing = {};
    _tableChecked = false;
    _unseen.clear();
    _noDate.clear();
    lastSyncedAt = null;
  }

  // ---- 연결 ----
  void start() {
    _loginSub ??= _server.logins.listen((error) {
      waitingForLogin = false;
      lastError = error;
      if (error == null) {
        connected = true;
        unawaited(_afterLogin());
      }
      notifyListeners();
    });
  }

  Future<void> _afterLogin() async {
    await checkConnection();
    await sync(); // 다른 기기에서 고른 표가 있으면 여기서 받는다
    needsTable = connected == true && config == null;
    notifyListeners();
  }

  @override
  void dispose() {
    _loginSub?.cancel();
    super.dispose();
  }

  Future<void> login() async {
    await _server.login();
    waitingForLogin = true;
    lastError = null;
    notifyListeners();
  }

  /// 노션 로그인이 살아 있는지 확인한다. 인터넷이 없으면 상태를 바꾸지 않는다.
  Future<void> checkConnection() async {
    if (!signedIn) return;
    try {
      workspace = await _server.workspace();
      connected = true;
    } on NotionDisconnected {
      connected = false;
    } on Exception catch (e) {
      debugPrint('노션 연결 확인 실패: $e');
    }
    notifyListeners();
  }

  Future<List<({String id, String title})>> tablesOf(String link) => _api.tablesOf(link);
  Future<NotionTable> table(String id) => _api.table(id);
  Future<List<NotionTable>> tables() => _api.tables();
  Future<NotionTable> createTable() async => _api.table(await _api.createTable());
  Future<NotionTable> addProperty(String tableId, String name, String type) async {
    await _api.addProperty(tableId, name, type);
    return _api.table(tableId);
  }

  /// 표를 연결한다. 같은 표면 속성 설정만 바꾸고, 다른 표면 이전 연결을 끊고 처음부터 맞춘다.
  Future<void> attach(NotionTable t, {required String dateId, required NotionDone done, NotionFilter? filter}) =>
      _exclusive(() async {
        final old = _config;
        if (old != null && old.tableId == t.id) {
          if (old.dateId != dateId || old.done.id != done.id) {
            // 속성이 바뀌면 기준이 맞지 않는다. 지워 두면 다음에 투두 값이 새 속성으로 올라간다.
            await _server.clearBases(old.id);
            for (final l in _links.values) {
              l.base = l.shared = null;
            }
          }
          final next = old.withProps(dateId: dateId, done: done, filter: filter);
          await _server.saveConfig(next);
          _config = next;
        } else {
          final today = todayKey();
          final next = NotionConfig(
            id: '${newId()}${newId()}',
            tableId: t.id,
            title: t.title,
            url: t.url,
            dateId: dateId,
            done: done,
            filter: filter,
            since: today,
            skipped: {for (final x in _journal.todos) if (x.done && x.date.compareTo(today) >= 0) x.id},
          );
          await _server.saveConfig(next);
          if (old != null) await _server.dropLinks(old.id);
          _forget();
          _user = _server.userId;
          _config = next;
        }
        _editedSince = null;
        _tableChecked = false;
        lastError = null;
        await _save();
      });

  /// 연결만 끊는다. 투두와 노션 페이지는 양쪽에 그대로 남는다.
  Future<void> detach() => _exclusive(() async {
    final old = _config;
    await _server.saveConfig(null);
    if (old != null) await _server.dropLinks(old.id);
    _forget();
    lastError = null;
    await _save();
  });

  Future<void> logout() async {
    await detach();
    await _server.logout();
    connected = false;
    workspace = '';
    notifyListeners();
  }

  // ---- 삭제 ----
  /// 지우려는 투두 중 노션과 이어진 것을 어떻게 할지 적어 둔다. 투두를 지우기 전에 부른다.
  Future<void> decideDeletion(Iterable<String> todoIds, {required bool trash}) async {
    for (final id in todoIds) {
      if (isLinked(id)) _pending[id] = trash;
      _asks.remove(id);
    }
    await _save();
    notifyListeners();
  }

  /// 캘린더에서 일정을 지워 투두가 사라졌다. 노션 페이지는 물어보기 전까지 그대로 둔다.
  Future<void> askAboutDeleted(Todo t) async {
    if (!isLinked(t.id) || _pending.containsKey(t.id)) return;
    _asks[t.id] = t.text;
    await _save();
    notifyListeners();
  }

  Future<void> answerAsks({required bool trash}) async {
    await decideDeletion(_asks.keys.toList(), trash: trash);
    await sync();
  }

  // ---- 동기화 ----
  /// 한 번에 하나씩만 맞춘다. 기다리는 요청이 이미 있으면 그 요청에 합친다.
  Future<void> sync() => _queued ??= _exclusive(() {
    _queued = null;
    return _run();
  });

  Future<void> _exclusive(Future<void> Function() work) {
    final next = _running.then((_) async {
      busy = true;
      notifyListeners();
      try {
        await work();
      } finally {
        busy = false;
        notifyListeners();
      }
    });
    _running = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _run() async {
    if (!signedIn) return;
    try {
      if (_user != _server.userId) {
        _forget();
        _user = _server.userId;
      }
      final remote = await _server.loadConfig();
      if (remote?.id != _config?.id) {
        _forget();
      } else if (remote != null &&
          (remote.dateId != _config!.dateId || remote.done.id != _config!.done.id || remote.filter?.optionId != _config!.filter?.optionId)) {
        // 다른 기기에서 속성을 바꿨다.
        for (final l in _links.values) {
          l.base = l.shared = null;
        }
        _cursor = _editedSince = null;
        _tableChecked = false;
      }
      _config = remote;
      if (remote != null) {
        final failed = await _syncTable(remote);
        lastSyncedAt = DateTime.now();
        lastError = failed == 0 ? null : '$failed개를 맞추지 못했어요. 다음에 다시 시도해요';
      }
      if (remote != null) connected = true;
    } on NotionDisconnected catch (e) {
      connected = false;
      lastError = e.message;
    } on NotionException catch (e) {
      lastError = e.message;
    } on Exception catch (e) {
      debugPrint('노션 동기화 실패: $e');
      lastError = '노션과 맞추지 못했어요. 인터넷 연결을 확인해 주세요';
    }
    await _save();
  }

  /// 표 하나를 맞추고 실패한 항목 수를 돌려준다.
  Future<int> _syncTable(NotionConfig saved) async {
    final c = _config = await _checkTable(saved);
    await _pullLinks(c);
    var failed = 0;

    /// 항목 하나가 거절돼도 나머지는 계속한다. 연결이 끊겼거나 노션이 쉬라고 하면 전체를 멈춘다.
    Future<void> each(Future<void> Function() work) async {
      try {
        await work();
      } on NotionException catch (e) {
        if (e is NotionDisconnected || e.status == 0 || e.status == 429 || e.status >= 500) rethrow;
        failed++;
        debugPrint('노션 항목 실패: ${e.status}');
      }
    }

    for (final id in _pending.keys.toList()) {
      await each(() => _finishDeletion(c, id));
    }

    final started = DateTime.now();
    final first = _editedSince == null;
    final from = addDaysKey(todayKey(), -(_tableJustChecked || first ? _firstWindowDays : _windowDays));
    _tableJustChecked = false;
    final pages = {
      for (final p in await _api.pagesFrom(c, from)) p.id: p,
      if (!first)
        for (final p in await _api.pagesEdited(c, _editedSince!.subtract(const Duration(minutes: 3)))) p.id: p,
    };

    await _recoverImports(c, pages);
    await _lookUpMissing(c, pages, from, each);
    for (final t in _journal.todos) {
      await each(() => _push(c, t, pages, first));
    }
    for (final p in pages.values.toList()) {
      await each(() => _import(c, p));
    }
    for (final id in _links.keys.toList()) {
      final page = pages[_links[id]!.pageId];
      if (page != null) await each(() => _merge(c, id, page));
    }
    if (failed == 0) _editedSince = started;
    return failed;
  }

  bool _tableJustChecked = false;

  /// 앱을 켠 뒤 처음 한 번, 고른 속성이 표에 아직 있는지 확인하고 완료로 치는 상태 목록을 새로 읽는다.
  Future<NotionConfig> _checkTable(NotionConfig c) async {
    if (_tableChecked) return c.withProps(dateId: c.dateId, done: _done ?? c.done, filter: c.filter);
    final t = await _api.table(c.tableId);
    final done = t.prop(c.done.id);
    if (t.prop(c.dateId)?.type != 'date' || done?.type != c.done.type) {
      throw const NotionException('연결한 날짜나 완료 속성이 노션 표에 없어요. 속성을 다시 골라 주세요', status: 400);
    }
    _done = NotionDone.of(done!);
    _tableChecked = _tableJustChecked = true;
    return c.withProps(dateId: c.dateId, done: _done!, filter: c.filter);
  }

  NotionDone? _done;

  Future<void> _pullLinks(NotionConfig c) async {
    // 시각이 같은 줄을 놓치지 않게 마지막 줄부터 다시 받는다.
    for (final r in await _server.links(c.id, since: _cursor)) {
      final l = _links[r.todoId];
      _links[r.todoId] = _Link(
        pageId: r.pageId,
        status: r.status,
        claimedAt: r.claimedAt,
        base: l != null && l.pageId == r.pageId ? l.base : null,
        shared: r.base,
      );
      _cursor = r.updatedAt;
    }
  }

  Todo? _todo(String id) => _journal.todos.where((t) => t.id == id).firstOrNull;

  static NotionValues _valuesOf(Todo t) =>
      NotionValues(text: t.text.trim(), date: t.date, time: t.time, done: t.done);

  Future<void> _finishDeletion(NotionConfig c, String id) async {
    final l = _links[id];
    // 투두를 지우지 못했거나 이미 다른 기기가 처리했으면 할 일이 없다.
    if (_todo(id) == null && l != null && l.pageId != null && l.status == 'linked') {
      final trash = _pending[id]!;
      if (trash) await _api.trash(l.pageId!);
      await _setStatus(c, id, trash ? 'trashed' : 'kept');
    }
    _pending.remove(id);
  }

  Future<void> _setStatus(NotionConfig c, String id, String status) async {
    await _server.saveLink(c.id, id, status: status);
    _links[id]!.status = status;
  }

  /// 가져오다가 앱이 꺼진 페이지를 마저 투두로 만든다.
  Future<void> _recoverImports(NotionConfig c, Map<String, NotionPage> pages) async {
    for (final id in _importing.toList()) {
      final pageId = _links[id]?.pageId;
      if (pageId != null && _todo(id) == null) {
        final v = (pages[pageId] ?? await _api.page(c, pageId))?.values;
        if (v != null) await _journal.addTodo(v.text, v.date, done: v.done, time: v.time, id: id);
      }
      _importing.remove(id);
    }
  }

  /// 목록에 없는 페이지 중 확인이 필요한 것(노션에서 지웠을 수 있거나 투두가 바뀐 것)을 하나씩 읽는다.
  Future<void> _lookUpMissing(
    NotionConfig c,
    Map<String, NotionPage> pages,
    String from,
    Future<void> Function(Future<void> Function()) each,
  ) async {
    var lookups = 0;
    for (final MapEntry(key: id, value: l) in _links.entries.toList()) {
      final pageId = l.pageId;
      if (pageId == null || l.status != 'linked' || pages.containsKey(pageId) || _unseen.contains(id)) continue;
      final t = _todo(id);
      if (t == null) continue;
      final v = _valuesOf(t);
      final base = l.base ?? l.shared;
      final changed = base == null || (v != base && v != l.shared);
      if (!changed && (base.date.compareTo(from) < 0 || _noDate.contains(id))) continue;
      if (++lookups > _maxLookups) return;
      await each(() async {
        final page = await _api.page(c, pageId);
        if (page == null || !page.readable && !page.inTrash) {
          // 권한이 없어진 것일 수 있으므로 투두는 지우지 않는다.
          _unseen.add(id);
        } else if (!page.inTrash) {
          pages[pageId] = page;
          if (page.start == null) _noDate.add(id);
        } else if (!changed && await _journal.deleteTodoIfUnchanged(id, t)) {
          await _setStatus(c, id, 'trashed');
        } else {
          // 노션에서 지웠지만 그사이 투두를 고쳤다. 투두를 지키고 새 페이지로 다시 만든다.
          await _server.releasePage(c.id, id);
          _links[id] = _Link(pageId: null, status: 'linked', claimedAt: DateTime.utc(2000));
        }
      });
    }
  }

  /// 짝이 없는 투두를 노션에 만든다. 제목과 날짜가 같은 페이지가 이미 있으면 새로 만들지 않고 묶는다.
  Future<void> _push(NotionConfig c, Todo snapshot, Map<String, NotionPage> pages, bool first) async {
    final id = snapshot.id;
    final l = _links[id];
    if (l != null && (l.pageId != null || l.status != 'linked')) return;
    if (l != null && DateTime.now().difference(l.claimedAt) < _claimTimeout) return;
    final t = _todo(id);
    if (t == null || t.text.trim().isEmpty) return;
    if (l == null) {
      final open = !t.done && t.date.compareTo(todayKey()) >= 0;
      final added = t.date.compareTo(c.since) >= 0 && !c.skipped.contains(id);
      if (t.hidden || !open && !added) return;
    }

    final v = _valuesOf(t);
    final taken = {for (final x in _links.values) x.pageId};
    final match = pages.values.where((p) {
      final pv = p.values;
      return pv != null && pv.text == v.text && pv.date == v.date && p.readable && p.matchesFilter &&
          !p.inTrash && !taken.contains(p.id) && (!p.done || first || l != null);
    }).firstOrNull;

    final mine = l == null
        ? await _server.claim(c.id, id, pageId: match?.id)
        : await _server.reclaim(c.id, id, l.claimedAt);
    if (!mine) return; // 다른 기기가 맡았다. 짝은 다음 동기화 때 받는다

    final link = _links[id] = _Link(pageId: match?.id, status: 'linked', claimedAt: DateTime.now());
    if (match != null) {
      // 기준을 비워 두면 합치는 단계에서 시간과 체크가 투두 값으로 맞춰진다.
      if (l != null) await _server.saveLink(c.id, id, pageId: match.id);
      return;
    }
    final pageId = link.pageId = await _api.create(c, v);
    link.base = link.shared = v;
    await _server.saveLink(c.id, id, pageId: pageId, base: v);
    if (_todo(id) == null) {
      // 페이지를 만드는 사이에 투두를 지웠다. 방금 만든 페이지라 물을 것 없이 치운다.
      await _api.trash(pageId);
      await _setStatus(c, id, 'trashed');
    }
  }

  /// 짝이 없는 노션 페이지를 투두로 가져온다. 오늘 이후이면서 끝나지 않은 것만 가져온다.
  Future<void> _import(NotionConfig c, NotionPage p) async {
    final v = p.values;
    if (v == null || v.done || v.text.isEmpty || !p.readable || !p.matchesFilter || p.inTrash) return;
    if (v.date.compareTo(todayKey()) < 0 || _links.values.any((l) => l.pageId == p.id)) return;
    final id = newId();
    _importing.add(id);
    await _save();
    if (await _server.claim(c.id, id, pageId: p.id)) {
      _links[id] = _Link(pageId: p.id, status: 'linked', claimedAt: DateTime.now(), base: v);
      await _journal.addTodo(v.text, v.date, time: v.time, id: id);
    }
    _importing.remove(id);
  }

  Future<void> _merge(NotionConfig c, String id, NotionPage page) async {
    final l = _links[id]!;
    final t = _todo(id);
    if (t == null || l.status != 'linked' || !page.readable || page.inTrash) return;
    final app = _valuesOf(t);
    final known = l.base ?? l.shared;
    // 노션에서 날짜를 지웠으면 투두는 마지막 날짜를 지킨다.
    final remote = page.values ??
        NotionValues(text: page.text, date: known?.date ?? app.date, time: known?.time ?? app.time, done: page.done);
    final base = known ?? remote;

    // 다른 기기가 맞춘 값이 투두로 먼저 도착한 것은 내가 바꾼 것이 아니다.
    bool changed(Object Function(NotionValues) f) =>
        f(app) != f(base) && (l.shared == null || f(app) != f(l.shared!));
    Object schedule(NotionValues v) => (v.date, v.time);

    final textDiffers = app.text != remote.text;
    final pushText = textDiffers && app.text.isNotEmpty && changed((v) => v.text);
    final pullText = textDiffers && remote.text.isNotEmpty && !changed((v) => v.text);
    final doneDiffers = app.done != remote.done;
    final pushDone = doneDiffers && changed((v) => v.done);
    final pullDone = doneDiffers && !pushDone;
    final scheduleDiffers = !app.sameSchedule(remote);
    final pushSchedule = scheduleDiffers && changed(schedule) || known == null && page.start == null;
    final pullSchedule = scheduleDiffers && !pushSchedule && page.start != null;

    if (pushText || pushDone || pushSchedule) {
      await _api.update(
        c,
        page,
        text: pushText ? app.text : null,
        done: pushDone ? app.done : null,
        schedule: pushSchedule ? app : null,
      );
    }
    Todo? patched;
    if (pullText || pullDone || pullSchedule) {
      patched = await _journal.patchTodo(
        id,
        expected: t,
        text: pullText ? remote.text : null,
        done: pullDone ? remote.done : null,
        date: pullSchedule ? remote.date : null,
        time: pullSchedule ? remote.time : null,
      );
      if (patched == null) return;
    }
    // 가져오는 사이에 투두가 또 바뀌었으면 기준을 그대로 두어 다음에 투두 쪽 변경으로 올린다.
    final now = patched == null ? null : _valuesOf(patched);
    final textOk = !textDiffers || pushText || pullText && now!.text == remote.text;
    final scheduleOk = !scheduleDiffers || pushSchedule || pullSchedule && now!.sameSchedule(remote);
    final settled = pullSchedule ? remote : app;
    final next = NotionValues(
      text: textOk ? (pullText ? remote.text : app.text) : base.text,
      date: scheduleOk ? settled.date : base.date,
      time: scheduleOk ? settled.time : base.time,
      done: pullDone ? (now!.done == remote.done ? remote.done : base.done) : app.done,
    );
    l.base = next;
    if (l.shared != next) {
      await _server.saveLink(c.id, id, base: next);
      l.shared = next;
    }
  }

  /// 홈 화면 위젯에서 체크한 투두 하나를 바로 노션에 반영한다.
  /// 위젯은 앱과 다른 isolate라서 저장소를 건드리지 않는다. 기준은 앱이 다음에 맞출 때 갱신한다.
  Future<void> pushDone(Todo t) async {
    final c = config;
    if (c == null || !isLinked(t.id)) return;
    final page = await _api.page(c, _links[t.id]!.pageId!);
    if (page == null || !page.readable || page.inTrash || page.done == t.done) return;
    await _api.update(c, page, done: t.done);
  }
}

class _Link {
  _Link({required this.pageId, required this.status, required this.claimedAt, this.base, this.shared});

  String? pageId;
  String status;
  final DateTime claimedAt;

  /// 이 기기가 마지막으로 맞춘 값.
  NotionValues? base;

  /// 어느 기기든 마지막으로 맞춘 값(서버에 있는 값).
  NotionValues? shared;

  Map<String, dynamic> toJson() => {
    'page': ?pageId,
    'status': status,
    'claimedAt': claimedAt.toUtc().toIso8601String(),
    'base': ?base?.toJson(),
    'shared': ?shared?.toJson(),
  };

  factory _Link.fromJson(Map<dynamic, dynamic> j) => _Link(
    pageId: j['page'] as String?,
    status: '${j['status']}',
    claimedAt: DateTime.tryParse('${j['claimedAt'] ?? ''}') ?? DateTime.utc(2000),
    base: NotionValues.fromJson(j['base']),
    shared: NotionValues.fromJson(j['shared']),
  );
}
