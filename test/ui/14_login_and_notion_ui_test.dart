// 사용자 지정 파일 번호 규칙을 따른다.
// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_routine/data/repositories/cloud_sync_repository.dart';
import 'package:my_routine/data/repositories/journal_repository.dart';
import 'package:my_routine/data/repositories/notion_repository.dart';
import 'package:my_routine/data/services/cloud_backend.dart';
import 'package:my_routine/data/services/storage_service.dart';
import 'package:my_routine/domain/models/date_key.dart';
import 'package:my_routine/domain/models/notion_models.dart';
import 'package:my_routine/ui/features/settings/views/login_dialog.dart';
import 'package:my_routine/ui/features/settings/views/notion_section.dart';
import 'package:my_routine/ui/features/todos/view_models/todos_view_model.dart';
import 'package:my_routine/ui/features/todos/views/todos_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;

class _Backend implements CloudBackend {
  final log = <String>[];
  final auth = StreamController<void>.broadcast(sync: true);
  bool failPassword = false;
  @override
  String? email;
  @override
  Stream<void> get authChanges => auth.stream;
  @override
  Future<bool> signUp(String e, String p) async {
    log.add('signUp $e');
    return false;
  }

  @override
  Future<void> sendResetCode(String e) async => log.add('send $e');
  @override
  Future<void> verifyResetCode(String e, String code) async {
    if (code != '123456') throw const AuthException('Token has expired or is invalid');
    log.add('verify');
    email = e;
    auth.add(null);
  }

  @override
  Future<void> changePassword(String p) async {
    if (failPassword) throw const AuthException('New password should be different from the old password.');
    log.add('change');
  }

  @override
  Future<Map<String, RemoteEntry>> fetchAll() async => {};
  @override
  Future<String> put(String key, String? value) async => 't';
  @override
  void Function() listen(void Function() onChange) => () {};
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Notion extends ChangeNotifier implements NotionRepository {
  Set<String> linked = {};
  List<NotionTable> found = [];
  final attached = <String>[];
  @override
  bool? connected = true;
  @override
  String workspace = '';
  @override
  bool waitingForLogin = false;
  @override
  bool busy = false;
  @override
  String? lastError;
  @override
  bool needsTable = false;
  @override
  Future<void> checkConnection() async {}
  @override
  Future<void> sync() async {}
  @override
  Future<List<NotionTable>> tables() async => found;
  @override
  Future<NotionTable> createTable() async => _simple('new', '루티닝 할 일');
  @override
  Future<void> attach(NotionTable t, {required String dateId, required NotionDone done, NotionFilter? filter}) async =>
      attached.add('${t.id} $dateId ${done.id}');
  final decided = <bool>[];
  @override
  NotionConfig? config;
  @override
  bool isLinked(String id) => linked.contains(id);
  @override
  String? pageUrl(String id) => null;
  @override
  Future<void> decideDeletion(Iterable<String> ids, {required bool trash}) async => decided.add(trash);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

NotionTable _simple(String id, String title) => NotionTable(id: id, title: title, url: '', props: const [
  NotionProp(id: 'd', name: '날짜', type: 'date'),
  NotionProp(id: 'c', name: '완료', type: 'checkbox'),
]);

void main() {
  late _Backend backend;
  late CloudSyncRepository cloud;

  Future<void> openLogin(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    backend = _Backend();
    cloud = CloudSyncRepository(await StorageService.create(), backend, onRemoteApplied: () async {})..start();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => showDialog<void>(context: c, builder: (_) => LoginDialog(cloud: cloud)),
            child: const Text('열기'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
  }

  Finder field(String label) => find.widgetWithText(TextField, label);

  testWidgets('가입할 때 비밀번호가 서로 다르면 보내지 않는다', (tester) async {
    await openLogin(tester);
    expect(field('비밀번호 확인'), findsNothing);
    await tester.tap(find.text('계정 만들기'));
    await tester.pumpAndSettle();
    await tester.enterText(field('이메일'), 'a@b.c');
    await tester.enterText(field('비밀번호'), 'secret1');
    await tester.enterText(field('비밀번호 확인'), 'secret2');
    await tester.tap(find.widgetWithText(FilledButton, '가입'));
    await tester.pumpAndSettle();
    expect(find.text('비밀번호가 서로 달라요'), findsOneWidget);
    expect(backend.log, isEmpty);

    await tester.enterText(field('비밀번호 확인'), 'secret1');
    await tester.tap(find.widgetWithText(FilledButton, '가입'));
    await tester.pumpAndSettle();
    expect(backend.log, ['signUp a@b.c']);
    cloud.dispose();
  });

  testWidgets('인증 코드로 새 비밀번호를 정하고, 저장에 실패하면 코드 없이 다시 시도한다', (tester) async {
    await openLogin(tester);
    await tester.tap(find.text('비밀번호 찾기'));
    await tester.pumpAndSettle();
    await tester.enterText(field('이메일'), 'a@b.c');
    await tester.tap(find.text('코드 받기'));
    await tester.pumpAndSettle();
    await tester.enterText(field('인증 코드'), '000000');
    await tester.enterText(field('새 비밀번호'), 'secret1');
    await tester.enterText(field('비밀번호 확인'), 'secret1');
    await tester.tap(find.text('바꾸기'));
    await tester.pumpAndSettle();
    expect(find.text('인증 코드가 맞지 않거나 시간이 지났어요'), findsOneWidget);

    backend.failPassword = true;
    await tester.enterText(field('인증 코드'), '123456');
    await tester.tap(find.text('바꾸기'));
    await tester.pumpAndSettle();
    expect(find.text('지금 쓰는 비밀번호와 다른 비밀번호를 넣어 주세요'), findsOneWidget);

    backend.failPassword = false;
    await tester.tap(find.text('바꾸기'));
    await tester.pumpAndSettle();
    expect(backend.log, ['send a@b.c', 'verify', 'change']);
    expect(find.byType(LoginDialog), findsNothing);
    cloud.dispose();
  });

  testWidgets('노션과 이어진 투두를 밀어서 지우면 노션에서도 지울지 묻는다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final journal = JournalRepository(await StorageService.create());
    final t = await journal.addTodo('장보기', todayKey());
    final notion = _Notion()..linked = {t.id};
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => TodosViewModel(journal)),
          ChangeNotifierProvider<NotionRepository?>.value(value: notion),
        ],
        child: const MaterialApp(home: TodosScreen()),
      ),
    );
    await tester.drag(find.text('장보기'), const Offset(-700, 0));
    await tester.pumpAndSettle();
    expect(find.text('노션에서도 지울까요?'), findsOneWidget);
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(journal.todos.length, 1);
    expect(notion.decided, isEmpty);

    await tester.drag(find.text('장보기'), const Offset(-700, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('노션에는 남기기'));
    await tester.pumpAndSettle();
    expect(journal.todos, isEmpty);
    expect(notion.decided, [false]);
  });

  for (final (label, expected) in [('새 할 일 표 만들기', 'new d c'), ('쓰던 표', 'old d c')]) {
    testWidgets('노션에 로그인하고 "$label"를 한 번 누르면 연결된다', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final backend = _Backend()..email = 'a@b.c';
      final cloud = CloudSyncRepository(await StorageService.create(), backend, onRemoteApplied: () async {});
      final notion = _Notion()..found = [_simple('old', '쓰던 표')];
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CloudSyncRepository>.value(value: cloud),
            ChangeNotifierProvider<NotionRepository?>.value(value: notion),
          ],
          child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: NotionSection()))),
        ),
      );
      expect(find.byType(NotionTablePicker), findsNothing);
      notion
        ..needsTable = true
        ..notifyListeners();
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(notion.attached, [expected]);
      expect(find.byType(NotionTableDialog), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('막 허용한 표는 다시 찾기를 누르지 않아도 나타난다', (tester) async {
    final notion = _Notion();
    await tester.pumpWidget(MaterialApp(home: NotionTablePicker(notion: notion)));
    await tester.pump();
    expect(find.text('쓰던 표'), findsNothing);
    notion.found = [_simple('old', '쓰던 표')];
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('쓰던 표'), findsOneWidget);
  });

  testWidgets('표 설정 창은 속성을 추천하고, 거르기를 고르면 값도 골라야 저장된다', (tester) async {
    const table = NotionTable(id: 't', title: 'Life', url: '', props: [
      NotionProp(id: 'e', name: '종료 날짜', type: 'date'),
      NotionProp(id: 'd', name: '날짜', type: 'date'),
      NotionProp(id: 's', name: '', type: 'status'),
      NotionProp(id: 'k', name: '대분류', type: 'select', options: [(id: 'o', name: 'Todo')]),
    ]);
    await tester.pumpWidget(MaterialApp(home: NotionTableDialog(notion: _Notion(), table: table)));
    expect(find.text('날짜'), findsWidgets);
    expect(find.text('이름 없는 속성 (상태)'), findsOneWidget);
    FilledButton save() => tester.widget(find.widgetWithText(FilledButton, '연결'));
    expect(save().onPressed, isNotNull);

    await tester.tap(find.text('거르지 않고 모두'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('대분류').last);
    await tester.pumpAndSettle();
    expect(save().onPressed, isNull);
  });
}
