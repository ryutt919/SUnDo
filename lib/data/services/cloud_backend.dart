import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase 프로젝트 `routining` 접속 정보. 게시 가능 키(publishable key)라 앱에 넣어도 되고,
/// 데이터는 행 수준 보안(RLS)으로 로그인한 본인 것만 읽고 쓴다.
const cloudUrl = 'https://nbthgndvctlgmzrblkzs.supabase.co';
const cloudKey = 'sb_publishable_yYOOWhwnh2zEGXTu5eLmNA_2kKe-D1x';

/// 가입 확인 메일의 링크가 돌아올 주소. Android 매니페스트에 등록돼 있고,
/// Supabase 인증 설정의 Redirect URLs에도 있어야 한다(없으면 Site URL로 간다).
const authRedirectUrl = 'com.sundo.myroutine://login-callback';

/// 서버에 저장된 키 하나의 값. [value]가 null이면 그 키를 지운 상태다.
class RemoteEntry {
  const RemoteEntry(this.value, this.updatedAt);
  final String? value;
  final String updatedAt;
}

/// 기기 간 동기화 서버. 테스트에서는 가짜로 바꿔 끼운다.
abstract interface class CloudBackend {
  /// 로그인한 계정의 이메일. 로그인하지 않았으면 null.
  String? get email;
  Stream<void> get authChanges;
  Future<void> signIn(String email, String password);

  /// 가입한다. 이메일 확인이 필요하면 false를 돌려준다(그 전에는 로그인되지 않는다).
  Future<bool> signUp(String email, String password);
  Future<void> signOut();

  /// 비밀번호 재설정용 인증 코드를 메일로 보낸다.
  Future<void> sendResetCode(String email);

  /// 메일로 받은 코드를 확인한다. 맞으면 그 계정으로 로그인된다.
  Future<void> verifyResetCode(String email, String code);

  /// 로그인한 계정의 비밀번호를 바꾼다.
  Future<void> changePassword(String password);

  Future<Map<String, RemoteEntry>> fetchAll();

  /// 값을 올리고 서버가 정한 수정 시각을 돌려준다.
  Future<String> put(String key, String? value);

  /// 다른 기기가 값을 바꾸면 [onChange]를 부른다. 돌려준 함수로 구독을 끊는다.
  void Function() listen(void Function() onChange);
}

class SupabaseBackend implements CloudBackend {
  SupabaseBackend(this._client, this._device);

  final SupabaseClient _client;

  /// 이 기기를 가리키는 임의의 ID. 실시간 알림 중 내가 올린 변경을 거르는 데 쓴다.
  final String _device;

  @override
  String? get email => _client.auth.currentUser?.email;

  @override
  Stream<void> get authChanges => _client.auth.onAuthStateChange.map((_) {});

  @override
  Future<void> signIn(String email, String password) =>
      _client.auth.signInWithPassword(email: email, password: password);

  @override
  Future<bool> signUp(String email, String password) async =>
      (await _client.auth.signUp(
        email: email,
        password: password,
        // Android만 링크로 앱이 열린다. 다른 기기에서는 링크를 누르면 인증만 되고, 앱에서 로그인하면 된다.
        emailRedirectTo: defaultTargetPlatform == TargetPlatform.android ? authRedirectUrl : null,
      )).session !=
      null;

  @override
  Future<void> signOut() => _client.auth.signOut();

  @override
  Future<void> sendResetCode(String email) => _client.auth.resetPasswordForEmail(email);

  @override
  Future<void> verifyResetCode(String email, String code) =>
      _client.auth.verifyOTP(email: email, token: code, type: OtpType.recovery);

  @override
  Future<void> changePassword(String password) => _client.auth.updateUser(UserAttributes(password: password));

  @override
  Future<Map<String, RemoteEntry>> fetchAll() async {
    final rows = await _client.from('kv').select('key, value, updated_at');
    return {for (final r in rows) r['key'] as String: RemoteEntry(r['value'] as String?, r['updated_at'] as String)};
  }

  @override
  Future<String> put(String key, String? value) async {
    final row = await _client
        .from('kv')
        .upsert({'key': key, 'value': value, 'device': _device}, onConflict: 'user_id,key')
        .select('updated_at')
        .single();
    return row['updated_at'] as String;
  }

  @override
  void Function() listen(void Function() onChange) {
    final channel = _client
        .channel('kv-changes')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'kv',
          callback: (p) {
            if (p.newRecord['device'] != _device) onChange();
          },
        )
        .subscribe((status, error) {
          // 구독이 끊기면 2분 주기 확인이 대신 맞춘다. 원인을 알 수 있게 남긴다.
          if (status != RealtimeSubscribeStatus.subscribed) debugPrint('실시간 구독 상태: $status $error');
        });
    return () => unawaited(_client.removeChannel(channel));
  }
}
