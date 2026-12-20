import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../domain/use_cases/alarm_plan_use_case.dart';

/// 루틴과 투두 알람. 안드로이드는 시스템에 예약하고, PC(Windows)는 앱이 켜져 있는 동안(트레이 포함) 직접 띄운다.
class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  bool get _windows => defaultTargetPlatform == TargetPlatform.windows;

  /// PC에서 아직 울리지 않은 알람.
  List<AlarmSpec> _pending = [];
  Timer? _tick;

  /// 지금 울려야 할 알람. 절전 등으로 10분 넘게 늦은 것은 버린다.
  @visibleForTesting
  static List<AlarmSpec> dueOf(List<AlarmSpec> specs, DateTime now) =>
      [for (final s in specs) if (!s.at.isAfter(now) && now.difference(s.at) < const Duration(minutes: 10)) s];

  static const _channel = AndroidNotificationDetails(
    'habit_alarms',
    '루틴 알람',
    channelDescription: '루틴을 할 시간에 알려 줘요',
    importance: Importance.high,
    priority: Priority.high,
    icon: 'ic_stat_notify',
  );

  Future<void> init() async {
    if (_windows) {
      try {
        _ready = await _plugin.initialize(
              settings: const InitializationSettings(
                windows: WindowsInitializationSettings(
                  appName: '루티닝',
                  appUserModelId: 'SUnDo.Routining',
                  guid: '7f3c2a91-5d4e-4b8a-9c16-2e8f0a6d4b73',
                ),
              ),
            ) ??
            false;
      } catch (e) {
        debugPrint('Windows 알림을 준비하지 못했다: $e');
      }
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android) return;
    tz_data.initializeTimeZones();
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone.identifier));
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('ic_stat_notify')),
    );
    _ready = true;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  Future<bool> notificationsEnabled() async =>
      _windows ? _ready : (await _android?.areNotificationsEnabled()) ?? false;

  /// Android 13 이상에서 알림 권한을 요청한다.
  Future<bool> requestPermission() async {
    final granted = await _android?.requestNotificationsPermission();
    await _android?.requestExactAlarmsPermission();
    return granted ?? false;
  }

  Future<void> showTest() => _plugin.show(
        id: 1,
        title: '알림 테스트',
        body: '이렇게 알려 드려요',
        notificationDetails: const NotificationDetails(android: _channel),
      );

  Future<void> _fireDue() async {
    final now = DateTime.now();
    final due = dueOf(_pending, now);
    _pending = [for (final s in _pending) if (s.at.isAfter(now)) s];
    for (final s in due) {
      try {
        await _plugin.show(id: s.id, title: s.title, body: s.body, notificationDetails: const NotificationDetails());
      } on Exception catch (e) {
        debugPrint('알람을 띄우지 못했다 (${s.title}): $e');
      }
    }
  }

  /// 예약된 알림을 모두 지우고 새 계획으로 다시 예약한다.
  Future<void> replaceAll(List<AlarmSpec> specs) async {
    if (!_ready) return;
    if (_windows) {
      // 새 계획에는 이미 지난 시각이 없으므로, 막 울릴 때가 된 것을 먼저 띄운다.
      await _fireDue();
      _pending = [...specs];
      _tick ??= Timer.periodic(const Duration(seconds: 20), (_) => _fireDue());
      return;
    }
    await _plugin.cancelAll();
    if (!await notificationsEnabled()) return;
    final exact = (await _android?.canScheduleExactNotifications()) ?? false;
    for (final s in specs) {
      try {
        await _plugin.zonedSchedule(
          id: s.id,
          title: s.title,
          body: s.body,
          scheduledDate: tz.TZDateTime.from(s.at, tz.local),
          notificationDetails: const NotificationDetails(android: _channel),
          androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
        );
      } on Exception catch (e) {
        debugPrint('알람 예약 실패 (${s.title} ${s.at}): $e');
      }
    }
  }
}
