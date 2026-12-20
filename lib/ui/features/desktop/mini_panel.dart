import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../app/desktop_window.dart';
import '../../../data/repositories/cloud_sync_repository.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/routine_repository.dart';
import '../../../domain/models/date_key.dart';
import '../../../domain/use_cases/routine_analyzer.dart';
import '../../../domain/use_cases/widget_snapshot_use_case.dart';
import '../../core/app_theme.dart';

const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

/// PC 바탕화면 위젯과 트레이 팝업: 안드로이드 "오늘의 루틴"과 "투두" 위젯과 같은 내용을 보여 주고 바로 체크한다.
/// 같은 스냅샷(WidgetSnapshotUseCase)을 쓰므로 폰 위젯과 보이는 항목이 같다.
///  - 머리 부분을 끌면 창이 옮겨지고, 오른쪽 아래 손잡이로 크기를 바꾼다.
///  - 오른쪽 클릭이나 ⋮ 버튼으로 메뉴(바탕화면 고정, 시작 시 실행, 전체 앱, 숨기기, 종료)를 연다.
///  - 아래 입력칸에서 오늘 투두를 바로 추가한다.
/// 게임 등에 부담이 없게, 애니메이션이나 주기적인 다시 그리기를 두지 않는다(날짜가 넘어갈 때 한 번만 다시 그린다).
class MiniPanel extends StatefulWidget {
  const MiniPanel({super.key, required this.desk});

  final DesktopWindow desk;

  @override
  State<MiniPanel> createState() => _MiniPanelState();
}

class _MiniPanelState extends State<MiniPanel> {
  Timer? _midnight;
  int _scheduledStart = 0;
  final _input = TextEditingController();

  @override
  void initState() {
    super.initState();
    _scheduleMidnight();
  }

  /// 켜 둔 채 하루 시작 시각을 넘기면 오늘 목록이 바뀌어야 하므로, 그때만 한 번 다시 그린다.
  void _scheduleMidnight() {
    _midnight?.cancel();
    _scheduledStart = dayStartMinutes;
    final now = DateTime.now();
    _midnight = Timer(nextDayStart(now).difference(now) + const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {});
      _scheduleMidnight();
    });
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _addTodo(JournalRepository journal, String today) async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    _input.clear();
    await journal.addTodo(text, today);
  }

  Future<void> _showMenu(BuildContext context, Offset at) async {
    final desk = widget.desk;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(Rect.fromLTWH(at.dx, at.dy, 0, 0), Offset.zero & overlay.size),
      items: [
        CheckedPopupMenuItem(value: 'bottom', checked: desk.bottom, child: const Text('항상 모든 창 아래에 두기')),
        CheckedPopupMenuItem(value: 'autostart', checked: desk.autostart, child: const Text('Windows 시작 시 실행')),
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'full', child: Text('전체 앱 열기')),
        const PopupMenuItem(value: 'hide', child: Text('위젯 숨기기')),
        const PopupMenuItem(value: 'quit', child: Text('종료')),
      ],
    );
    switch (choice) {
      case 'bottom':
        desk.setBottom(!desk.bottom);
      case 'autostart':
        desk.setAutostart(!desk.autostart);
      case 'full':
        desk.setMode(DesktopMode.full);
      case 'hide':
        desk.setWidgetVisible(false);
      case 'quit':
        desk.quit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final desk = widget.desk;
    final popup = desk.mode == DesktopMode.popup;
    final routine = context.watch<RoutineRepository>();
    final journal = context.watch<JournalRepository>();
    final cloud = context.watch<CloudSyncRepository>();
    final analyzer = context.read<RoutineAnalyzer>();
    final snap = WidgetSnapshotUseCase(routine, analyzer, journal: journal).build();
    final rows = (snap['rows'] as List).cast<Map<String, dynamic>>();
    final todos = (snap['todos'] as List).cast<Map<String, dynamic>>();
    final light = TrafficLight.values.byName(snap['light'] as String);
    final today = snap['date'] as String;
    final pct = (snap['pct'] as num).toInt();
    if (_scheduledStart != dayStartMinutes) _scheduleMidnight();
    final now = logicalNow();
    final hint = Theme.of(context).hintColor;
    final sync = cloud.signedIn ? (cloud.lastError == null ? '동기화됨' : '동기화 실패') : '동기화 꺼짐';

    return CallbackShortcuts(
      bindings: {if (popup) const SingleActivator(LogicalKeyboardKey.escape): desk.togglePopup},
      child: Focus(
        autofocus: popup,
        child: Scaffold(
          body: GestureDetector(
            onSecondaryTapUp: (d) => _showMenu(context, d.globalPosition),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: popup ? null : (_) => desk.startDrag(),
                  child: MouseRegion(
                    cursor: popup ? MouseCursor.defer : SystemMouseCursors.move,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 4, 8),
                      child: Row(
                        children: [
                          _Ring(pct: pct, color: AppColors.forLight(light)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${now.month}월 ${now.day}일 ${_weekdays[now.weekday - 1]}요일',
                                  style: TextStyle(fontSize: 12, color: hint),
                                ),
                                Text(
                                  '오늘 루틴 ${snap['done']}/${snap['due']}',
                                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
                                ),
                                Tooltip(
                                  message: cloud.signedIn ? '' : '전체 앱 > 설정에서 로그인하면 기기 간 동기화가 켜져요',
                                  child: Text(sync, style: TextStyle(fontSize: 12, color: hint)),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: desk.bottom ? '항상 모든 창 아래에 두기: 켜짐' : '항상 모든 창 아래에 두기: 꺼짐',
                            isSelected: desk.bottom,
                            icon: const Icon(Icons.push_pin_outlined, size: 20),
                            selectedIcon: const Icon(Icons.push_pin, size: 20),
                            onPressed: () => desk.setBottom(!desk.bottom),
                          ),
                          Builder(
                            builder: (btn) => IconButton(
                              tooltip: '메뉴',
                              icon: const Icon(Icons.more_vert, size: 20),
                              onPressed: () {
                                final box = btn.findRenderObject()! as RenderBox;
                                _showMenu(context, box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
                    children: [
                      const _Header('루틴'),
                      if (rows.isEmpty) const _Empty('오늘 할 루틴이 없어요'),
                      for (final r in rows) _Row(row: r, onTap: () => routine.toggle(r['id'] as String, today)),
                      _Header('투두 ${snap['todoDone']}/${snap['todoTotal']}'),
                      if (todos.isEmpty) const _Empty('남은 투두가 없어요'),
                      for (final t in todos)
                        _Row(
                          row: t,
                          onTap: () {
                            final todo = journal.todos.where((x) => x.id == t['id']).firstOrNull;
                            if (todo != null) journal.updateTodo(todo.copyWith(done: !todo.done));
                          },
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 4, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _input,
                          onTap: desk.activate,
                          // 기본 동작은 Enter에서 포커스를 푼다. 비워 두어 다음 투두를 이어서 쓰게 한다.
                          onEditingComplete: () {},
                          onSubmitted: (_) => _addTodo(journal, today),
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            isDense: true,
                            hintText: '오늘 투두 추가 (Enter)',
                            prefixIcon: Icon(Icons.add, size: 18),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '전체 앱 열기',
                        icon: const Icon(Icons.open_in_full, size: 18),
                        onPressed: () => desk.setMode(DesktopMode.full),
                      ),
                      if (!popup)
                        Tooltip(
                          message: '끌어서 크기 바꾸기',
                          child: GestureDetector(
                            onPanStart: (_) => desk.startResize(),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.resizeDownRight,
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(Icons.south_east, size: 16, color: hint),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.pct, required this.color});
  final int pct;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 46,
    height: 46,
    child: Stack(
      fit: StackFit.expand,
      children: [
        CircularProgressIndicator(
          value: pct / 100,
          strokeWidth: 5,
          color: color,
          backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
        Center(
          child: Text('$pct%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
        ),
      ],
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(10, 10, 10, 2),
    child: Text(
      text,
      style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).hintColor),
    ),
  );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(10),
    child: Text(text, style: TextStyle(color: Theme.of(context).hintColor)),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.row, required this.onTap});
  final Map<String, dynamic> row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final done = row['done'] as bool;
    final time = row['time'] as String;
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      leading: Text(row['emoji'] as String, style: const TextStyle(fontSize: 18)),
      title: Text(
        row['name'] as String,
        style: TextStyle(
          decoration: done ? TextDecoration.lineThrough : null,
          color: done ? Theme.of(context).hintColor : null,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: time.isEmpty ? null : Text(time),
      trailing: Checkbox(value: done, onChanged: (_) => onTap()),
      onTap: onTap,
    );
  }
}
