import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/repositories/cloud_sync_repository.dart';
import '../data/repositories/calendar_repository.dart';
import '../data/repositories/journal_repository.dart';
import '../data/repositories/notion_repository.dart';
import '../data/repositories/routine_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/services/cloud_backend.dart';
import '../data/services/home_widget_service.dart';
import '../data/services/calendar_service.dart';
import '../data/services/notification_service.dart';
import '../data/services/notion_api.dart';
import '../data/services/notion_server.dart';
import '../data/services/storage_service.dart';
import '../domain/models/date_key.dart';
import '../domain/use_cases/alarm_plan_use_case.dart';
import '../domain/use_cases/routine_analyzer.dart';
import '../domain/use_cases/widget_snapshot_use_case.dart';

/// 홈 화면 위젯이 앱을 열지 않고 보내는 요청을 백그라운드에서 처리한다.
///  - `myroutine://toggle?id=<루틴 ID>`: 오늘 그 루틴의 체크를 바꾼다.
///  - `myroutine://toggletodo?id=<투두 ID>`: 그 투두의 완료 상태를 바꾼다.
///  - `myroutine://refresh`: 날짜나 시간대가 바뀌었을 때 위젯 데이터와 알람을 새로 만든다.
///
/// 저장과 위젯 갱신을 먼저 끝내고, 서버와 알람처럼 오래 걸리는 일은 그 뒤에 한다.
/// 연달아 누르면 이 함수가 겹쳐 불리므로 저장은 한 번에 하나씩 하고, 뒤의 일은 모아서 한다.
@pragma('vm:entry-point')
Future<void> widgetBackgroundCallback(Uri? uri) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (uri == null) return;
  await HomeWidgetService.configure();
  final storage = await StorageService.create();

  final applied = _applying.then((_) => applyWidgetAction(storage, uri));
  _applying = applied.then<void>((_) {}, onError: (Object e) => debugPrint('위젯 요청 처리 실패: $e'));
  await _applying;

  if (uri.host == 'toggletodo') _notionTodos.add(uri.queryParameters['id'] ?? '');
  if (uri.host != 'refresh') _cloudNeeded = true;
  if (_followQueued) return;
  _followQueued = true;
  _following = _following.then((_) {
    _followQueued = false;
    return _followUp(storage);
  }).catchError((Object e) => debugPrint('위젯 요청 뒤처리 실패: $e'));
  await _following;
}

Future<void> _applying = Future.value();
Future<void> _following = Future.value();
bool _followQueued = false;
bool _cloudNeeded = false;
final _notionTodos = <String>{};

/// 위젯의 요청을 저장하고 위젯을 다시 그린다. 서버는 부르지 않는다.
@visibleForTesting
Future<void> applyWidgetAction(StorageService storage, Uri uri) async {
  final routine = RoutineRepository(storage);
  final journal = JournalRepository(storage);
  // 하루 시작 시각을 먼저 읽어야 "오늘"이 앱과 같아진다.
  final settings = SettingsRepository(storage);
  await Future.wait([routine.load(), journal.load(), settings.load()]);

  final id = uri.queryParameters['id'] ?? '';
  // 1.9.0까지의 위젯은 done 없이 "뒤집기"만 보낸다.
  final done = switch (uri.queryParameters['done']) { 'true' => true, 'false' => false, _ => null };
  try {
    switch (uri.host) {
      case 'toggletodo': // URI 호스트는 소문자로 정규화되므로 소문자로 쓴다
        final todo = journal.todos.where((t) => t.id == id).firstOrNull;
        if (todo != null) await journal.patchTodo(id, done: done ?? !todo.done);
      case 'toggle':
        final date = uri.queryParameters['date'] ?? todayKey();
        await (done == null ? routine.toggle(id, date) : routine.setDone(id, date, done));
      case 'refresh':
        break;
      default:
        debugPrint('알 수 없는 위젯 요청: $uri');
        return;
    }
  } on StorageWriteException catch (e) {
    // 저장에 실패하면 체크가 바뀌지 않은 상태 그대로 위젯을 다시 그려, 화면과 저장 내용이 어긋나지 않게 한다
    debugPrint('위젯 체크 저장 실패: $e');
  }

  final at = uri.queryParameters['at'];
  await _pushWidget(
    routine,
    journal,
    keepOrder: uri.host != 'refresh',
    saved: at == null ? null : ('pending:${uri.host == 'toggletodo' ? 'todo' : 'habit'}:$id', at),
  );
}

Future<void> _pushWidget(
  RoutineRepository routine,
  JournalRepository journal, {
  required bool keepOrder,
  (String, String)? saved,
}) async {
  final widgets = HomeWidgetService();
  final snapshot = WidgetSnapshotUseCase(routine, RoutineAnalyzer(routine), journal: journal);
  await widgets.push(snapshot.build(todoOrder: keepOrder ? await widgets.shownTodos() : const []), saved: saved);
}

Future<void> _followUp(StorageService storage) async {
  final routine = RoutineRepository(storage);
  final journal = JournalRepository(storage);
  final settings = SettingsRepository(storage);
  Future<void> load() => Future.wait([routine.load(), journal.load(), settings.load()]);
  await load();

  if (_cloudNeeded) {
    _cloudNeeded = false;
    var received = false;
    await _syncToCloud(storage, () async {
      received = true;
      await load();
    });
    if (received) await _pushWidget(routine, journal, keepOrder: true);
  }

  // 위젯에서 체크한 루틴의 알람을 취소하고, 앱을 오래 열지 않아도 알람 예약이 이어지게 다시 만든다.
  try {
    final calendar = CalendarRepository(storage, CalendarService(), journal);
    await calendar.load();
    final s = settings.settings;
    final notifications = NotificationService();
    await notifications.init();
    await notifications.replaceAll(
      AlarmPlanUseCase(routine, RoutineAnalyzer(routine), journal: journal, isCalendarTodo: calendar.isLinked)
          .build(morning: s.morningAlarm, evening: s.eveningAlarm, todos: s.todoAlarm),
    );
  } on Exception catch (e) {
    debugPrint('위젯 콜백에서 알람 재예약 실패: $e');
  }

  final todos = _notionTodos.toList();
  _notionTodos.clear();
  for (final id in todos) {
    await _pushToNotion(storage, journal, id);
  }
}

/// 위젯에서 체크한 투두를 노션에도 바로 반영한다. 실패하면 다음에 앱을 열 때 올라간다.
Future<void> _pushToNotion(StorageService storage, JournalRepository journal, String id) async {
  final todo = journal.todos.where((t) => t.id == id).firstOrNull;
  if (todo == null) return;
  try {
    final server = SupabaseNotionServer(Supabase.instance.client);
    final notion = NotionRepository(storage, server, NotionHttpApi(server.token), journal);
    await notion.load();
    await notion.pushDone(todo);
  } on Exception catch (e) {
    debugPrint('위젯 콜백에서 노션 반영 실패: $e');
  }
}

/// 위젯에서 체크한 내용을 앱을 열지 않아도 PC에 보이게 바로 올린다.
/// 실패해도 다음에 앱을 열 때 해시 비교로 다시 올라가므로 기록만 남긴다.
Future<void> _syncToCloud(StorageService storage, Future<void> Function() reload) async {
  try {
    await Supabase.initialize(url: cloudUrl, publishableKey: cloudKey);
    final client = Supabase.instance.client;
    // 저장된 로그인 세션은 초기화 뒤 비동기로 복원되므로 첫 인증 이벤트를 기다린다.
    if (client.auth.currentSession == null) {
      await client.auth.onAuthStateChange.first.timeout(const Duration(seconds: 5));
    }
    final cloud = CloudSyncRepository(
      storage,
      SupabaseBackend(client, await CloudSyncRepository.deviceId(storage)),
      onRemoteApplied: reload,
    );
    await cloud.sync();
  } on Exception catch (e) {
    debugPrint('위젯 콜백에서 기기 간 동기화 실패: $e');
  }
}
