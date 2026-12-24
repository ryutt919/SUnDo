import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';

/// 홈 화면 위젯에 데이터를 넘기고 갱신을 요청한다.
/// Android는 네이티브 Kotlin 위젯, 아이폰은 WidgetKit 확장(ios/RoutiningWidget)이 같은 `snapshot` JSON을 읽는다.
class HomeWidgetService {
  static const _package = 'com.sundo.my_routine';
  static const todayProvider = '$_package.TodayWidgetProvider';
  static const todoProvider = '$_package.TodoWidgetProvider';
  static const weekProvider = '$_package.WeekWidgetProvider';
  static const monthProvider = '$_package.MonthWidgetProvider';
  static const snapshotKey = 'snapshot';

  /// 아이폰 앱과 위젯 확장이 데이터를 나눠 쓰는 App Group. Xcode의 Signing & Capabilities와 같은 값이어야 한다.
  static const appGroupId = 'group.com.sundo.myRoutine';

  /// WidgetKit 위젯의 kind 이름(Swift의 `kind`와 같아야 한다).
  static const iosWidgetKinds = ['RoutiningToday', 'RoutiningTodo'];

  static bool get _isIos => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  /// 홈 화면 위젯은 안드로이드와 아이폰에 있다. Windows는 앱의 미니 창이 같은 역할을 한다.
  static bool get supported => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || _isIos);

  /// 아이폰은 앱에서 위젯을 직접 추가할 수 없고, 앱을 열지 않고 체크하는 동작도 없다.
  static bool get isIos => _isIos;

  /// 앱이 시작할 때 한 번 호출한다. 아이폰에서만 App Group을 지정한다.
  static Future<void> configure() async {
    if (_isIos) await HomeWidget.setAppGroupId(appGroupId);
  }

  /// 지금 위젯에 보이는 투두의 순서.
  Future<List<String>> shownTodos() async {
    final raw = await HomeWidget.getWidgetData<String>(snapshotKey);
    if (raw == null) return const [];
    return [for (final t in (jsonDecode(raw) as Map)['todos'] as List? ?? const []) '${(t as Map)['id']}'];
  }

  /// [saved]는 저장을 마친 체크의 키와 누른 시각. 안드로이드 위젯이 저장을 기다리며 겹쳐 보이던 표시를 지운다.
  /// 그사이 다시 눌렀으면 시각이 달라지므로 남겨 둔다.
  Future<void> push(Map<String, dynamic> snapshot, {(String key, String at)? saved}) async {
    if (!supported) return;
    await HomeWidget.saveWidgetData<String>(snapshotKey, jsonEncode(snapshot));
    if (saved != null) {
      final pending = await HomeWidget.getWidgetData<String>(saved.$1);
      if (pending != null && pending.endsWith('|${saved.$2}')) await HomeWidget.saveWidgetData<String>(saved.$1, null);
    }
    if (_isIos) {
      for (final kind in iosWidgetKinds) {
        await HomeWidget.updateWidget(iOSName: kind);
      }
      return;
    }
    await HomeWidget.updateWidget(qualifiedAndroidName: todayProvider);
    await HomeWidget.updateWidget(qualifiedAndroidName: todoProvider);
    await HomeWidget.updateWidget(qualifiedAndroidName: weekProvider);
    await HomeWidget.updateWidget(qualifiedAndroidName: monthProvider);
  }

  Future<bool> get supportsPinning async =>
      supported && !_isIos && ((await HomeWidget.isRequestPinWidgetSupported()) ?? false);

  Future<void> requestPin(String qualifiedName) => HomeWidget.requestPinWidget(qualifiedAndroidName: qualifiedName);
}
