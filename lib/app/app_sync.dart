import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_dependencies.dart';

/// 데이터가 바뀔 때마다 홈 화면 위젯과 알람 예약을 맞춰 준다.
class AppSync {
  AppSync(this._deps);

  final AppDependencies _deps;
  Timer? _debounce;
  Timer? _calendarPoll;
  Future<void> _chain = Future.value();

  void start() {
    _deps.routine.addListener(_schedule);
    _deps.journal.addListener(_schedule);
    _deps.settings.addListener(_schedule);
    _deps.calendar.addListener(_scheduleOnCalendarSettings);
    // 캘린더에 새로 생긴 일정은 앱이 알 수 없으므로, 앱이 켜져 있는 동안 주기적으로 가져온다.
    _calendarPoll = Timer.periodic(const Duration(minutes: 10), (_) => _deps.calendar.sync());
    _deps.cloud.start();
    syncNow();
  }

  void dispose() {
    _deps.cloud.dispose();
    _debounce?.cancel();
    _calendarPoll?.cancel();
    _deps.routine.removeListener(_schedule);
    _deps.journal.removeListener(_schedule);
    _deps.settings.removeListener(_schedule);
    _deps.calendar.removeListener(_scheduleOnCalendarSettings);
  }

  // 동기화가 끝날 때마다 캘린더 저장소도 알림을 보내므로, 연동 설정이 바뀐 경우에만 다시 맞춘다.
  bool _lastCalendarOn = false;
  String _lastCalendarId = '';

  void _scheduleOnCalendarSettings() {
    final cal = _deps.calendar;
    if (cal.enabled == _lastCalendarOn && cal.calendarId == _lastCalendarId) return;
    _lastCalendarOn = cal.enabled;
    _lastCalendarId = cal.calendarId;
    _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), syncNow);
  }

  /// 동기화는 한 번에 하나씩만 실행한다. 예약을 지우고 다시 만드는 작업이 겹치면
  /// 이미 지운 알람이 되살아날 수 있기 때문이다.
  Future<void> syncNow() {
    _chain = _chain.then((_) => _run());
    return _chain;
  }

  Future<void> _run() async {
    // 다른 기기와 먼저 맞춘다. 받은 값이 있으면 저장소가 다시 읽히고 이 동기화가 한 번 더 예약된다.
    await _deps.cloud.sync();
    try {
      await _deps.widgets.push(_deps.widgetSnapshot.build());
    } on Exception catch (e) {
      debugPrint('위젯 갱신 실패: $e');
    }
    try {
      await _deps.calendar.sync();
    } on Exception catch (e) {
      debugPrint('캘린더 동기화 실패: $e');
    }
    try {
      final s = _deps.settings.settings;
      await _deps.notifications.replaceAll(
        _deps.alarmPlan.build(morning: s.morningAlarm, evening: s.eveningAlarm, todos: s.todoAlarm),
      );
    } on Exception catch (e) {
      debugPrint('알람 예약 실패: $e');
    }
  }
}
