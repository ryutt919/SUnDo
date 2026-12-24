// 사용자 지정 파일 번호 규칙을 따른다.
// ignore_for_file: file_names

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_routine/data/repositories/journal_repository.dart';
import 'package:my_routine/data/repositories/notion_repository.dart';
import 'package:my_routine/data/services/notion_api.dart';
import 'package:my_routine/data/services/notion_server.dart';
import 'package:my_routine/data/services/storage_service.dart';
import 'package:my_routine/domain/models/date_key.dart';
import 'package:my_routine/domain/models/journal_models.dart';
import 'package:my_routine/domain/models/notion_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _day(int n) => addDaysKey(todayKey(), n);

class _Page {
  _Page(this.text, this.start, {this.done = false});
  String text;
  String? start;
  String? end;
  bool done;
  bool inTrash = false;
  bool matches = true;
  DateTime edited = DateTime.now();
}

/// 메모리 안의 노션 표 하나.
class _FakeNotion implements NotionApi {
  final pages = <String, _Page>{};
  final log = <String>[];
  Exception? failWith;
  Future<void> Function()? beforeCreate;
  var _next = 0;

  static const tableInfo = NotionTable(id: 'table', title: '할 일', url: '', props: [
    NotionProp(id: 'title', name: '할 일', type: 'title'),
    NotionProp(id: 'd', name: '날짜', type: 'date'),
    NotionProp(id: 'c', name: '완료', type: 'checkbox'),
  ]);

  String add(String text, String? start, {bool done = false}) {
    final id = 'p${++_next}';
    pages[id] = _Page(text, start, done: done);
    return id;
  }

  void edit(String id, void Function(_Page) f) {
    f(pages[id]!);
    pages[id]!.edited = DateTime.now();
  }

  NotionPage _read(String id) {
    final p = pages[id]!;
    return NotionPage(
      id: id, text: p.text, done: p.done, start: p.start, end: p.end, inTrash: p.inTrash, matchesFilter: p.matches,
    );
  }

  @override
  Future<NotionTable> table(String tableId) async {
    if (failWith != null) throw failWith!;
    return tableInfo;
  }

  @override
  Future<List<NotionPage>> pagesFrom(NotionConfig c, String from) async {
    if (failWith != null) throw failWith!;
    return [
      for (final e in pages.entries)
        if (!e.value.inTrash && e.value.start != null && e.value.start!.compareTo(from) >= 0) _read(e.key),
    ];
  }

  @override
  Future<List<NotionPage>> pagesEdited(NotionConfig c, DateTime since) async => [
    for (final e in pages.entries) if (!e.value.inTrash && e.value.edited.isAfter(since)) _read(e.key),
  ];

  @override
  Future<NotionPage?> page(NotionConfig c, String id) async => pages.containsKey(id) ? _read(id) : null;

  @override
  Future<String> create(NotionConfig c, NotionValues v) async {
    await beforeCreate?.call();
    log.add('create ${v.text}');
    final id = add(v.text, notionDate(v.date, v.time)['start'] as String, done: v.done);
    return id;
  }

  @override
  Future<void> update(NotionConfig c, NotionPage old, {String? text, bool? done, NotionValues? schedule}) async {
    log.add('update ${old.id}');
    edit(old.id, (p) {
      p.text = text ?? p.text;
      p.done = done ?? p.done;
      if (schedule != null) {
        final d = notionDate(schedule.date, schedule.time, old: old);
        p.start = d['start'] as String;
        p.end = d['end'] as String?;
      }
    });
  }

  @override
  Future<void> trash(String id) async {
    log.add('trash $id');
    pages[id]!.inTrash = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Row {
  _Row(this.pageId, this.claimedAt);
  String? pageId;
  String status = 'linked';
  NotionValues? base;
  DateTime claimedAt;
  late String updatedAt;
}

/// 두 기기가 함께 쓰는 서버. 실제 표의 유일 제약을 흉내 낸다.
class _FakeServer implements NotionServer {
  @override
  String? userId = 'me';
  NotionConfig? config;
  final rows = <String, _Row>{};
  var _clock = 1000;
  void touch(_Row r) => r.updatedAt = '${++_clock}';

  @override
  Stream<String?> get logins => const Stream.empty();
  @override
  Future<NotionConfig?> loadConfig() async => config;
  @override
  Future<void> saveConfig(NotionConfig? c) async => config = c;
  @override
  Future<List<NotionLinkRow>> links(String connectionId, {String? since}) async => [
    for (final e in rows.entries)
      if (since == null || e.value.updatedAt.compareTo(since) >= 0)
        NotionLinkRow(
          todoId: e.key, pageId: e.value.pageId, status: e.value.status, base: e.value.base,
          claimedAt: e.value.claimedAt, updatedAt: e.value.updatedAt,
        ),
  ]..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
  @override
  Future<bool> claim(String connectionId, String todoId, {String? pageId}) async {
    if (rows.containsKey(todoId) || pageId != null && rows.values.any((r) => r.pageId == pageId)) return false;
    touch(rows[todoId] = _Row(pageId, DateTime.now()));
    return true;
  }

  @override
  Future<bool> reclaim(String connectionId, String todoId, DateTime claimedAt) async {
    final r = rows[todoId];
    if (r == null || r.pageId != null || r.claimedAt != claimedAt) return false;
    r.claimedAt = DateTime.now();
    touch(r);
    return true;
  }

  @override
  Future<void> saveLink(String connectionId, String todoId, {String? pageId, String? status, NotionValues? base}) async {
    final r = rows[todoId]!;
    r.pageId = pageId ?? r.pageId;
    r.status = status ?? r.status;
    r.base = base ?? r.base;
    touch(r);
  }

  @override
  Future<void> releasePage(String connectionId, String todoId) async {
    final r = rows[todoId]!
      ..pageId = null
      ..base = null
      ..claimedAt = DateTime.utc(2000);
    touch(r);
  }

  @override
  Future<void> clearBases(String connectionId) async {
    for (final r in rows.values) {
      r.base = null;
      touch(r);
    }
  }

  @override
  Future<void> dropLinks(String connectionId) async => rows.clear();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 기기마다 따로 가지는 저장소.
class _MemoryStore implements StorageService {
  final data = <String, String>{};
  @override
  Future<void> reload() async {}
  @override
  Object? readJson(String key) => data[key] == null ? null : jsonDecode(data[key]!);
  @override
  Future<void> writeJson(String key, Object value) async => data[key] = jsonEncode(value);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Device {
  _Device(this.server, this.api) {
    journal = JournalRepository(store);
    notion = NotionRepository(store, server, api, journal);
  }
  final _FakeServer server;
  final _FakeNotion api;
  final store = _MemoryStore();
  late JournalRepository journal;
  late NotionRepository notion;

  Todo todo(String text) => journal.todos.singleWhere((t) => t.text == text);
  List<String> get texts => [for (final t in journal.todos) t.text];

  Future<void> connect() async {
    await notion.attach(_FakeNotion.tableInfo, dateId: 'd', done: const NotionDone(id: 'c', type: 'checkbox'));
    await notion.sync();
    expect(notion.lastError, isNull);
  }

  /// 앱을 껐다 켠 것처럼 저장된 내용으로 다시 만든다.
  Future<void> restart() async {
    journal = JournalRepository(store);
    notion = NotionRepository(store, server, api, journal);
    await journal.load();
    await notion.load();
  }

  /// 기기 간 동기화가 투두를 옮긴 것처럼 복사한다.
  Future<void> receiveTodosFrom(_Device other) async {
    store.data['todos'] = other.store.data['todos'] ?? '[]';
    await journal.load();
  }
}

void main() {
  late _FakeServer server;
  late _FakeNotion api;
  late _Device phone;

  setUp(() {
    server = _FakeServer();
    api = _FakeNotion();
    phone = _Device(server, api);
  });

  group('처음 연결', () {
    test('양쪽 모두 오늘 이후의 끝나지 않은 것만 맞춘다', () async {
      await phone.journal.addTodo('앱 오늘', _day(0));
      await phone.journal.addTodo('앱 지난', _day(-1));
      await phone.journal.addTodo('앱 완료', _day(0), done: true);
      api.add('노션 내일', _day(1));
      api.add('노션 지난', _day(-1));
      api.add('노션 완료', _day(1), done: true);
      api.add('노션 날짜 없음', null);
      await phone.connect();
      expect(api.log, ['create 앱 오늘']);
      expect(phone.texts, ['앱 오늘', '앱 지난', '앱 완료', '노션 내일']);
      await phone.notion.sync();
      expect(api.log, ['create 앱 오늘']);
      expect(phone.journal.todos.length, 4);
    });

    test('제목과 날짜가 같으면 하나로 묶고 시간과 체크는 투두 값으로 맞춘다', () async {
      await phone.journal.addTodo('회의', _day(1), time: '09:30');
      final id = api.add('회의', _day(1), done: true);
      await phone.connect();
      expect(phone.journal.todos.length, 1);
      expect(api.pages.length, 1);
      expect(api.pages[id]!.done, isFalse);
      expect(localSchedule(api.pages[id]!.start!), (_day(1), '09:30'));
    });

    test('필터에 맞지 않는 페이지는 가져오지 않는다', () async {
      final id = api.add('업무', _day(1));
      api.pages[id]!.matches = false;
      await phone.connect();
      expect(phone.journal.todos, isEmpty);
    });
  });

  group('바뀐 내용', () {
    late String page;
    setUp(() async {
      page = api.add('장보기', _day(1));
      await phone.connect();
      api.log.clear();
    });

    test('노션에서 바꾼 제목, 날짜, 시간, 체크를 가져온다', () async {
      final at = DateTime.parse('${_day(2)}T15:00:00');
      api.edit(page, (p) {
        p.text = '장보기 2';
        p.start = at.toUtc().toIso8601String();
        p.done = true;
      });
      await phone.notion.sync();
      final t = phone.todo('장보기 2');
      expect((t.date, t.time, t.done), (_day(2), '15:00', true));
      expect(api.log, isEmpty);
    });

    test('투두에서 바꾼 필드만 노션에 올리고 나머지는 가져온다', () async {
      await phone.journal.patchTodo(phone.todo('장보기').id, done: true);
      api.edit(page, (p) => p.text = '마트 장보기');
      await phone.notion.sync();
      expect(api.pages[page]!.done, isTrue);
      expect(api.pages[page]!.text, '마트 장보기');
      expect(phone.todo('마트 장보기').done, isTrue);
    });

    test('같은 필드를 양쪽에서 바꾸면 투두가 이긴다', () async {
      await phone.journal.patchTodo(phone.todo('장보기').id, text: '앱 제목');
      api.edit(page, (p) => p.text = '노션 제목');
      await phone.notion.sync();
      expect(api.pages[page]!.text, '앱 제목');
      expect(phone.texts, ['앱 제목']);
    });

    test('기간은 길이를 유지한 채 옮긴다', () async {
      api.edit(page, (p) => p.end = _day(3));
      await phone.notion.sync();
      await phone.journal.patchTodo(phone.todo('장보기').id, date: _day(5));
      await phone.notion.sync();
      expect((api.pages[page]!.start, api.pages[page]!.end), (_day(5), _day(7)));
    });

    test('노션에서 날짜를 지우면 투두는 마지막 날짜를 지킨다', () async {
      api.edit(page, (p) => p.start = null);
      await phone.notion.sync();
      await phone.notion.sync();
      expect(phone.todo('장보기').date, _day(1));
      expect(api.log, isEmpty);
    });

    test('연결한 뒤 만든 투두는 이미 끝냈어도 올린다', () async {
      await phone.journal.addTodo('바로 끝냄', _day(0), done: true);
      await phone.notion.sync();
      expect(api.log, ['create 바로 끝냄']);
    });
  });

  group('삭제', () {
    late String page;
    late String id;
    setUp(() async {
      page = api.add('장보기', _day(1));
      await phone.connect();
      id = phone.todo('장보기').id;
      api.log.clear();
    });

    test('노션에서 지우면 투두도 지운다', () async {
      api.pages[page]!.inTrash = true;
      await phone.notion.sync();
      expect(phone.journal.todos, isEmpty);
    });

    test('노션에서 지웠어도 그사이 고친 투두는 지키고 새로 만든다', () async {
      api.pages[page]!.inTrash = true;
      await phone.journal.patchTodo(id, text: '장보기 고침');
      await phone.notion.sync();
      expect(phone.texts, ['장보기 고침']);
      expect(api.log, ['create 장보기 고침']);
    });

    test('볼 수 없게 된 페이지 때문에 투두를 지우지 않는다', () async {
      api.pages.remove(page);
      await phone.notion.sync();
      expect(phone.texts, ['장보기']);
    });

    test('노션에서도 지우기를 고르면 휴지통으로 옮긴다', () async {
      await phone.notion.decideDeletion([id], trash: true);
      await phone.journal.deleteTodo(id);
      await phone.notion.sync();
      expect(api.log, ['trash $page']);
    });

    test('남기기를 고르면 페이지를 두고 다시 가져오지 않는다', () async {
      await phone.notion.decideDeletion([id], trash: false);
      await phone.journal.deleteTodo(id);
      await phone.notion.sync();
      api.edit(page, (p) => p.text = '장보기 수정');
      await phone.notion.sync();
      expect(api.log, isEmpty);
      expect(phone.journal.todos, isEmpty);
    });

    test('묻지 않고 사라진 투두(백업, 초기화)는 노션 페이지를 건드리지 않는다', () async {
      await phone.journal.resetAll();
      await phone.notion.sync();
      expect(api.log, isEmpty);
      expect(api.pages[page]!.inTrash, isFalse);
      expect(phone.journal.todos, isEmpty);
    });

    test('캘린더에서 지운 투두는 답할 때까지 노션 페이지를 둔다', () async {
      final t = phone.todo('장보기');
      await phone.journal.deleteTodo(id);
      await phone.notion.askAboutDeleted(t);
      await phone.notion.sync();
      await phone.restart();
      expect(phone.notion.asks, {id: '장보기'});
      expect(api.log, isEmpty);
      await phone.notion.answerAsks(trash: true);
      expect(api.log, ['trash $page']);
      expect(phone.notion.asks, isEmpty);
    });

    test('페이지를 만드는 사이에 지운 투두는 만든 페이지를 치운다', () async {
      final t = await phone.journal.addTodo('금방 지움', _day(0));
      api.beforeCreate = () => phone.journal.deleteTodo(t.id);
      await phone.notion.sync();
      expect(api.pages.values.singleWhere((p) => p.text == '금방 지움').inTrash, isTrue);
    });
  });

  group('기기 두 대', () {
    late _Device pc;
    setUp(() async {
      pc = _Device(server, api);
      await phone.connect();
      await pc.notion.sync();
    });

    test('같은 새 투두와 새 페이지를 동시에 맞춰도 하나씩만 생긴다', () async {
      await phone.journal.addTodo('앱에서', _day(0));
      await pc.receiveTodosFrom(phone);
      api.add('노션에서', _day(0));
      await Future.wait([phone.notion.sync(), pc.notion.sync()]);
      expect(api.log, ['create 앱에서']);
      final imported = [...phone.texts, ...pc.texts].where((t) => t == '노션에서');
      expect(imported.length, 1);
    });

    test('다른 기기가 가져온 변경이 늦게 도착해도 옛 값으로 되돌리지 않는다', () async {
      final page = api.add('처음', _day(0));
      await phone.notion.sync();
      await pc.receiveTodosFrom(phone);
      await pc.notion.sync();

      api.edit(page, (p) => p.text = '둘째');
      await phone.notion.sync();
      await pc.receiveTodosFrom(phone); // PC는 아직 노션을 보지 못했다
      api.edit(page, (p) => p.text = '셋째');
      await pc.notion.sync();
      expect(api.pages[page]!.text, '셋째');
      expect(pc.texts, ['셋째']);
    });

    test('아직 받지 못한 투두를 지운 것으로 보지 않는다', () async {
      await phone.journal.addTodo('폰에만', _day(0));
      await phone.notion.sync();
      await pc.notion.sync();
      expect(api.pages.values.single.inTrash, isFalse);
    });

    test('다른 기기에서 연결을 해제하면 투두를 남기고 멈춘다', () async {
      await phone.journal.addTodo('남는 투두', _day(0));
      await phone.notion.sync();
      await pc.notion.detach();
      await phone.notion.sync();
      expect(phone.notion.config, isNull);
      expect(phone.texts, ['남는 투두']);
      expect(api.pages.values.single.inTrash, isFalse);
    });
  });

  group('오류', () {
    test('연결이 끊겨도 투두는 그대로이고 다시 연결하면 밀린 변경을 올린다', () async {
      await phone.connect();
      await phone.journal.addTodo('끊긴 동안', _day(0));
      api.failWith = const NotionDisconnected();
      await phone.notion.sync();
      expect(phone.notion.connected, isFalse);
      expect(phone.texts, ['끊긴 동안']);
      api.failWith = null;
      await phone.notion.sync();
      expect(phone.notion.lastError, isNull);
      expect(api.log, ['create 끊긴 동안']);
    });

    test('가져오다가 앱이 꺼져도 다음에 투두로 만든다', () async {
      await phone.connect();
      final page = api.add('끊긴 가져오기', _day(0));
      await server.claim('x', 'half', pageId: page);
      final saved = jsonDecode(phone.store.data['notion']!) as Map<String, dynamic>;
      phone.store.data['notion'] = jsonEncode({...saved, 'importing': ['half']});
      await phone.restart();
      await phone.notion.sync();
      expect(phone.journal.todos.single.id, 'half');
    });

    test('위젯에서 체크하면 바로 노션에 올리고 앱은 다시 올리지 않는다', () async {
      final page = api.add('위젯', _day(0));
      await phone.connect();
      api.log.clear();
      final t = await phone.journal.patchTodo(phone.todo('위젯').id, done: true);
      await phone.notion.pushDone(t!);
      expect(api.pages[page]!.done, isTrue);
      await phone.notion.sync();
      expect(api.log, ['update $page']);
    });
  });

  group('노션 값', () {
    test('링크에서 표 ID를 꺼낸다', () {
      const id = '0123456789abcdef0123456789abcdef';
      expect(notionIdFromLink('https://www.notion.so/me/Todo-face-$id?v=ffffffffffffffffffffffffffffffff'), id);
      expect(notionIdFromLink('https://app.notion.com/p/$id'), id);
      expect(notionIdFromLink('https://example.com'), isNull);
    });

    test('상태 속성은 완료 그룹만 완료로 보고 정한 상태로 쓴다', () {
      final done = NotionDone.of(NotionProp.fromJson('', {
        'id': 's', 'type': 'status',
        'status': {
          'options': [
            {'id': '1', 'name': '시작 전'}, {'id': '2', 'name': '진행 중'}, {'id': '3', 'name': '보관'}, {'id': '4', 'name': '완료'},
          ],
          'groups': [
            {'name': 'To-do', 'option_ids': ['1']},
            {'name': 'In progress', 'option_ids': ['2']},
            {'name': 'Complete', 'option_ids': ['3', '4']},
          ],
        },
      }));
      bool read(String id) => done.read({'status': {'id': id}});
      expect([read('1'), read('2'), read('3'), read('4')], [false, false, true, true]);
      expect(done.write(true), {'status': {'id': '4'}});
      expect(done.write(false), {'status': {'id': '1'}});
      expect(done.read({'status': null}), isFalse);
    });

    test('토큰이 거절되면 한 번 새로 받아 다시 보내고, 요청이 많으면 기다린다', () async {
      final seen = <String>[];
      var calls = 0;
      final api = NotionHttpApi(
        ({String? stale}) async => stale == null ? 'old' : 'new',
        gap: Duration.zero,
        client: MockClient((req) async {
          seen.add(req.headers['Authorization']!);
          return switch (++calls) {
            1 => http.Response('{}', 401),
            2 => http.Response('{}', 429, headers: {'retry-after': '0'}),
            _ => http.Response('{"id":"t","title":[],"properties":{}}', 200),
          };
        }),
      );
      await api.table('t');
      expect(seen.first, 'Bearer old');
      expect(seen[1], 'Bearer new');
      expect(calls, 3);
    });
  });

  setUpAll(() => SharedPreferences.setMockInitialValues({}));
}
