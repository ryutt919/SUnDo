@Tags(['live'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:my_routine/data/services/cloud_backend.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 실제 Supabase 프로젝트에 붙는 검사. 네트워크와 테스트 계정이 필요해 평소에는 건너뛴다.
/// 실행: ROUTINING_LIVE_PASSWORD=<비밀번호> flutter test test/cloud --tags live
/// 계정 live-a/live-b@routining.test는 SQL로 만들고 검사 뒤 지운다(mds 보고서 참고).
void main() {
  final password = Platform.environment['ROUTINING_LIVE_PASSWORD'];
  final skip = password == null ? 'ROUTINING_LIVE_PASSWORD가 없어 건너뜀' : null;

  Future<SupabaseClient> login(String email) async {
    final c = SupabaseClient(cloudUrl, cloudKey, authOptions: const AuthClientOptions(autoRefreshToken: false));
    await c.auth.signInWithPassword(email: email, password: password!);
    return c;
  }

  test('같은 계정의 두 기기는 실시간으로 받고, 다른 계정은 보지 못한다', () async {
    final phone = await login('live-a@routining.test');
    final pc = await login('live-a@routining.test');
    final other = await login('live-b@routining.test');
    final phoneKv = SupabaseBackend(phone, 'phone');
    final pcKv = SupabaseBackend(pc, 'pc');
    final otherKv = SupabaseBackend(other, 'other');

    final pcGot = Completer<void>();
    var phoneEcho = 0;
    final stopPc = pcKv.listen(() {
      if (!pcGot.isCompleted) pcGot.complete();
    });
    final stopPhone = phoneKv.listen(() => phoneEcho++);
    await Future<void>.delayed(const Duration(seconds: 3)); // 구독이 붙을 때까지

    final sw = Stopwatch()..start();
    final t1 = await phoneKv.put('todos', '["live"]');
    await pcGot.future.timeout(const Duration(seconds: 10));
    // ignore: avoid_print
    print('폰 → PC 실시간 반영: ${sw.elapsedMilliseconds}ms');

    expect((await pcKv.fetchAll())['todos']!.value, '["live"]');
    expect((await pcKv.fetchAll())['todos']!.updatedAt, t1);

    // 같은 키를 다시 올리면 수정 시각이 바뀐다(다른 기기가 바뀐 것을 알아챌 근거)
    final t2 = await pcKv.put('todos', '["pc"]');
    expect(t2, isNot(t1));

    // 다른 계정은 읽지도 못하고, 같은 키를 써도 내 값에 영향이 없다
    expect(await otherKv.fetchAll(), isEmpty);
    await otherKv.put('todos', '["other"]');
    expect((await phoneKv.fetchAll())['todos']!.value, '["pc"]');

    await Future<void>.delayed(const Duration(seconds: 2));
    expect(phoneEcho, 1, reason: 'PC가 올린 1건만 받고, 내가 올린 것은 거른다');

    stopPc();
    stopPhone();
    for (final c in [phone, pc, other]) {
      await c.from('kv').delete().neq('key', '');
      await c.dispose();
    }
  }, skip: skip, timeout: const Timeout(Duration(seconds: 60)));
}
