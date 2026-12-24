import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../domain/models/id.dart';
import '../services/cloud_backend.dart';
import '../services/storage_service.dart';

/// 폰과 PC가 같은 계정으로 루틴, 기록, 투두를 주고받게 한다.
///
/// 저장소의 키 단위로 맞춘다. 키마다 "마지막으로 맞춘 값의 해시와 서버 수정 시각"을 기억해 두고,
/// 내 값이 바뀌었으면 올리고, 서버 값만 바뀌었으면 받는다. 양쪽이 모두 바뀌었으면 내 값이 이긴다.
/// 해시로 비교하므로 위젯(다른 isolate)이 바꾼 값도 다음 동기화 때 올라간다.
/// shortcut: 같은 키(예: 기록 전체)를 두 기기가 오프라인에서 동시에 바꾸면 한쪽 변경이 사라진다.
/// 실시간 알림으로 보통 1초 안에 맞춰지므로 개인용으로는 충분하다. 문제가 되면 항목 단위 병합으로 바꾼다.
class CloudSyncRepository extends ChangeNotifier {
  CloudSyncRepository(this._store, this._backend, {required this.onRemoteApplied});

  final StorageService _store;
  final CloudBackend _backend;

  /// 서버 값을 저장소에 쓴 뒤 화면의 저장소들이 다시 읽게 한다.
  final Future<void> Function() onRemoteApplied;

  /// 기기 사이에 맞출 키. 알람, 캘린더 연결, 위젯 데이터는 기기마다 다르므로 뺀다.
  static const keys = [
    'habits', 'modes', 'activeMode', 'modeFrom', 'modeDeleted', 'logs', 'rest',
    'todos', 'memos', 'goals', 'reviews', 'dayStart',
  ];
  static const _metaKey = 'cloudSync';
  static const deviceKey = 'cloudDevice';

  Future<void> _chain = Future.value();
  void Function()? _unlisten;
  StreamSubscription<void>? _authSub;
  Timer? _poll;

  String? get email => _backend.email;
  bool get signedIn => email != null;
  DateTime? lastSyncedAt;
  String? lastError;
  bool busy = false;

  /// 이 기기의 동기화 ID. 처음 부를 때 만들어 저장한다.
  static Future<String> deviceId(StorageService store) async {
    final id = store.readString(deviceKey);
    if (id != null) return id;
    final created = '${newId()}${newId()}';
    await store.writeString(deviceKey, created);
    return created;
  }

  void start() {
    _authSub = _backend.authChanges.listen((_) => _onAuth());
    _onAuth();
    // 실시간 연결이 끊긴 사이의 변경을 놓치지 않도록 가끔 직접 확인한다.
    _poll = Timer.periodic(const Duration(minutes: 2), (_) => sync());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _authSub?.cancel();
    _unlisten?.call();
    super.dispose();
  }

  void _onAuth() {
    _unlisten?.call();
    _unlisten = null;
    if (signedIn) {
      _unlisten = _backend.listen(sync);
      sync();
    }
    notifyListeners();
  }

  Future<void> signIn(String email, String password) => _backend.signIn(email.trim(), password);

  Future<bool> signUp(String email, String password) => _backend.signUp(email.trim(), password);

  Future<void> sendResetCode(String email) => _backend.sendResetCode(email.trim());

  Future<void> verifyResetCode(String email, String code) => _backend.verifyResetCode(email.trim(), code.trim());

  Future<void> changePassword(String password) => _backend.changePassword(password);

  /// 로그아웃하면 맞춘 기록을 지운다. 다른 계정으로 들어가면 그 계정의 데이터를 처음부터 받아야 하기 때문이다.
  Future<void> signOut() async {
    await _backend.signOut();
    if (_store.contains(_metaKey)) await _store.remove(_metaKey);
    lastSyncedAt = null;
    notifyListeners();
  }

  /// 한 번에 하나씩만 맞춘다. 겹치면 같은 키를 두 번 올리거나 받은 값을 다시 올릴 수 있다.
  Future<void> sync() {
    _chain = _chain.then((_) => _run());
    return _chain;
  }

  static String _hash(String? v) => v == null ? '-' : sha1.convert(utf8.encode(v)).toString();

  Future<void> _run() async {
    if (!signedIn) return;
    busy = true;
    notifyListeners();
    try {
      await _store.reload();
      final remote = await _backend.fetchAll();
      final raw = _store.readJson(_metaKey);
      final meta = raw is Map ? raw.cast<String, dynamic>() : <String, dynamic>{};
      var applied = false;

      for (final k in keys) {
        final local = _store.readString(k);
        final r = remote[k];
        final m = meta[k] as Map?;
        if (m == null) {
          // 이 기기에서 처음 맞추는 키: 서버에 있으면 서버가 이긴다(새 PC의 예시 루틴이 폰 데이터를 덮지 않게).
          if (r != null) {
            applied = await _apply(k, r.value, local) || applied;
            meta[k] = {'h': _hash(r.value), 't': r.updatedAt};
          } else if (local != null) {
            meta[k] = {'h': _hash(local), 't': await _backend.put(k, local)};
          }
          continue;
        }
        if (_hash(local) != m['h']) {
          meta[k] = {'h': _hash(local), 't': await _backend.put(k, local)};
        } else if (r != null && r.updatedAt != m['t']) {
          applied = await _apply(k, r.value, local) || applied;
          meta[k] = {'h': _hash(r.value), 't': r.updatedAt};
        }
      }

      await _store.writeJson(_metaKey, meta);
      if (applied) await onRemoteApplied();
      lastSyncedAt = DateTime.now();
      lastError = null;
    } on Exception catch (e) {
      debugPrint('기기 간 동기화 실패: $e');
      lastError = '$e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// 서버 값을 저장소에 쓴다. 실제로 바뀌었으면 true.
  Future<bool> _apply(String key, String? value, String? local) async {
    if (value == local) return false;
    if (value == null) {
      await _store.remove(key);
    } else {
      await _store.writeString(key, value);
    }
    return true;
  }
}
