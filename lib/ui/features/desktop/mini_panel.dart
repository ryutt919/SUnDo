import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/repositories/cloud_sync_repository.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/routine_repository.dart';
import '../../../domain/use_cases/routine_analyzer.dart';
import '../../../domain/use_cases/widget_snapshot_use_case.dart';
import '../../core/app_theme.dart';

/// PC용 미니 창: 안드로이드 "오늘의 루틴"과 "투두" 위젯과 같은 내용을 한 화면에 보여 주고 바로 체크한다.
/// 같은 스냅샷(WidgetSnapshotUseCase)을 쓰므로 폰 위젯과 보이는 항목이 같다.
class MiniPanel extends StatefulWidget {
  const MiniPanel({super.key, required this.onOpenFull, required this.pinned, required this.onTogglePin});

  final VoidCallback onOpenFull;
  final bool pinned;
  final VoidCallback onTogglePin;

  @override
  State<MiniPanel> createState() => _MiniPanelState();
}

class _MiniPanelState extends State<MiniPanel> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // 켜 둔 채 자정을 넘기면 오늘 목록이 바뀌어야 하므로 1분마다 다시 그린다.
    _tick = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final routine = context.watch<RoutineRepository>();
    final journal = context.watch<JournalRepository>();
    final cloud = context.watch<CloudSyncRepository>();
    final analyzer = context.read<RoutineAnalyzer>();
    final snap = WidgetSnapshotUseCase(routine, analyzer, journal: journal).build();
    final rows = (snap['rows'] as List).cast<Map<String, dynamic>>();
    final todos = (snap['todos'] as List).cast<Map<String, dynamic>>();
    final light = TrafficLight.values.byName(snap['light'] as String);
    final today = snap['date'] as String;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
              child: Row(
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(color: AppColors.forLight(light), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('오늘 ${snap['pct']}%  ·  ${snap['done']}/${snap['due']}',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                  ),
                  Tooltip(
                    message: cloud.signedIn
                        ? (cloud.lastError == null ? '동기화됨' : '동기화 실패')
                        : '동기화 꺼짐 (전체 앱 > 설정에서 로그인)',
                    child: Icon(
                      cloud.signedIn ? (cloud.lastError == null ? Icons.cloud_done : Icons.cloud_off) : Icons.cloud_outlined,
                      size: 18,
                    ),
                  ),
                  IconButton(
                    tooltip: widget.pinned ? '항상 위 끄기' : '항상 위에 두기',
                    icon: Icon(widget.pinned ? Icons.push_pin : Icons.push_pin_outlined, size: 20),
                    onPressed: widget.onTogglePin,
                  ),
                  IconButton(
                    tooltip: '전체 앱 열기',
                    icon: const Icon(Icons.open_in_full, size: 20),
                    onPressed: widget.onOpenFull,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                children: [
                  const _Header('루틴'),
                  if (rows.isEmpty) const _Empty('오늘 할 루틴이 없어요'),
                  for (final r in rows)
                    _Row(row: r, onTap: () => routine.toggle(r['id'] as String, today)),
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
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.w800, color: Theme.of(context).hintColor)),
      );
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.all(8), child: Text(text, style: TextStyle(color: Theme.of(context).hintColor)));
}

class _Row extends StatelessWidget {
  const _Row({required this.row, required this.onTap});
  final Map<String, dynamic> row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final done = row['done'] as bool;
    final time = row['time'] as String;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: ListTile(
        dense: true,
        leading: Text(row['emoji'] as String, style: const TextStyle(fontSize: 20)),
        title: Text(
          row['name'] as String,
          style: TextStyle(decoration: done ? TextDecoration.lineThrough : null, fontWeight: FontWeight.w600),
        ),
        subtitle: time.isEmpty ? null : Text(time),
        trailing: Checkbox(value: done, onChanged: (_) => onTap()),
        onTap: onTap,
      ),
    );
  }
}
