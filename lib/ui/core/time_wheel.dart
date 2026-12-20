import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 앱의 모든 시간 선택창: 시와 분을 굴려 고르는 24시간 휠.
/// [maxHour]를 주면 0시부터 그 시까지만 보인다. 취소하면 null.
Future<TimeOfDay?> pickTime(BuildContext context, {required TimeOfDay initial, int maxHour = 23}) =>
    showDialog<TimeOfDay>(context: context, builder: (_) => _TimeWheelDialog(initial: initial, maxHour: maxHour));

class _TimeWheelDialog extends StatefulWidget {
  const _TimeWheelDialog({required this.initial, required this.maxHour});
  final TimeOfDay initial;
  final int maxHour;

  @override
  State<_TimeWheelDialog> createState() => _TimeWheelDialogState();
}

class _TimeWheelDialogState extends State<_TimeWheelDialog> {
  late int _hour = widget.initial.hour.clamp(0, widget.maxHour);
  late int _minute = widget.initial.minute;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('시간 선택'),
      content: SizedBox(
        width: 240,
        height: 200,
        child: Row(
          children: [
            Expanded(
              child: _Wheel(key: const Key('hourWheel'), count: widget.maxHour + 1, initial: _hour, onChanged: (v) => _hour = v),
            ),
            Text(':', style: Theme.of(context).textTheme.headlineSmall),
            Expanded(
              child: _Wheel(key: const Key('minuteWheel'), count: 60, initial: _minute, onChanged: (v) => _minute = v),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          onPressed: () => Navigator.pop(context, TimeOfDay(hour: _hour, minute: _minute)),
          child: const Text('확인'),
        ),
      ],
    );
  }
}

class _Wheel extends StatefulWidget {
  const _Wheel({super.key, required this.count, required this.initial, required this.onChanged});
  final int count;
  final int initial;
  final ValueChanged<int> onChanged;

  @override
  State<_Wheel> createState() => _WheelState();
}

class _WheelState extends State<_Wheel> {
  late final _controller = FixedExtentScrollController(initialItem: widget.initial);
  late int _target = widget.initial;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// PC 마우스 휠은 한 번에 여러 칸을 건너뛰므로, 한 번 굴릴 때 한 칸씩만 옮긴다.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _target += event.scrollDelta.dy > 0 ? 1 : -1;
      _controller.animateToItem(_target, duration: const Duration(milliseconds: 120), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    // PC에서도 마우스로 끌어 굴릴 수 있게 한다.
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet(), scrollbars: false),
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (_) {
          _target = _controller.selectedItem;
          return false;
        },
        child: CupertinoPicker(
          scrollController: _controller,
          itemExtent: 40,
          looping: true,
          onSelectedItemChanged: (i) => widget.onChanged(i % widget.count),
          children: [
            for (var i = 0; i < widget.count; i++)
              Listener(
                behavior: HitTestBehavior.opaque,
                onPointerSignal: _onPointerSignal,
                child: Center(
                  child: Text(i.toString().padLeft(2, '0'), style: TextStyle(fontSize: 22, color: Theme.of(context).colorScheme.onSurface)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
