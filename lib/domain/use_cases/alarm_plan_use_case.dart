import 'package:flutter/foundation.dart';

import '../../data/repositories/journal_repository.dart';
import '../../data/repositories/routine_repository.dart';
import '../models/date_key.dart';
import '../models/journal_models.dart';
import 'routine_analyzer.dart';

class AlarmSpec {
  const AlarmSpec({required this.id, required this.title, required this.body, required this.at});
  final int id;
  final String title;
  final String body;
  final DateTime at;
}

/// 앞으로 며칠 동안 울려야 할 루틴과 투두 알람 목록을 만든다.
/// 반복 규칙(요일, N일마다 등)을 지켜서, 해야 하는 날에만 알람을 만든다.
class AlarmPlanUseCase {
  AlarmPlanUseCase(this._routine, this._analyzer, {JournalRepository? journal, bool Function(String todoId)? isCalendarTodo})
      : _journal = journal,
        _isCalendarTodo = isCalendarTodo;

  final JournalRepository? _journal;

  /// 캘린더와 연결된 투두는 일정에 적힌 달력 날짜 그대로 울린다.
  final bool Function(String todoId)? _isCalendarTodo;

  final RoutineRepository _routine;
  final RoutineAnalyzer _analyzer;

  static const horizonDays = 14;
  /// Android는 약 500개, 아이폰과 맥은 예약(대기) 알림이 64개까지라서 플랫폼에 맞춰 상한을 둔다.
  static int get maxAlarms =>
      defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS ? 60 : 400;

  /// [morning], [evening]은 'HH:mm' (빈 문자열이면 끔). 쉬는 날에는 울리지 않는다.
  List<AlarmSpec> build({DateTime? now, String morning = '', String evening = '', bool todos = true}) {
    final n = now ?? DateTime.now();
    final startKey = dateKey(logicalNow(n));
    final out = <AlarmSpec>[];
    for (var i = 0; i < horizonDays; i++) {
      final key = addDaysKey(startKey, i);
      if (_routine.isRest(key)) continue;
      final due = _analyzer.dueHabits(key).length;
      final m = _at(key, morning);
      if (m != null && m.isAfter(n) && due > 0) {
        out.add(AlarmSpec(id: _stableId('morning', key), title: '좋은 아침이에요', body: '오늘의 루틴을 확인해 보세요', at: m));
      }
      final e = _at(key, evening);
      if (e != null && e.isAfter(n)) {
        out.add(AlarmSpec(id: _stableId('evening', key), title: '오늘 하루 어땠나요?', body: '루틴을 확인하고 회고를 남겨 보세요', at: e));
      }
    }
    for (final h in _routine.habits) {
      if (h.alarm.isEmpty || h.archived || !_analyzer.inActiveMode(h)) continue;
      final parts = h.alarm.split(':');
      if (parts.length != 2) continue;
      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);
      if (hour == null || minute == null) continue;
      for (var i = 0; i < horizonDays; i++) {
        final key = addDaysKey(startKey, i);
        if (_routine.isRest(key) || !_analyzer.isDue(h, key)) continue;
        if (_routine.isDone(h.id, key)) continue;
        final at = timeOnDay(key, hour, minute);
        if (!at.isAfter(n)) continue;
        out.add(AlarmSpec(
          id: _stableId(h.id, key),
          title: '${h.emoji} ${h.name}',
          body: h.context.isNotEmpty ? h.context : '지금 할 시간이에요',
          at: at,
        ));
      }
    }
    if (todos) {
      final lastKey = addDaysKey(startKey, horizonDays - 1);
      for (final t in _journal?.visibleTodos ?? const <Todo>[]) {
        if (t.done || !t.hasTime || t.date.compareTo(lastKey) > 0) continue;
        var at = _at(t.date, t.time);
        if (at == null) continue;
        if (_isCalendarTodo?.call(t.id) ?? false) {
          final d = parseDateKey(t.date);
          at = DateTime(d.year, d.month, d.day, at.hour, at.minute);
        }
        if (!at.isAfter(n)) continue;
        out.add(AlarmSpec(id: _stableId('todo-${t.id}', t.date), title: t.text, body: '${t.time} 투두', at: at));
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    // 일부 갤럭시 기기는 예약 알림이 500개를 넘으면 실패하므로, 가까운 알람부터 상한까지만 예약한다.
    return out.length > maxAlarms ? out.sublist(0, maxAlarms) : out;
  }

  static DateTime? _at(String key, String hhmm) {
    final p = hhmm.split(':');
    if (p.length != 2) return null;
    final h = int.tryParse(p[0]);
    final m = int.tryParse(p[1]);
    if (h == null || m == null) return null;
    return timeOnDay(key, h, m);
  }

  static int _stableId(String habitId, String date) {
    var h = 0;
    for (final c in '$habitId|$date'.codeUnits) {
      h = (h * 31 + c) & 0x3fffffff;
    }
    return h;
  }
}
