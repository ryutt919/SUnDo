import 'package:flutter/foundation.dart';

import '../../domain/models/date_key.dart';
import '../../domain/models/journal_models.dart';
import '../services/storage_service.dart';

class SettingsRepository extends ChangeNotifier {
  SettingsRepository(this._store);

  final StorageService _store;
  AppSettings _settings = const AppSettings();

  AppSettings get settings => _settings;

  /// 하루 시작 시각은 기록 날짜를 정하므로 기기 사이에 맞춘다. 그래서 다른 설정과 따로 저장한다.
  static const dayStartKey = 'dayStart';

  Future<void> load() async {
    await _store.reload();
    final v = _store.readJson('settings');
    _settings = AppSettings.fromJson(v is Map ? v.cast<String, dynamic>() : null);
    final synced = _store.readString(dayStartKey);
    if (synced != null) _settings = _settings.copyWith(dayStart: synced);
    dayStartMinutes = parseDayStart(_settings.dayStart);
    notifyListeners();
  }

  Future<void> update(AppSettings s) async {
    final dayChanged = s.dayStart != _settings.dayStart;
    _settings = s;
    dayStartMinutes = parseDayStart(s.dayStart);
    await _store.writeJson('settings', s.toJson());
    if (dayChanged) await _store.writeString(dayStartKey, s.dayStart);
    notifyListeners();
  }

  Map<String, dynamic> exportJson() => _settings.toJson();

  /// 덮어쓰기 전에 형식만 검사한다. 틀리면 FormatException을 던진다.
  void validateJson(Map<String, dynamic>? j) {
    try {
      AppSettings.fromJson(j);
    } on TypeError catch (e) {
      throw FormatException('설정 백업 형식이 올바르지 않아요: $e');
    }
  }

  Future<void> importJson(Map<String, dynamic>? j) => update(AppSettings.fromJson(j));
}
