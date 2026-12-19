// 사용자 지정 파일 번호 규칙을 따른다.
// ignore_for_file: file_names

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_routine/data/repositories/cloud_sync_repository.dart';
import 'package:my_routine/data/repositories/journal_repository.dart';
import 'package:my_routine/data/services/cloud_backend.dart';
import 'package:my_routine/data/services/storage_service.dart';
import 'package:my_routine/domain/use_cases/routine_analyzer.dart';
import 'package:my_routine/ui/features/desktop/mini_panel.dart';
import 'package:provider/provider.dart';

import '../test_helpers.dart';

const _today = '2026-10-14';

class _SignedOut implements CloudBackend {
  @override
  String? get email => null;
  @override
  Stream<void> get authChanges => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('미니 창에서 오늘 루틴과 투두를 체크한다', (tester) async {
    final routine = await emptyRoutine();
    await routine.addHabit(habit('h1', name: '물 마시기'));
    final store = await StorageService.create();
    final journal = JournalRepository(store);
    await journal.load();
    await journal.addTodo('보고서 쓰기', _today);
    final cloud = CloudSyncRepository(store, _SignedOut(), onRemoteApplied: () async {});
    var pins = 0;
    var full = 0;

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: routine),
        ChangeNotifierProvider.value(value: journal),
        ChangeNotifierProvider.value(value: cloud),
        Provider.value(value: RoutineAnalyzer(routine, today: () => _today)),
      ],
      child: MaterialApp(
        home: MiniPanel(pinned: true, onTogglePin: () => pins++, onOpenFull: () => full++),
      ),
    ));

    expect(find.text('물 마시기'), findsOneWidget);
    expect(find.text('보고서 쓰기'), findsOneWidget);
    expect(find.text('오늘 0%  ·  0/1'), findsOneWidget);

    await tester.tap(find.text('물 마시기'));
    await tester.pumpAndSettle();
    expect(routine.isDone('h1', _today), isTrue);
    expect(find.text('오늘 100%  ·  1/1'), findsOneWidget);

    await tester.tap(find.text('보고서 쓰기'));
    await tester.pumpAndSettle();
    expect(journal.todos.single.done, isTrue);

    await tester.tap(find.byTooltip('항상 위 끄기'));
    await tester.tap(find.byTooltip('전체 앱 열기'));
    expect((pins, full), (1, 1));
    await tester.pumpWidget(const SizedBox()); // 1분 타이머 정리
  });
}
