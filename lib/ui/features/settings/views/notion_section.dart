import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../data/repositories/cloud_sync_repository.dart';
import '../../../../data/repositories/notion_repository.dart';
import '../../../../data/services/notion_api.dart';
import '../../../../domain/models/notion_models.dart';
import '../../../core/widgets.dart';
import 'login_dialog.dart';

/// 설정의 "노션 할 일": 노션 로그인, 표 연결, 속성 선택, 동기화 상태.
class NotionSection extends StatefulWidget {
  const NotionSection({super.key});

  @override
  State<NotionSection> createState() => _NotionSectionState();
}

class _NotionSectionState extends State<NotionSection> {
  String? _checkedFor; // 연결을 확인한 계정
  bool _working = false;

  @override
  Widget build(BuildContext context) {
    final notion = context.watch<NotionRepository?>();
    final email = context.watch<CloudSyncRepository>().email;
    if (notion == null) return const SizedBox.shrink();
    if (email == null) {
      _checkedFor = null;
    } else if (_checkedFor != email) {
      _checkedFor = email;
      scheduleMicrotask(notion.checkConnection);
    }
    if (notion.needsTable) {
      notion.needsTable = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _connectTable(notion);
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('노션 할 일'),
        ..._tiles(context, notion, signedIn: email != null),
        if (_working) const LinearProgressIndicator(),
      ],
    );
  }

  List<Widget> _tiles(BuildContext context, NotionRepository notion, {required bool signedIn}) {
    if (!signedIn) {
      return [
        ListTile(
          title: const Text('노션 연결하기'),
          subtitle: const Text('노션의 할 일과 투두를 서로 맞춰요. 루티닝 로그인부터 이어서 진행해요'),
          trailing: const Icon(Icons.login),
          onTap: _working ? null : () => _signInFirst(notion),
        ),
      ];
    }
    final config = notion.config;
    final error = notion.lastError;
    final cs = Theme.of(context).colorScheme;
    if (notion.connected != true && (config == null || notion.connected == false)) {
      return [
        ListTile(
          title: Text(config == null ? '노션 연결하기' : '노션 다시 연결'),
          subtitle: Text(
            notion.waitingForLogin
                ? '브라우저에서 노션 로그인을 마쳐 주세요. 창을 닫았으면 눌러서 다시 열기. 노션에 시간 초과가 뜨면 팝업 차단 확장 프로그램을 잠시 꺼 주세요'
                : error ?? '노션에서 허용만 누르면 할 일과 투두를 서로 맞춰요',
            style: error == null ? null : TextStyle(color: cs.error),
          ),
          trailing: const Icon(Icons.login),
          onTap: _working ? null : () => _try(notion.login),
        ),
      ];
    }
    return [
      if (config == null)
        ListTile(
          title: const Text('할 일 표 고르기'),
          subtitle: Text(error ?? '새 표를 만들거나 쓰던 표를 골라요'),
          trailing: const Icon(Icons.add_link),
          onTap: _working ? null : () => _connectTable(notion),
        )
      else ...[
        ListTile(
          title: Text(config.title),
          subtitle: Text(_status(notion), style: error == null ? null : TextStyle(color: cs.error)),
          trailing: notion.busy
              ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.sync),
          onTap: notion.busy ? null : notion.sync,
        ),
        ListTile(
          title: const Text('속성과 필터'),
          subtitle: Text(config.filter == null ? '표의 모든 할 일을 맞춰요' : '${config.filter!.label}인 것만 맞춰요'),
          trailing: const Icon(Icons.tune),
          onTap: _working ? null : () => _try(() async => _setUp(notion, await notion.table(config.tableId))),
        ),
        ListTile(
          title: const Text('다른 표 연결'),
          subtitle: const Text('지금까지 맞춘 투두와 노션 페이지는 양쪽에 그대로 남아요'),
          trailing: const Icon(Icons.swap_horiz),
          onTap: _working ? null : () => _connectTable(notion),
        ),
      ],
      ListTile(
        title: const Text('노션 연결 해제'),
        subtitle: notion.workspace.isEmpty ? null : Text('연결한 워크스페이스: ${notion.workspace}'),
        trailing: const Icon(Icons.link_off),
        onTap: _working
            ? null
            : () async {
                if (!await confirmDialog(context, '노션 연결을 해제할까요? 투두와 노션 페이지는 양쪽에 그대로 남아요.', ok: '해제')) return;
                await _try(notion.logout);
              },
      ),
    ];
  }

  static String _status(NotionRepository n) {
    if (n.lastError != null) return '${n.lastError}. 눌러서 다시 시도';
    final t = n.lastSyncedAt;
    if (t == null) return '맞추는 중';
    String two(int v) => v.toString().padLeft(2, '0');
    return '마지막 동기화 ${two(t.hour)}:${two(t.minute)}. 눌러서 지금 맞추기';
  }

  Future<void> _try(Future<void> Function() work) async {
    setState(() => _working = true);
    try {
      await work();
    } on NotionException catch (e) {
      if (mounted) showToast(context, e.message);
    } on Exception catch (e) {
      debugPrint('노션 설정 실패: $e');
      if (mounted) showToast(context, '처리하지 못했어요. 인터넷 연결을 확인해 주세요');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  /// 루티닝에 로그인한 다음 노션 로그인까지 이어서 연다.
  Future<void> _signInFirst(NotionRepository notion) async {
    final cloud = context.read<CloudSyncRepository>();
    await showDialog<void>(
      context: context,
      builder: (_) => LoginDialog(cloud: cloud),
    );
    if (mounted && cloud.signedIn) await _try(notion.login);
  }

  /// 새 표를 만들거나 허용한 표 중 하나를 고른다. 물어볼 것이 없으면 바로 연결한다.
  Future<void> _connectTable(NotionRepository notion) async {
    final table = await showDialog<NotionTable>(
      context: context,
      builder: (_) => NotionTablePicker(notion: notion),
    );
    if (table == null || !mounted) return;
    if (table.dateProps.length != 1 || table.doneProps.length != 1) return _setUp(notion, table);
    await _try(() async {
      await notion.attach(
        table,
        dateId: table.dateProps.single.id,
        done: NotionDone.of(table.doneProps.single),
      );
      unawaited(notion.sync());
      if (mounted) showToast(context, '${table.title} 표와 연결했어요');
    });
  }

  Future<void> _setUp(NotionRepository notion, NotionTable table) async {
    if (!mounted) return;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => NotionTableDialog(notion: notion, table: table),
    );
    if (saved == true) unawaited(notion.sync());
  }
}

/// 연결할 표를 고른다. 고른 표로 닫힌다.
class NotionTablePicker extends StatefulWidget {
  const NotionTablePicker({super.key, required this.notion});
  final NotionRepository notion;

  @override
  State<NotionTablePicker> createState() => _NotionTablePickerState();
}

class _NotionTablePickerState extends State<NotionTablePicker> {
  List<NotionTable> _tables = const [];
  bool _busy = false;
  String? _error;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    _find();
    // 막 허용한 표는 노션 검색에 1분쯤 늦게 나온다. 2분 동안 저절로 다시 찾는다.
    _again = Timer.periodic(const Duration(seconds: 5), (timer) async {
      if (timer.tick >= 24) timer.cancel();
      if (_busy) return;
      try {
        final found = await widget.notion.tables();
        if (mounted) setState(() => _tables = found);
      } on Exception catch (e) {
        debugPrint('노션 표 다시 찾기 실패: $e');
      }
    });
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on NotionException catch (e) {
      _error = e.message;
    } on Exception catch (e) {
      debugPrint('노션 표 고르기 실패: $e');
      _error = '노션에 연결하지 못했어요. 인터넷 연결을 확인해 주세요';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _find() => _run(() async => _tables = await widget.notion.tables());

  Future<void> _pick(Future<NotionTable?> Function() table) => _run(() async {
    final t = await table();
    if (t != null && mounted) Navigator.pop(context, t);
  });

  Future<NotionTable?> _byLink() async {
    final link = await promptDialog(context, '노션 표 링크');
    if (link == null) return null;
    final found = await widget.notion.tablesOf(link);
    if (found.isEmpty) throw const NotionException('이 링크에는 표가 없어요');
    return widget.notion.table(found.first.id);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('할 일을 어디에 둘까요?'),
    contentPadding: const EdgeInsets.symmetric(vertical: 16),
    content: SizedBox(
      width: 400,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              leading: const Icon(Icons.add),
              title: const Text('새 할 일 표 만들기'),
              subtitle: const Text('내 노션의 개인 페이지에 만들어요'),
              enabled: !_busy,
              onTap: () => _pick(widget.notion.createTable),
            ),
            for (final t in _tables)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: const Icon(Icons.table_chart_outlined),
                title: Text(t.title),
                enabled: !_busy,
                onTap: () => Navigator.pop(context, t),
              ),
            if (_busy) const Padding(padding: EdgeInsets.all(24), child: LinearProgressIndicator()),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 16, 24, 0),
              child: Text('방금 허용한 표는 1분쯤 뒤에 저절로 나타나요. 계속 안 보이면 링크로 찾아 주세요.'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: _busy ? null : _find, child: const Text('다시 찾기')),
      TextButton(onPressed: _busy ? null : () => _pick(_byLink), child: const Text('링크로 찾기')),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
    ],
  );
}

/// 날짜와 완료로 쓸 속성, 필터를 고른다. 저장하면 true로 닫힌다.
class NotionTableDialog extends StatefulWidget {
  const NotionTableDialog({super.key, required this.notion, required this.table});
  final NotionRepository notion;
  final NotionTable table;

  @override
  State<NotionTableDialog> createState() => _NotionTableDialogState();
}

class _NotionTableDialogState extends State<NotionTableDialog> {
  late NotionTable _table = widget.table;
  String? _dateId;
  String? _doneId;
  String? _filterId;
  String? _optionId;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final c = widget.notion.config;
    if (c != null && c.tableId == _table.id) {
      _dateId = _table.prop(c.dateId)?.id;
      _doneId = _table.prop(c.done.id)?.id;
      final filter = _table.filterProps.where((p) => p.id == c.filter?.id).firstOrNull;
      if (filter != null && filter.options.any((o) => o.id == c.filter!.optionId)) {
        _filterId = filter.id;
        _optionId = c.filter!.optionId;
      }
    }
    _suggest();
  }

  void _suggest() {
    _dateId ??= _table.dateProps.firstOrNull?.id;
    _doneId ??= _table.doneProps.firstOrNull?.id;
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on NotionException catch (e) {
      _error = e.message;
    } on Exception catch (e) {
      debugPrint('노션 표 설정 실패: $e');
      _error = '저장하지 못했어요. 인터넷 연결을 확인해 주세요';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(String name, String type) => _run(() async {
    _table = await widget.notion.addProperty(_table.id, name, type);
    _suggest();
  });

  Future<void> _save() => _run(() async {
    final f = _filterId == null || _optionId == null ? null : _table.prop(_filterId!);
    await widget.notion.attach(
      _table,
      dateId: _dateId!,
      done: NotionDone.of(_table.prop(_doneId!)!),
      filter: f == null
          ? null
          : NotionFilter(
              id: f.id,
              type: f.type,
              optionId: _optionId!,
              label: '${f.label} ${f.options.firstWhere((o) => o.id == _optionId).name}',
            ),
    );
    if (mounted) Navigator.pop(context, true);
  });

  Widget _dropdown(String label, String? value, List<(String?, String)> items, ValueChanged<String?> onChanged) =>
      DropdownButtonFormField<String?>(
        key: ValueKey('$label-$value-${items.length}'),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final (v, text) in items) DropdownMenuItem(value: v, child: Text(text, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: _busy ? null : (v) => setState(() => onChanged(v)),
      );

  Widget _missing(String text, String name, String type) => Row(
    children: [
      Expanded(child: Text(text)),
      TextButton(onPressed: _busy ? null : () => _add(name, type), child: const Text('추가하기')),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final dates = _table.dateProps, dones = _table.doneProps, filters = _table.filterProps;
    final filter = _filterId == null ? null : _table.prop(_filterId!);
    final ready = _dateId != null && _doneId != null && (_filterId == null || _optionId != null);
    const gap = SizedBox(height: 16);
    return AlertDialog(
      title: Text(_table.title),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('페이지 이름은 할 일이 돼요. 날짜와 완료로 쓸 속성을 확인해 주세요.'),
              gap,
              if (dates.isEmpty)
                _missing('이 표에 날짜 속성이 없어요', '날짜', 'date')
              else
                _dropdown('날짜', _dateId, [for (final p in dates) (p.id, p.label)], (v) => _dateId = v),
              gap,
              if (dones.isEmpty)
                _missing('이 표에 완료를 표시할 속성이 없어요', '완료', 'checkbox')
              else
                _dropdown('완료', _doneId, [
                  for (final p in dones) (p.id, '${p.label} (${p.type == 'status' ? '상태' : '체크박스'})'),
                ], (v) => _doneId = v),
              if (filters.isNotEmpty) ...[
                gap,
                _dropdown('이 속성으로 거르기', _filterId, [
                  (null, '거르지 않고 모두'),
                  for (final p in filters) (p.id, p.label),
                ], (v) {
                  _filterId = v;
                  _optionId = null;
                }),
              ],
              if (filter != null) ...[
                gap,
                _dropdown('이 값인 것만', _optionId, [for (final o in filter.options) (o.id, o.name)], (v) => _optionId = v),
              ],
              gap,
              const Text('처음에는 오늘 이후의 끝나지 않은 할 일만 맞춰요. 양쪽 제목과 날짜가 같으면 하나로 묶고, 시간과 체크가 다르면 루티닝 값으로 맞춰요.'),
              if (_error != null) ...[
                gap,
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
              if (_busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('취소')),
        FilledButton(onPressed: _busy || !ready ? null : _save, child: const Text('연결')),
      ],
    );
  }
}
