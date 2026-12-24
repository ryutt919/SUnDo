import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/notion_repository.dart';

/// "노션에서도 지울까요?"를 묻는다. 지우면 true, 남기면 false, 그만두면 null.
Future<bool?> askNotionTrash(
  BuildContext context,
  List<String> titles, {
  bool cancellable = true,
  bool fromCalendar = false,
}) {
  final names = titles.length > 3 ? '${titles.take(3).join(', ')} 외 ${titles.length - 3}개' : titles.join(', ');
  return showDialog<bool>(
    context: context,
    barrierDismissible: cancellable && !fromCalendar,
    builder: (c) => AlertDialog(
      title: const Text('노션에서도 지울까요?'),
      content: Text(
        '${fromCalendar ? '캘린더에서 지운 일정이에요: $names\n\n' : ''}'
        '지우면 노션 휴지통으로 옮겨져서 노션에서 되돌릴 수 있어요. '
        '남기면 노션 페이지는 그대로 두고 루티닝으로 다시 가져오지 않아요.',
      ),
      actions: [
        if (cancellable && !fromCalendar) TextButton(onPressed: () => Navigator.pop(c), child: const Text('취소')),
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('노션에는 남기기')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('노션에서도 지우기')),
      ],
    ),
  );
}

/// 투두를 지우기 전에 부른다. 노션과 이어진 투두가 있으면 어떻게 할지 묻고 적어 둔다.
/// 지우기를 그만두면 false.
Future<bool> confirmNotionDeletion(BuildContext context, Set<String> todoIds, {bool cancellable = true}) async {
  final notion = context.read<NotionRepository?>();
  final linked = notion == null ? const <String>{} : todoIds.where(notion.isLinked).toSet();
  if (linked.isEmpty) return true;
  final trash = await askNotionTrash(context, const [], cancellable: cancellable);
  if (trash == null && cancellable) return false;
  // 답하지 않고 닫혔으면 더 안전한 쪽(남기기)으로 처리한다.
  await notion!.decideDeletion(linked, trash: trash ?? false);
  return true;
}
