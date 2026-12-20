// 사용자 지정 파일 번호 규칙을 따른다.
// ignore_for_file: file_names

import 'package:flutter_test/flutter_test.dart';
import 'package:my_routine/data/repositories/journal_repository.dart';
import 'package:my_routine/data/repositories/settings_repository.dart';
import 'package:my_routine/data/services/notification_service.dart';
import 'package:my_routine/data/services/storage_service.dart';
import 'package:my_routine/domain/models/date_key.dart';
import 'package:my_routine/domain/use_cases/alarm_plan_use_case.dart';
import 'package:my_routine/domain/use_cases/routine_analyzer.dart';

import '../test_helpers.dart';

void main() {
  tearDown(() => dayStartMinutes = 0);

  test('하루 시작 시각 전까지는 전날이다', () {
    dayStartMinutes = parseDayStart('04:00');
    expect(dateKey(logicalNow(DateTime(2026, 10, 14, 3, 59))), '2026-10-13');
    expect(dateKey(logicalNow(DateTime(2026, 10, 14, 4))), '2026-10-14');
    expect(nextDayStart(DateTime(2026, 10, 14, 1)), DateTime(2026, 10, 14, 4));
    expect(nextDayStart(DateTime(2026, 10, 14, 5)), DateTime(2026, 10, 15, 4));
    expect(timeOnDay('2026-10-14', 1, 30), DateTime(2026, 10, 15, 1, 30));
    expect(timeOnDay('2026-10-14', 9, 0), DateTime(2026, 10, 14, 9));
    expect(parseDayStart('13:00'), 0);
  });

  test('하루 시작 시각은 저장되고 다시 읽힌다', () async {
    await emptyRoutine();
    final store = await StorageService.create();
    final settings = SettingsRepository(store);
    await settings.load();
    await settings.update(settings.settings.copyWith(dayStart: '05:30'));
    expect(store.readString(SettingsRepository.dayStartKey), '05:30');
    dayStartMinutes = 0;
    await settings.load();
    expect(dayStartMinutes, 330);
  });

  test('시각이 있는 남은 투두를 알리고, 캘린더 투두는 달력 날짜 그대로 울린다', () async {
    dayStartMinutes = 240;
    final routine = await emptyRoutine();
    final journal = JournalRepository(await StorageService.create());
    await journal.load();
    await journal.addTodo('회의', '2026-10-14', time: '15:00');
    await journal.addTodo('새벽 작업', '2026-10-14', time: '01:00');
    final linked = await journal.addTodo('일정', '2026-10-15', time: '02:00');
    await journal.addTodo('끝낸 일', '2026-10-14', time: '16:00', done: true);
    await journal.addTodo('종일', '2026-10-14');
    final plan = AlarmPlanUseCase(
      routine,
      RoutineAnalyzer(routine),
      journal: journal,
      isCalendarTodo: (id) => id == linked.id,
    );
    final now = DateTime(2026, 10, 14, 10);
    final out = plan.build(now: now);
    expect({for (final a in out) a.title: a.at}, {
      '회의': DateTime(2026, 10, 14, 15),
      '새벽 작업': DateTime(2026, 10, 15, 1),
      '일정': DateTime(2026, 10, 15, 2),
    });
    expect(plan.build(now: now, todos: false), isEmpty);
  });

  test('PC 알림은 막 시각이 된 것만 띄운다', () {
    AlarmSpec at(int minute) => AlarmSpec(id: minute, title: '$minute', body: '', at: DateTime(2026, 10, 14, 9, minute));
    final due = NotificationService.dueOf([at(0), at(25), at(31)], DateTime(2026, 10, 14, 9, 30));
    expect(due.map((s) => s.id), [25]);
  });
}
