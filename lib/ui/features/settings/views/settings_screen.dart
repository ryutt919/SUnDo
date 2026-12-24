import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/time_wheel.dart';
import '../../../../data/repositories/calendar_repository.dart';
import '../../../../data/services/home_widget_service.dart';
import '../../../../data/services/notification_service.dart';
import '../../../../domain/models/date_key.dart';
import '../../../core/widgets.dart';
import '../../home/views/modes_sheet.dart';
import '../view_models/settings_view_model.dart';
import 'cloud_sync_section.dart';
import 'notion_section.dart';

/// 시각을 고르는 알람 설정 줄. 값이 비어 있으면 꺼진 상태다.
class _AlarmTile extends StatelessWidget {
  const _AlarmTile({required this.title, required this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String subtitle;
  final String value;
  final Future<void> Function(String) onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text(title),
      subtitle: Text(value.isEmpty ? '꺼짐' : '$value  $subtitle'),
      trailing: value.isEmpty
          ? const Icon(Icons.schedule)
          : IconButton(icon: const Icon(Icons.close), onPressed: () => onChanged('')),
      onTap: () async {
        final p = value.split(':');
        final initial = p.length == 2 ? TimeOfDay(hour: int.parse(p[0]), minute: int.parse(p[1])) : TimeOfDay.now();
        final t = await pickTime(context, initial: initial);
        if (t != null) await onChanged('${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
      },
    );
  }
}

Future<void> _pickDayStart(BuildContext context, SettingsViewModel vm) async {
  final minutes = parseDayStart(vm.settings.dayStart);
  final t = await pickTime(context, initial: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60), maxHour: 12);
  if (t == null) return;
  if (t.hour * 60 + t.minute > 12 * 60) {
    if (context.mounted) showToast(context, '하루 시작 시각은 00:00부터 12:00 사이로 골라 주세요');
    return;
  }
  await vm.setDayStart('${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<SettingsViewModel>();
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('설정', style: TextStyle(fontWeight: FontWeight.w900))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                const SectionTitle('화면'),
                ListTile(
                  title: const Text('화면 테마'),
                  trailing: DropdownButton<String>(
                    value: vm.settings.theme,
                    underline: const SizedBox.shrink(),
                    items: const [
                      DropdownMenuItem(value: 'auto', child: Text('시스템')),
                      DropdownMenuItem(value: 'light', child: Text('라이트')),
                      DropdownMenuItem(value: 'dark', child: Text('다크')),
                    ],
                    onChanged: (v) => v == null ? null : vm.setTheme(v),
                  ),
                ),
                SwitchListTile(
                  title: const Text('완료 항목을 아래로'),
                  subtitle: const Text('체크하면 목록 맨 아래로 내려가요'),
                  value: vm.settings.doneToBottom,
                  onChanged: vm.setDoneToBottom,
                ),
                ListTile(
                  title: const Text('하루 시작 시각'),
                  subtitle: Text('${vm.settings.dayStart.isEmpty ? '00:00' : vm.settings.dayStart}에 오늘의 루틴이 새로 시작돼요. 낮 12시까지 고를 수 있어요'),
                  trailing: const Icon(Icons.restart_alt),
                  onTap: () => _pickDayStart(context, vm),
                ),
                ListTile(
                  title: const Text('루틴 모드'),
                  subtitle: Text('${vm.modeCount}개. 홈 상단에서도 바로 바꿀 수 있어요'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => showModesSheet(context),
                ),
                // 알람은 폰과 PC 모두, 홈 화면 위젯과 기기 캘린더는 폰(안드로이드, 아이폰)에서만 쓴다
                if (NotificationService.supported) ...[
                SectionTitle(HomeWidgetService.supported ? '알림과 위젯' : '알림'),
                if (defaultTargetPlatform == TargetPlatform.windows)
                  const ListTile(subtitle: Text('PC 알림은 루티닝이 켜져 있을 때(트레이 포함) 울려요')),
                ListTile(
                  title: const Text('루틴 알람'),
                  subtitle: Text(vm.notificationsOn ? '알림이 켜져 있어요' : '알림 권한이 꺼져 있어요'),
                  trailing: vm.notificationsOn
                      ? TextButton(onPressed: vm.sendTestNotification, child: const Text('테스트'))
                      : FilledButton.tonal(
                          onPressed: () async {
                            final ok = await vm.requestNotifications();
                            if (context.mounted) showToast(context, ok ? '알림을 허용했어요' : '알림이 허용되지 않았어요. 앱 설정에서 켤 수 있어요');
                          },
                          child: const Text('허용하기'),
                        ),
                ),
                SwitchListTile(
                  title: const Text('투두 시각 알림'),
                  subtitle: const Text('시각을 정한 투두를 그 시각에 알려 줘요'),
                  value: vm.settings.todoAlarm,
                  onChanged: vm.setTodoAlarm,
                ),
                _AlarmTile(
                  title: '아침 알람',
                  subtitle: '오늘의 루틴을 알려 줘요',
                  value: vm.settings.morningAlarm,
                  onChanged: vm.setMorningAlarm,
                ),
                _AlarmTile(
                  title: '저녁 알람',
                  subtitle: '루틴 확인과 회고를 권해요',
                  value: vm.settings.eveningAlarm,
                  onChanged: vm.setEveningAlarm,
                ),
                ],
                if (HomeWidgetService.supported) ...[
                ListTile(
                  title: const Text('홈 화면 위젯 추가'),
                  subtitle: const Text('오늘의 루틴과 투두(체크 가능), 주간, 월간 신호등 위젯이 있어요'),
                  trailing: const Icon(Icons.widgets_outlined),
                  onTap: () => _widgetSheet(context, vm),
                ),
                const SectionTitle('캘린더'),
                ListTile(
                  title: const Text('투두를 캘린더에 연동'),
                  subtitle: Text(vm.calendarOn
                      ? '${vm.calendarName}과 연동 중 (${vm.calendarLinked}개)'
                      : '투두를 기기 캘린더 일정과 양방향으로 맞춰요. 구글/삼성 캘린더 계정과 동기화돼요'),
                  trailing: Switch(value: vm.calendarOn, onChanged: vm.calendarSyncing ? null : (v) => _toggleCalendar(context, vm, v)),
                  onTap: vm.calendarSyncing ? null : () => _toggleCalendar(context, vm, !vm.calendarOn),
                ),
                if (vm.calendarOn) ...[
                  SwitchListTile(
                    title: const Text('캘린더에서 바꾼 내용을 투두에 반영'),
                    subtitle: const Text('제목, 날짜, 시간, 완료 표시(제목 앞 ✔), 일정 삭제가 투두에도 적용돼요. 일정을 지우면 투두도 지워져요'),
                    value: vm.calendarPull,
                    onChanged: vm.calendarSyncing ? null : vm.setCalendarPull,
                  ),
                  SwitchListTile(
                    title: const Text('캘린더의 새 일정을 투두로 가져오기'),
                    subtitle: const Text('오늘부터 60일 안의 반복되지 않는 일정을 시간까지 투두로 자동으로 만들어요(앱을 켜 두면 10분마다 확인). 읽기 전용 일정의 날짜와 시간은 원본에서 바꿔 주세요'),
                    value: vm.calendarImport,
                    onChanged: vm.calendarSyncing ? null : vm.setCalendarImport,
                  ),
                  if (vm.calendarImport)
                    ListTile(
                      title: const Text('가져올 캘린더'),
                      subtitle: Text(vm.calendarImportIds == null
                          ? '기본: 쓰기 가능한 모든 캘린더 (공휴일 같은 읽기 전용은 제외)'
                          : '${vm.calendarImportIds!.length}개 캘린더에서 가져와요'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: vm.calendarSyncing ? null : () => _pickImportCalendars(context, vm),
                    ),
                  ListTile(
                    title: Text(vm.calendarSyncing ? '동기화 중' : '지금 동기화'),
                    subtitle: Text(vm.calendarSyncDescription),
                    trailing: vm.calendarSyncing
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.sync),
                    onTap: vm.calendarSyncing ? null : () async {
                      final result = await vm.syncCalendarNow();
                      if (context.mounted) showToast(context, vm.calendarSyncMessage(result));
                    },
                  ),
                  ListTile(
                    title: const Text('캘린더에서 루티닝 일정 모두 지우기'),
                    subtitle: const Text('연동은 유지돼요. 다음 동기화 때 다시 만들어져요'),
                    trailing: const Icon(Icons.delete_sweep_outlined),
                    onTap: vm.calendarSyncing ? null : () async {
                      if (!await confirmDialog(context, '루티닝이 만든 캘린더 일정을 모두 지울까요?', ok: '지우기')) return;
                      await vm.removeCalendarEvents();
                      if (context.mounted) showToast(context, '지웠어요');
                    },
                  ),
                ],
                ],
                const CloudSyncSection(),
                const NotionSection(),
                const SectionTitle('데이터'),
                ListTile(
                  title: const Text('백업 내보내기'),
                  subtitle: const Text('JSON 파일로 공유/저장'),
                  trailing: const Icon(Icons.ios_share),
                  onTap: () async {
                    try {
                      await vm.exportBackup();
                    } on Exception catch (e) {
                      if (context.mounted) showToast(context, '내보내지 못했어요: $e');
                    }
                  },
                ),
                ListTile(
                  title: const Text('백업 불러오기'),
                  subtitle: const Text('웹앱 백업 파일도 불러올 수 있어요. 현재 데이터를 덮어써요'),
                  trailing: const Icon(Icons.file_open_outlined),
                  onTap: () async {
                    if (!await confirmDialog(context, '현재 데이터를 선택한 백업으로 덮어쓸까요?', ok: '불러오기')) return;
                    try {
                      final ok = await vm.importBackup();
                      if (context.mounted && ok) showToast(context, '불러왔어요');
                    } on FormatException catch (e) {
                      if (context.mounted) showToast(context, e.message);
                    }
                  },
                ),
                ListTile(
                  title: const Text('보관된 루틴'),
                  subtitle: Text('${vm.archived.length}개'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _archivedSheet(context),
                ),
                ListTile(
                  title: Text('모든 데이터 지우기', style: TextStyle(color: cs.error)),
                  onTap: () async {
                    if (await confirmDialog(context, '모든 루틴, 기록, 회고가 삭제돼요. 계속할까요?', ok: '지우기') &&
                        context.mounted &&
                        await confirmDialog(context, '정말 지울까요? 되돌릴 수 없어요.', ok: '지우기')) {
                      await vm.wipe();
                      if (context.mounted) showToast(context, '초기화했어요');
                    }
                  },
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('데이터는 이 기기에 저장돼요. 기기 간 동기화에 로그인했을 때만 서버에 올라가요.',
                      style: TextStyle(fontSize: 12, color: cs.outline)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _toggleCalendar(BuildContext context, SettingsViewModel vm, bool on) async {
    if (!on) {
      await vm.disableCalendar();
      return;
    }
    final choices = await vm.loadCalendarChoices();
    if (!context.mounted) return;
    if (choices == null) {
      showToast(context, '캘린더 권한이 필요해요. 앱 설정에서 허용해 주세요');
      return;
    }
    if (choices.isEmpty) {
      showToast(context, '쓸 수 있는 캘린더가 없어요. 캘린더 앱에서 계정을 먼저 추가해 주세요');
      return;
    }
    final picked = await showModalBottomSheet<CalendarChoice>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('어느 캘린더에 만들까요?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            ),
            for (final ch in choices)
              ListTile(
                leading: const Icon(Icons.calendar_month),
                title: Text(ch.name),
                subtitle: ch.account.isEmpty ? null : Text(ch.account),
                trailing: ch.isPrimary ? const Text('기본') : null,
                onTap: () => Navigator.pop(c, ch),
              ),
          ],
        ),
      ),
    );
    if (picked != null) await vm.enableCalendar(picked);
  }

  /// 새 일정을 투두로 가져올 캘린더를 여러 개 고른다.
  Future<void> _pickImportCalendars(BuildContext context, SettingsViewModel vm) async {
    final choices = await vm.loadImportChoices();
    if (!context.mounted) return;
    if (choices.isEmpty) {
      showToast(context, '캘린더를 찾지 못했어요. 권한을 확인해 주세요');
      return;
    }
    final defaults = {for (final c in choices) if (!c.readOnly) c.id};
    final selected = <String>{...(vm.calendarImportIds ?? defaults)};
    // 결과: 고른 ID들(저장), 빈 값 객체는 사용하지 않고 별도 신호로 기본값 복원을 알린다
    final result = await showDialog<_ImportPick>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('어느 캘린더에서 가져올까요?'),
          content: SizedBox(
            width: 320,
            child: ListView(shrinkWrap: true, children: [
              for (final c in choices)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: selected.contains(c.id),
                  onChanged: (v) => setState(() => v == true ? selected.add(c.id) : selected.remove(c.id)),
                  title: Text(c.name),
                  subtitle: Text([if (c.account.isNotEmpty) c.account, if (c.readOnly) '읽기 전용'].join('  ')),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, const _ImportPick.defaults()), child: const Text('기본값')),
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('취소')),
            TextButton(onPressed: () => Navigator.pop(dialogContext, _ImportPick(selected)), child: const Text('확인')),
          ],
        ),
      ),
    );
    if (result == null) return;
    await vm.setCalendarImportIds(result.ids);
    if (context.mounted) showToast(context, '가져올 캘린더를 바꿨어요');
  }

  void _widgetSheet(BuildContext context, SettingsViewModel vm) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: FutureBuilder<bool>(
          future: vm.canPinWidget,
          builder: (_, snap) {
            final canPin = snap.data ?? false;
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('홈 화면 위젯', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                Text(HomeWidgetService.isIos
                    ? '홈 화면 빈 곳을 길게 누르고 왼쪽 위 "편집" > "위젯 추가"에서 "루티닝"을 고르세요.\n'
                        '중간과 큰 크기가 있고, 위젯을 누르면 앱이 열려요.'
                    : '홈 화면 빈 곳을 길게 눌러 "위젯"에서 "루티닝"을 고르거나, 아래 버튼으로 바로 추가하세요.\n'
                        '오늘의 루틴 위젯은 이모지 칸을 눌러 앱을 열지 않고 체크할 수 있어요.'),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: canPin ? () { vm.pinTodayWidget(); Navigator.pop(sheetContext); } : null,
                  icon: const Icon(Icons.checklist),
                  label: const Text('오늘의 루틴 위젯 추가'),
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: canPin ? () { vm.pinTodoWidget(); Navigator.pop(sheetContext); } : null,
                  icon: const Icon(Icons.task_alt),
                  label: const Text('투두 위젯 추가'),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: canPin ? () { vm.pinWeekWidget(); Navigator.pop(sheetContext); } : null,
                  icon: const Icon(Icons.traffic),
                  label: const Text('주간 신호등 위젯 추가'),
                ),
                const SizedBox(height: 8),
                FilledButton.tonalIcon(
                  onPressed: canPin ? () { vm.pinMonthWidget(); Navigator.pop(sheetContext); } : null,
                  icon: const Icon(Icons.calendar_month),
                  label: const Text('월간 신호등 위젯 추가'),
                ),
                if (!canPin)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('이 런처는 바로 추가를 지원하지 않아요. 홈 화면을 길게 눌러 위젯 목록에서 추가해 주세요.'),
                  ),
              ]),
            );
          },
        ),
      ),
    );
  }

  void _archivedSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ChangeNotifierProvider.value(
        value: context.read<SettingsViewModel>(),
        child: Consumer<SettingsViewModel>(
          builder: (c, vm, _) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('보관된 루틴', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                if (vm.archived.isEmpty) const EmptyHint('보관된 루틴이 없어요.'),
                for (final h in vm.archived)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${h.emoji} ${h.name}'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      TextButton(onPressed: () => vm.restore(h.id), child: const Text('복원')),
                      TextButton(
                        onPressed: () async {
                          if (await confirmDialog(c, '기록까지 영구 삭제할까요?', ok: '삭제')) await vm.purge(h.id);
                        },
                        child: const Text('영구 삭제'),
                      ),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// 가져올 캘린더 선택 결과. [ids]가 null이면 기본값으로 되돌린다.
class _ImportPick {
  const _ImportPick(Set<String> this.ids);
  const _ImportPick.defaults() : ids = null;
  final Set<String>? ids;
}
