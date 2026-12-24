// 사용자 지정 파일 번호 규칙을 따른다.
// ignore_for_file: file_names

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_routine/data/repositories/cloud_sync_repository.dart';
import 'package:my_routine/data/services/cloud_backend.dart';
import 'package:my_routine/data/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 메모리 안의 가짜 서버. [otherDevice]로 다른 기기가 올린 것처럼 값을 바꾼다.
class _FakeBackend implements CloudBackend {
  final rows = <String, RemoteEntry>{};
  final puts = <String>[];
  var _clock = 0;
  @override
  String? email = 'me@example.com';

  String _tick() => 't${++_clock}';
  void otherDevice(String key, String? value) => rows[key] = RemoteEntry(value, _tick());

  @override
  Stream<void> get authChanges => const Stream.empty();
  @override
  Future<void> signIn(String e, String p) async => email = e;
  @override
  Future<bool> signUp(String e, String p) async => true;
  @override
  Future<void> signOut() async => email = null;
  @override
  Future<Map<String, RemoteEntry>> fetchAll() async => Map.of(rows);
  @override
  Future<String> put(String key, String? value) async {
    puts.add(key);
    final t = _tick();
    rows[key] = RemoteEntry(value, t);
    return t;
  }

  @override
  void Function() listen(void Function() onChange) => () {};
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late StorageService store;
  late _FakeBackend backend;
  late CloudSyncRepository sync;
  late int reloads;

  Future<void> setUpWith(Map<String, Object> local) async {
    SharedPreferences.setMockInitialValues(local);
    store = await StorageService.create();
    backend = _FakeBackend();
    reloads = 0;
    sync = CloudSyncRepository(store, backend, onRemoteApplied: () async => reloads++);
  }

  test('서버가 비어 있으면 첫 기기의 데이터를 모두 올린다', () async {
    await setUpWith({'habits': '[1]', 'logs': '{}', 'settings': '{"a":1}'});
    await sync.sync();
    expect(backend.rows.keys, unorderedEquals(['habits', 'logs']));
    expect(backend.rows['habits']!.value, '[1]');
    expect(reloads, 0);
  });

  test('새 기기는 서버 데이터를 받아 예시 루틴을 덮어쓴다', () async {
    await setUpWith({'habits': '["예시"]'});
    backend.otherDevice('habits', '["폰"]');
    backend.otherDevice('todos', '[2]');
    await sync.sync();
    expect(store.readString('habits'), '["폰"]');
    expect(store.readString('todos'), '[2]');
    expect(backend.puts, isEmpty);
    expect(reloads, 1);
  });

  test('맞춘 뒤 내 값이 바뀌면 올리고, 다른 기기 값이 바뀌면 받는다', () async {
    await setUpWith({'habits': '[1]', 'logs': '{}'});
    await sync.sync();
    backend.puts.clear();

    await store.writeString('logs', '{"d":1}');
    await sync.sync();
    expect(backend.puts, ['logs']);
    expect(backend.rows['logs']!.value, '{"d":1}');

    backend.otherDevice('habits', '[1,2]');
    await sync.sync();
    expect(store.readString('habits'), '[1,2]');
    expect(backend.puts, ['logs']);
    expect(reloads, 1);

    await sync.sync(); // 받은 값을 다시 올리지 않는다
    expect(backend.puts, ['logs']);
  });

  test('양쪽이 모두 바뀌면 내 값이 이긴다', () async {
    await setUpWith({'todos': '[1]'});
    await sync.sync();
    backend.otherDevice('todos', '["pc"]');
    await store.writeString('todos', '["phone"]');
    await sync.sync();
    expect(backend.rows['todos']!.value, '["phone"]');
    expect(store.readString('todos'), '["phone"]');
  });

  test('다른 기기에서 지운 키는 여기서도 지운다', () async {
    await setUpWith({'memos': '[1]'});
    await sync.sync();
    backend.otherDevice('memos', null);
    await sync.sync();
    expect(store.contains('memos'), isFalse);
  });

  test('로그인하지 않았으면 아무것도 하지 않고, 로그아웃하면 맞춘 기록을 지운다', () async {
    await setUpWith({'habits': '[1]'});
    await sync.sync();
    expect(store.contains('cloudSync'), isTrue);
    await sync.signOut();
    expect(store.contains('cloudSync'), isFalse);
    await sync.sync();
    expect(backend.puts, ['habits']);
  });

  test('실패하면 오류를 남기고 다음 동기화는 계속된다', () async {
    await setUpWith({'habits': '[1]'});
    final failing = _FailingBackend();
    final s = CloudSyncRepository(store, failing, onRemoteApplied: () async {});
    await s.sync();
    expect(s.lastError, contains('offline'));
    failing.offline = false;
    await s.sync();
    expect(s.lastError, isNull);
    expect(failing.rows['habits']!.value, '[1]');
  });

  test('기기 ID는 한 번 만들면 그대로 쓴다', () async {
    await setUpWith({});
    final a = await CloudSyncRepository.deviceId(store);
    expect(await CloudSyncRepository.deviceId(store), a);
    expect(a.length, 16);
  });
}

class _FailingBackend extends _FakeBackend {
  bool offline = true;
  @override
  Future<Map<String, RemoteEntry>> fetchAll() =>
      offline ? Future.error(TimeoutException('offline')) : super.fetchAll();
}
