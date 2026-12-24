import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_routine/app/widget_background.dart';
import 'package:my_routine/data/repositories/journal_repository.dart';
import 'package:my_routine/data/repositories/routine_repository.dart';
import 'package:my_routine/data/services/storage_service.dart';
import 'package:my_routine/domain/models/date_key.dart';
import 'package:my_routine/domain/models/journal_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final widget = <String, Object?>{};
  late StorageService storage;
  late JournalRepository journal;
  late RoutineRepository routine;

  setUp(() async {
    widget.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('home_widget'),
      (call) async {
        final a = (call.arguments as Map?) ?? const {};
        if (call.method == 'saveWidgetData') widget['${a['id']}'] = a['data'];
        if (call.method == 'getWidgetData') return widget['${a['id']}'] ?? a['defaultValue'];
        return true;
      },
    );
    SharedPreferences.setMockInitialValues({});
    storage = await StorageService.create();
    final today = todayKey();
    await storage.writeJson('todos', [
      for (final id in ['a', 'b', 'c']) Todo(id: id, text: id, date: today).toJson(),
    ]);
    journal = JournalRepository(storage);
    routine = RoutineRepository(storage);
    await journal.load();
    await routine.load();
  });

  Uri check(String host, String id, bool done, {String at = '1'}) => Uri.parse(
    'myroutine://$host?id=$id&done=$done&date=${todayKey()}&at=$at',
  );
  Map snapshot() => jsonDecode(widget['snapshot'] as String) as Map;
  List<String> shown() => [for (final t in snapshot()['todos'] as List) '${(t as Map)['id']}'];

  test('같은 체크 요청이 두 번 와도 결과가 뒤집히지 않는다', () async {
    final id = routine.habits.first.id;
    await applyWidgetAction(storage, check('toggle', id, true));
    await applyWidgetAction(storage, check('toggle', id, true));
    await routine.load();
    expect(routine.isDone(id, todayKey()), isTrue);
  });

  test('투두를 체크해도 위젯의 순서는 그대로라 다음 항목이 밀리지 않는다', () async {
    await applyWidgetAction(storage, check('toggletodo', 'zz', true));
    final before = shown();
    await applyWidgetAction(storage, check('toggletodo', before.first, true));
    expect(shown(), before);
    await journal.load();
    expect(journal.todos.firstWhere((t) => t.id == before.first).done, isTrue);
    await applyWidgetAction(storage, Uri.parse('myroutine://refresh'));
    expect(shown().last, before.first);
  });

  test('저장을 마친 체크 표시만 지우고, 그사이 다시 누른 표시는 남긴다', () async {
    widget['pending:todo:a'] = 'true|1';
    widget['pending:todo:b'] = 'false|9';
    await applyWidgetAction(storage, check('toggletodo', 'a', true));
    await applyWidgetAction(storage, check('toggletodo', 'b', true));
    expect(widget['pending:todo:a'], isNull);
    expect(widget['pending:todo:b'], 'false|9');
  });

  test('1.9.0의 위젯이 보내는 done 없는 요청은 뒤집는다', () async {
    await applyWidgetAction(storage, Uri.parse('myroutine://toggletodo?id=a'));
    await journal.load();
    expect(journal.todos.firstWhere((t) => t.id == 'a').done, isTrue);
  });
}
