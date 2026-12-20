// 사용자 지정 파일 번호 규칙을 따른다.
// ignore_for_file: file_names

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_routine/ui/core/time_wheel.dart';

void main() {
  Future<TimeOfDay? Function()> open(WidgetTester tester, TimeOfDay initial) async {
    TimeOfDay? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await pickTime(context, initial: initial),
          child: const Text('열기'),
        ),
      ),
    ));
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    return () => result;
  }

  testWidgets('처음 값을 그대로 확인하면 같은 시각이다', (tester) async {
    final result = await open(tester, const TimeOfDay(hour: 21, minute: 7));
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(result(), const TimeOfDay(hour: 21, minute: 7));
  });

  testWidgets('휠을 끌거나 마우스 휠로 돌려 고른다', (tester) async {
    final result = await open(tester, const TimeOfDay(hour: 9, minute: 0));
    await tester.drag(find.byKey(const Key('hourWheel')), const Offset(0, -40), touchSlopY: 0);
    await tester.pumpAndSettle();
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(tester.getCenter(find.byKey(const Key('minuteWheel'))));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -100)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    expect(result(), const TimeOfDay(hour: 10, minute: 59));
  });

  testWidgets('취소하면 값이 없다', (tester) async {
    final result = await open(tester, const TimeOfDay(hour: 9, minute: 0));
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(result(), isNull);
  });
}
