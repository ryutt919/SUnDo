import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../domain/use_cases/alarm_plan_use_case.dart';

/// 루틴과 투두 알람. 안드로이드, 아이폰, 맥은 시스템에 예약하고, Windows는 앱이 켜져 있는 동안(트레이 포함) 직접 띄운다.
class NotificationService {
  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  bool get _windows => defaultTargetPlatform == TargetPlatform.windows;
  bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;
  bool get _mac => defaultTargetPlatform == TargetPlatform.macOS;

  /// 알림을 쓸 수 있는 플랫폼.
  static bool get supported => switch (defaultTargetPlatform) {
        TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.macOS || TargetPlatform.windows => !kIsWeb,
        _ => false,
      };

  /// PC에서 아직 울리지 않은 알람.
  List<AlarmSpec> _pending = [];
  Timer? _tick;

  /// 지금 울려야 할 알람. 절전 등으로 10분 넘게 늦은 것은 버린다.
  @visibleForTesting
  static List<AlarmSpec> dueOf(List<AlarmSpec> specs, DateTime now) =>
      [for (final s in specs) if (!s.at.isAfter(now) && now.difference(s.at) < const Duration(minutes: 10)) s];

  static const _darwin = DarwinNotificationDetails(presentAlert: true, presentBanner: true, presentSound: true);

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'habit_alarms',
      '루틴 알람',
      channelDescription: '루틴을 할 시간에 알려 줘요',
      importance: Importance.high,
      priority: Priority.high,
      icon: 'ic_stat_notify',
    ),
    iOS: _darwin,
    macOS: _darwin,
  );

  // 아이폰과 맥은 권한을 설정 화면의 버튼에서 요청한다(시작하자마자 묻지 않는다).
  static const _darwinInit = DarwinInitializationSettings(
    requestAlertPermission: false,
    requestBadgePermission: false,
    requestSoundPermission: false,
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
    if (kIsWeb || !(defaultTargetPlatform == TargetPlatform.android || _ios || _mac)) return;
    tz_data.initializeTimeZones();
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone.identifier));
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_notify'),
        iOS: _darwinInit,
        macOS: _darwinInit,
      ),
    );
    _ready = true;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  IOSFlutterLocalNotificationsPlugin? get _iosPlugin =>
      _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>();

  MacOSFlutterLocalNotificationsPlugin? get _macPlugin =>
      _plugin.resolvePlatformSpecificImplementation<MacOSFlutterLocalNotificationsPlugin>();

  Future<bool> notificationsEnabled() async {
    if (_windows) return _ready;
    if (_ios) return (await _iosPlugin?.checkPermissions())?.isEnabled ?? false;
    if (_mac) return (await _macPlugin?.checkPermissions())?.isEnabled ?? false;
    return (await _android?.areNotificationsEnabled()) ?? false;
  }

  /// 알림 권한을 요청한다(Android 13 이상, 아이폰, 맥).
  Future<bool> requestPermission() async {
    if (_ios) return (await _iosPlugin?.requestPermissions(alert: true, badge: false, sound: true)) ?? false;
    if (_mac) return (await _macPlugin?.requestPermissions(alert: true, badge: false, sound: true)) ?? false;
    final granted = await _android?.requestNotificationsPermission();
    await _android?.requestExactAlarmsPermission();
    return granted ?? false;
  }

  Future<void> showTest() => _plugin.show(
        id: 1,
        title: '알림 테스트',
        body: '이렇게 알려 드려요',
        notificationDetails: _details,
      );

  Future<void> _fireDue() async {
    final now = DateTime.now();
    final due = dueOf(_pending, now);
    _pending = [for (final s in _pending) if (s.at.isAfter(now)) s];
    for (final s in due) {
      try {
        await _plugin.show(id: s.id, title: s.title, body: s.body, notificationDetails: _details);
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
    final exact = (await _android?.canScheduleExactNotifications()) ?? false; // 아이폰과 맥은 늘 정확하다
    for (final s in specs) {
      try {
        await _plugin.zonedSchedule(
          id: s.id,
          title: s.title,
          body: s.body,
          scheduledDate: tz.TZDateTime.from(s.at, tz.local),
          notificationDetails: _details,
          androidScheduleMode: exact ? AndroidScheduleMode.exactAllowWhileIdle : AndroidScheduleMode.inexactAllowWhileIdle,
        );
      } on Exception catch (e) {
        debugPrint('알람 예약 실패 (${s.title} ${s.at}): $e');
      }
    }
  }
}
