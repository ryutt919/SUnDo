// 사용자 지정 파일 번호 규칙을 따른다.
// ignore_for_file: file_names

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:my_routine/app/desktop_window.dart';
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
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('routining/desktop'),
      (call) async {
        calls.add('${call.method}:${call.arguments}');
        return null;
      },
    );
    final desk = DesktopWindow();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: routine),
          ChangeNotifierProvider.value(value: journal),
          ChangeNotifierProvider.value(value: cloud),
          Provider.value(value: RoutineAnalyzer(routine, today: () => _today)),
        ],
        child: MaterialApp(home: MiniPanel(desk: desk)),
      ),
    );

    expect(find.text('물 마시기'), findsOneWidget);
    expect(find.text('보고서 쓰기'), findsOneWidget);
    expect(find.text('오늘 루틴 0/1'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);

    await tester.tap(find.text('물 마시기'));
    await tester.pumpAndSettle();
    expect(routine.isDone('h1', _today), isTrue);
    expect(find.text('오늘 루틴 1/1'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    await tester.tap(find.text('보고서 쓰기'));
    await tester.pumpAndSettle();
    expect(journal.todos.single.done, isTrue);

    // 아래 입력칸에서 오늘 투두를 바로 추가한다.
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), '우유 사기');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(journal.todos.map((t) => t.text), contains('우유 사기'));
    expect(journal.todos.firstWhere((t) => t.text == '우유 사기').date, _today);

    // Enter 뒤에도 포커스가 남아, 다시 누르지 않고 다음 투두를 이어서 쓴다.
    expect(tester.state<EditableTextState>(find.byType(EditableText)).widget.focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    tester.testTextInput.enterText('빵 사기');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(journal.todos.map((t) => t.text), contains('빵 사기'));

    // 고정 버튼과 전체 앱 버튼은 네이티브에 그대로 전한다.
    await tester.tap(find.byTooltip('항상 모든 창 아래에 두기: 켜짐'));
    await tester.tap(find.byTooltip('전체 앱 열기'));
    await tester.pump();
    expect(calls, containsAllInOrder(['activate:null', 'setBottom:false', 'setMode:full']));

    // 오른쪽 클릭 메뉴
    await tester.tap(find.text('오늘 루틴 1/1'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('Windows 시작 시 실행'), findsOneWidget);
    await tester.tap(find.text('위젯 숨기기'));
    await tester.pumpAndSettle();
    expect(calls.last, 'setMode:hidden');
    await tester.pumpWidget(const SizedBox()); // 자정 타이머 정리
  });
}
