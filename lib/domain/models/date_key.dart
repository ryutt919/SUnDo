/// 날짜를 'yyyy-MM-dd' 문자열로 다룬다. 웹앱 백업 JSON과 같은 형식이다.
String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime parseDateKey(String s) {
  final p = s.split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

/// 하루가 시작하는 시각(자정부터 몇 분). 이 시각 전까지는 전날로 친다. 설정 저장소가 정한다.
int dayStartMinutes = 0;

/// 'HH:mm'을 자정부터의 분으로 바꾼다. 비었거나 틀리면 0(자정).
int parseDayStart(String hhmm) {
  final p = hhmm.split(':');
  if (p.length != 2) return 0;
  final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
  if (h == null || m == null || h < 0 || m < 0 || m > 59 || h * 60 + m > 12 * 60) return 0;
  return h * 60 + m;
}

/// 하루 시작 시각만큼 당긴 현재 시각. 날짜 부분이 앱에서 말하는 "오늘"이다.
/// 서머타임에도 벽시계 기준이 되도록 Duration을 빼지 않고 분을 빼서 만든다.
DateTime logicalNow([DateTime? now]) {
  final n = now ?? DateTime.now();
  return DateTime(n.year, n.month, n.day, n.hour, n.minute - dayStartMinutes, n.second);
}

/// 다음에 날짜가 넘어가는 시각.
DateTime nextDayStart([DateTime? now]) {
  final d = logicalNow(now);
  return DateTime(d.year, d.month, d.day + 1, 0, dayStartMinutes);
}

/// 앱의 날짜 [key]에 속한 [hour]:[minute]의 실제 시각. 하루 시작 전 시각은 다음 달력 날짜의 새벽이다.
DateTime timeOnDay(String key, int hour, int minute) {
  final d = parseDateKey(key);
  final next = hour * 60 + minute < dayStartMinutes ? 1 : 0;
  return DateTime(d.year, d.month, d.day + next, hour, minute);
}

String todayKey() => dateKey(logicalNow());

String addDaysKey(String key, int n) {
  final d = parseDateKey(key);
  return dateKey(DateTime(d.year, d.month, d.day + n));
}

/// 월요일 시작 주의 첫날.
String weekStartKey(String key) {
  final d = parseDateKey(key);
  return addDaysKey(key, -(d.weekday - 1));
}

/// 일요일=0 ... 토요일=6 (웹앱과 같은 요일 번호).
int sundayZero(DateTime d) => d.weekday % 7;

int daysBetween(String fromKey, String toKey) {
  final a = parseDateKey(fromKey);
  final b = parseDateKey(toKey);
  return DateTime.utc(b.year, b.month, b.day)
      .difference(DateTime.utc(a.year, a.month, a.day))
      .inDays;
}

const koWeekdays = ['일', '월', '화', '수', '목', '금', '토'];
