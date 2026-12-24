import 'date_key.dart';

/// 노션 표의 속성 하나. 이름은 비어 있을 수 있어서 항상 [id]로 가리킨다.
class NotionProp {
  const NotionProp({required this.id, required this.name, required this.type, this.options = const [], this.groups = const []});

  final String id;
  final String name;
  final String type;
  final List<({String id, String name})> options;

  /// 상태(status) 속성의 그룹. 순서는 할 일, 진행 중, 완료다.
  final List<({String name, List<String> optionIds})> groups;

  String get label => name.trim().isEmpty ? '이름 없는 속성' : name;

  factory NotionProp.fromJson(String name, Map<String, dynamic> j) {
    final type = '${j['type']}';
    final body = j[type];
    List<dynamic> list(String key) => body is Map && body[key] is List ? body[key] as List : const [];
    return NotionProp(
      id: '${j['id']}',
      name: name,
      type: type,
      options: [for (final o in list('options')) (id: '${o['id']}', name: '${o['name']}')],
      groups: [
        for (final g in list('groups'))
          (name: '${g['name']}', optionIds: [for (final id in (g['option_ids'] as List? ?? const [])) '$id']),
      ],
    );
  }
}

/// 노션 표(데이터 소스)의 이름과 속성.
class NotionTable {
  const NotionTable({required this.id, required this.title, required this.url, required this.props});

  final String id;
  final String title;
  final String url;
  final List<NotionProp> props;

  NotionProp? prop(String id) => props.where((p) => p.id == id).firstOrNull;

  List<NotionProp> get dateProps => _sorted(['date'], ['날짜', 'date', '마감일', '종료 날짜']);

  /// 체크박스와 상태 속성. "완료"라는 이름과 체크박스를 먼저 권한다.
  List<NotionProp> get doneProps => _sorted(['checkbox', 'status'], ['완료', 'done', '상태', 'status']);

  /// "이 값인 것만"에 쓸 수 있는 속성.
  List<NotionProp> get filterProps =>
      [for (final p in props) if (const ['select', 'multi_select', 'status'].contains(p.type) && p.options.isNotEmpty) p];

  List<NotionProp> _sorted(List<String> types, List<String> names) {
    int rank(NotionProp p) {
      final i = names.indexOf(p.name.trim().toLowerCase());
      return types.indexOf(p.type) * 100 + (i < 0 ? names.length : i);
    }

    return [for (final p in props) if (types.contains(p.type)) p]..sort((a, b) => rank(a).compareTo(rank(b)));
  }
}

/// 완료를 나타내는 속성. 체크박스이거나 상태(status)다.
class NotionDone {
  const NotionDone({required this.id, required this.type, this.completeIds = const [], this.doneId = '', this.todoId = ''});

  final String id;
  final String type;
  final List<String> completeIds;
  final String doneId; // 체크하면 넣을 상태
  final String todoId; // 체크를 풀면 넣을 상태

  factory NotionDone.of(NotionProp p) {
    if (p.type != 'status') return NotionDone(id: p.id, type: p.type);
    final complete = (p.groups.where((g) => g.name == 'Complete').firstOrNull ?? p.groups.lastOrNull)?.optionIds ?? const [];
    final todo = (p.groups.where((g) => g.name == 'To-do').firstOrNull ?? p.groups.firstOrNull)?.optionIds ?? const [];
    String pick(List<String> ids, String name) =>
        p.options.where((o) => ids.contains(o.id) && o.name == name).firstOrNull?.id ?? ids.firstOrNull ?? '';
    return NotionDone(
      id: p.id,
      type: p.type,
      completeIds: complete,
      doneId: pick(complete, '완료'),
      todoId: pick(todo, '시작 전'),
    );
  }

  bool read(Map<String, dynamic> value) => type == 'status'
      ? value['status'] is Map && completeIds.contains('${value['status']['id']}')
      : value['checkbox'] == true;

  Map<String, dynamic> write(bool done) => type == 'status'
      ? {'status': {'id': done ? doneId : todoId}}
      : {'checkbox': done};

  Map<String, dynamic> toJson() =>
      {'id': id, 'type': type, 'completeIds': completeIds, 'doneId': doneId, 'todoId': todoId};

  factory NotionDone.fromJson(Map<String, dynamic> j) => NotionDone(
    id: '${j['id']}',
    type: '${j['type']}',
    completeIds: [for (final e in (j['completeIds'] as List? ?? const [])) '$e'],
    doneId: '${j['doneId'] ?? ''}',
    todoId: '${j['todoId'] ?? ''}',
  );
}

/// "이 속성이 이 값인 것만" 가져온다. 루티닝에서 만든 페이지에도 이 값을 넣는다.
class NotionFilter {
  const NotionFilter({required this.id, required this.type, required this.optionId, required this.label});

  final String id;
  final String type;
  final String optionId;
  final String label;

  bool matches(Map<String, dynamic>? value) {
    final v = value?[type];
    return v is List ? v.any((o) => o['id'] == optionId) : v is Map && v['id'] == optionId;
  }

  Map<String, dynamic> write() => {
    type: type == 'multi_select' ? [{'id': optionId}] : {'id': optionId},
  };

  Map<String, dynamic> toJson() => {'id': id, 'type': type, 'optionId': optionId, 'label': label};

  factory NotionFilter.fromJson(Map<String, dynamic> j) =>
      NotionFilter(id: '${j['id']}', type: '${j['type']}', optionId: '${j['optionId']}', label: '${j['label'] ?? ''}');
}

/// 연결한 표와 속성 설정. 서버에 두고 같은 계정의 기기가 함께 쓴다.
class NotionConfig {
  const NotionConfig({
    required this.id,
    required this.tableId,
    required this.title,
    required this.url,
    required this.dateId,
    required this.done,
    required this.since,
    this.filter,
    this.skipped = const {},
  });

  /// 연결할 때마다 새로 만드는 ID. 표를 바꾸면 이전 연결 기록과 섞이지 않는다.
  final String id;
  final String tableId;
  final String title;
  final String url;
  final String dateId;
  final NotionDone done;
  final NotionFilter? filter;

  /// 연결한 날. 이보다 앞선 날짜의 투두는 올리지 않는다.
  final String since;

  /// 연결할 때 이미 끝나 있어서 올리지 않기로 한 투두.
  final Set<String> skipped;

  NotionConfig withProps({required String dateId, required NotionDone done, NotionFilter? filter}) => NotionConfig(
    id: id, tableId: tableId, title: title, url: url, since: since, skipped: skipped,
    dateId: dateId, done: done, filter: filter,
  );

  Map<String, dynamic> toJson() => {
    'id': id, 'tableId': tableId, 'title': title, 'url': url, 'dateId': dateId, 'done': done.toJson(),
    'filter': ?filter?.toJson(), 'since': since, 'skipped': skipped.toList(),
  };

  static NotionConfig? fromJson(Object? v) {
    if (v is! Map || v['id'] == null || v['done'] is! Map) return null;
    final f = v['filter'];
    return NotionConfig(
      id: '${v['id']}',
      tableId: '${v['tableId']}',
      title: '${v['title'] ?? ''}',
      url: '${v['url'] ?? ''}',
      dateId: '${v['dateId']}',
      done: NotionDone.fromJson((v['done'] as Map).cast<String, dynamic>()),
      since: '${v['since'] ?? ''}',
      filter: f is Map ? NotionFilter.fromJson(f.cast<String, dynamic>()) : null,
      skipped: {for (final e in (v['skipped'] as List? ?? const [])) '$e'},
    );
  }
}

/// 투두와 노션이 맞추는 값. 마지막으로 맞춘 값(기준)을 저장할 때도 쓴다.
class NotionValues {
  const NotionValues({required this.text, required this.date, required this.time, required this.done});

  final String text;
  final String date;
  final String time; // 'HH:mm' 또는 빈 문자열(종일)
  final bool done;

  bool sameSchedule(NotionValues o) => date == o.date && time == o.time;

  Map<String, dynamic> toJson() => {'text': text, 'date': date, 'time': time, 'done': done};

  static NotionValues? fromJson(Object? v) => v is Map
      ? NotionValues(text: '${v['text']}', date: '${v['date']}', time: '${v['time'] ?? ''}', done: v['done'] == true)
      : null;

  @override
  bool operator ==(Object other) =>
      other is NotionValues && text == other.text && sameSchedule(other) && done == other.done;

  @override
  int get hashCode => Object.hash(text, date, time, done);
}

/// 노션 페이지에서 동기화에 쓰는 것만 읽은 값.
class NotionPage {
  const NotionPage({
    required this.id,
    required this.text,
    required this.done,
    this.start,
    this.end,
    this.inTrash = false,
    this.matchesFilter = true,
    this.readable = true,
  });

  final String id;
  final String text;
  final bool done;
  final String? start; // 노션이 준 원래 값(날짜 또는 시각까지)
  final String? end;
  final bool inTrash;
  final bool matchesFilter;

  /// 다른 표로 옮겨져 날짜나 완료 속성이 없으면 false. 이런 페이지는 맞추지 않는다.
  final bool readable;

  /// 날짜가 없으면 null.
  NotionValues? get values {
    final s = start;
    if (s == null) return null;
    final (date, time) = localSchedule(s);
    return NotionValues(text: text, date: date, time: time, done: done);
  }

  factory NotionPage.fromJson(Map<String, dynamic> j, NotionConfig c) {
    final props = <String, Map<String, dynamic>>{};
    var title = '';
    for (final v in (j['properties'] as Map? ?? const {}).values) {
      final p = (v as Map).cast<String, dynamic>();
      props['${p['id']}'] = p;
      if (p['type'] == 'title') title = [for (final t in p['title'] as List) '${t['plain_text'] ?? ''}'].join();
    }
    final date = props[c.dateId]?['date'];
    final done = props[c.done.id];
    return NotionPage(
      id: '${j['id']}',
      text: title.trim(),
      done: done != null && c.done.read(done),
      start: date is Map ? date['start'] as String? : null,
      end: date is Map ? date['end'] as String? : null,
      inTrash: j['in_trash'] == true,
      matchesFilter: c.filter?.matches(props[c.filter!.id]) ?? true,
      readable: props.containsKey(c.dateId) && done != null,
    );
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// 노션 날짜 문자열을 이 기기 시간대의 날짜와 시각으로 바꾼다. 시각이 없으면 종일이다.
(String, String) localSchedule(String start) {
  if (start.length <= 10) return (start, '');
  final d = DateTime.parse(start).toLocal();
  return (dateKey(d), '${_two(d.hour)}:${_two(d.minute)}');
}

String _isoLocal(DateTime d) {
  final o = d.timeZoneOffset;
  final m = o.inMinutes.abs();
  return '${dateKey(d)}T${_two(d.hour)}:${_two(d.minute)}:00${o.isNegative ? '-' : '+'}${_two(m ~/ 60)}:${_two(m % 60)}';
}

/// 투두의 날짜와 시각을 노션 날짜 값으로 만든다. [old]가 기간이면 길이를 유지한 채 옮긴다.
Map<String, dynamic> notionDate(String date, String time, {NotionPage? old}) {
  final day = parseDateKey(date);
  final DateTime start;
  if (time.isEmpty) {
    start = day;
  } else {
    final p = time.split(':');
    start = DateTime(day.year, day.month, day.day, int.parse(p[0]), int.parse(p[1]));
  }
  String? end;
  if (old?.start != null && old?.end != null) {
    final oldStart = DateTime.parse(old!.start!).toLocal();
    final oldEnd = DateTime.parse(old.end!).toLocal();
    if (time.isNotEmpty && old.start!.length > 10) {
      end = _isoLocal(start.add(oldEnd.difference(oldStart)));
    } else {
      // 종일이 끼어 있으면 날짜 수로 센다(서머타임에도 하루가 밀리지 않게 UTC로 뺀다).
      final days = DateTime.utc(oldEnd.year, oldEnd.month, oldEnd.day)
          .difference(DateTime.utc(oldStart.year, oldStart.month, oldStart.day))
          .inDays;
      final moved = DateTime(start.year, start.month, start.day + days, start.hour, start.minute);
      if (days > 0) end = time.isEmpty ? dateKey(moved) : _isoLocal(moved);
    }
  }
  return {'start': time.isEmpty ? date : _isoLocal(start), 'end': end};
}

/// 노션 링크에서 표 ID를 꺼낸다. 링크가 아니면 null.
String? notionIdFromLink(String link) {
  final path = link.trim().split(RegExp('[?#]')).first.replaceAll('-', '');
  final all = RegExp('[0-9a-fA-F]{32}').allMatches(path);
  if (all.isEmpty) return null;
  // 제목 끝 글자가 16진수면 앞에 붙어 버리므로 마지막 32자를 쓴다.
  final tail = RegExp(r'[0-9a-fA-F]{32}/?$').firstMatch(path)?.group(0) ?? all.last.group(0)!;
  return tail.replaceAll('/', '').toLowerCase();
}
