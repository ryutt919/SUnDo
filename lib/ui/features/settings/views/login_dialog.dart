import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;

import '../../../../data/repositories/cloud_sync_repository.dart';

enum _Step { signIn, signUp, sendCode, reset }

/// 로그인, 가입, 비밀번호 찾기를 오가는 창. 로그인되면 저절로 닫힌다.
class LoginDialog extends StatefulWidget {
  const LoginDialog({super.key, required this.cloud});
  final CloudSyncRepository cloud;

  @override
  State<LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<LoginDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _code = TextEditingController();
  var _step = _Step.signIn;
  bool _busy = false;
  bool _visible = false;
  bool _codeVerified = false;
  String? _message;
  bool _isError = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    // 확인 메일의 링크로 앱이 열려 로그인이 끝나면 창을 닫는다.
    widget.cloud.addListener(_closeWhenSignedIn);
  }

  void _closeWhenSignedIn() {
    // 재설정 코드를 확인하면 먼저 로그인된다. 새 비밀번호를 저장할 때까지는 닫지 않는다.
    if (widget.cloud.signedIn && _step != _Step.reset) _close();
  }

  /// 리스너와 로그인 버튼이 둘 다 닫으려 해도 한 번만 닫는다(두 번 닫으면 설정 화면까지 닫힌다).
  void _close() {
    if (_closed || !mounted) return;
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    widget.cloud.removeListener(_closeWhenSignedIn);
    for (final c in [_email, _password, _confirm, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  void _show(String message, {bool error = true}) {
    if (!mounted) return;
    setState(() {
      _message = message;
      _isError = error;
    });
  }

  void _go(_Step step) => setState(() {
    _step = step;
    _message = null;
    _password.clear();
    _confirm.clear();
    _code.clear();
  });

  /// Supabase가 영어로 주는 흔한 오류를 우리말로 바꾼다. 모르는 오류는 원문을 보여 준다.
  static String _authMessage(AuthException e) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login credentials')) return '이메일 또는 비밀번호가 맞지 않아요';
    if (m.contains('email not confirmed')) return '아직 메일 인증 전이에요. 받은 메일의 링크를 먼저 눌러 주세요';
    if (m.contains('already registered')) return '이미 가입한 이메일이에요. 로그인을 눌러 주세요';
    if (m.contains('token has expired') || m.contains('invalid otp')) return '인증 코드가 맞지 않거나 시간이 지났어요';
    if (m.contains('should be different')) return '지금 쓰는 비밀번호와 다른 비밀번호를 넣어 주세요';
    if (m.contains('rate limit') || m.contains('for security purposes')) return '잠시 뒤에 다시 시도해 주세요';
    if (m.contains('password')) return '비밀번호를 확인해 주세요 (${e.message})';
    return e.message;
  }

  String? _problem() {
    if (_email.text.trim().isEmpty) return '이메일을 넣어 주세요';
    if (_step == _Step.sendCode) return null;
    if (_step == _Step.reset && !_codeVerified && _code.text.trim().isEmpty) return '메일로 받은 인증 코드를 넣어 주세요';
    if (_password.text.length < 6) return '비밀번호를 6자 이상 넣어 주세요';
    if (_step != _Step.signIn && _password.text != _confirm.text) return '비밀번호가 서로 달라요';
    return null;
  }

  Future<void> _submit() async {
    if (_busy) return;
    final problem = _problem();
    if (problem != null) return _show(problem);
    setState(() {
      _busy = true;
      _message = null;
    });
    final cloud = widget.cloud;
    try {
      switch (_step) {
        case _Step.signIn:
          await cloud.signIn(_email.text, _password.text);
          _close();
        case _Step.signUp:
          if (await cloud.signUp(_email.text, _password.text)) return _close();
          _show(
            '확인 메일을 보냈어요. 이 폰에서 메일의 링크를 누르면 앱으로 돌아와 로그인돼요. '
            '다른 기기에서 눌렀다면 로그인 화면에서 로그인해 주세요',
            error: false,
          );
        case _Step.sendCode:
          await cloud.sendResetCode(_email.text);
          if (!mounted) return;
          _go(_Step.reset);
          _show('가입한 이메일이면 인증 코드가 도착해요. 메일이 안 보이면 스팸함도 확인해 주세요', error: false);
        case _Step.reset:
          // 코드는 한 번만 쓸 수 있다. 비밀번호 저장만 실패했으면 코드 없이 다시 시도한다.
          if (!_codeVerified) {
            await cloud.verifyResetCode(_email.text, _code.text);
            _codeVerified = true;
          }
          await cloud.changePassword(_password.text);
          _close();
      }
    } on AuthException catch (e) {
      _show(_authMessage(e));
    } on Exception catch (e) {
      debugPrint('로그인 연결 실패: $e');
      _show('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _passwordField(TextEditingController controller, String label, {required bool last}) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        suffixIcon: IconButton(
          tooltip: _visible ? '비밀번호 숨기기' : '비밀번호 보기',
          icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
          onPressed: () => setState(() => _visible = !_visible),
        ),
      ),
      obscureText: !_visible,
      autofillHints: [_step == _Step.signIn ? AutofillHints.password : AutofillHints.newPassword],
      textInputAction: last ? TextInputAction.done : TextInputAction.next,
      onSubmitted: last ? (_) => _submit() : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (title, intro, action) = switch (_step) {
      _Step.signIn => ('로그인', '폰과 PC에서 같은 계정으로 로그인하세요. 처음 로그인한 기기의 데이터가 기준이 되고, 다음 기기는 그 데이터를 받아요.', '로그인'),
      _Step.signUp => ('가입', '폰과 PC를 맞출 계정을 만들어요.', '가입'),
      _Step.sendCode => ('비밀번호 찾기', '가입한 이메일로 인증 코드를 보내 드려요.', '코드 받기'),
      _Step.reset => ('새 비밀번호', '메일로 받은 인증 코드와 새 비밀번호를 넣어 주세요.', '바꾸기'),
    };
    final newPassword = _step == _Step.signUp || _step == _Step.reset;
    return AlertDialog(
      title: Text(title),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(intro, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 24),
            TextField(
              controller: _email,
              enabled: _step != _Step.reset,
              decoration: const InputDecoration(labelText: '이메일'),
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              textInputAction: _step == _Step.sendCode ? TextInputAction.done : TextInputAction.next,
              onSubmitted: _step == _Step.sendCode ? (_) => _submit() : null,
            ),
            if (_step == _Step.reset)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: TextField(
                  controller: _code,
                  enabled: !_codeVerified,
                  decoration: const InputDecoration(labelText: '인증 코드'),
                  keyboardType: TextInputType.number,
                  autofillHints: const [AutofillHints.oneTimeCode],
                  textInputAction: TextInputAction.next,
                ),
              ),
            if (_step != _Step.sendCode)
              _passwordField(_password, _step == _Step.reset ? '새 비밀번호' : '비밀번호', last: !newPassword),
            if (newPassword) _passwordField(_confirm, '비밀번호 확인', last: true),
            if (_busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Text(
                  _message!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _isError ? theme.colorScheme.error : theme.colorScheme.primary,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                if (_step == _Step.signIn) ...[
                  TextButton(onPressed: _busy ? null : () => _go(_Step.signUp), child: const Text('계정 만들기')),
                  TextButton(onPressed: _busy ? null : () => _go(_Step.sendCode), child: const Text('비밀번호 찾기')),
                ] else if (!_codeVerified)
                  TextButton(onPressed: _busy ? null : () => _go(_Step.signIn), child: const Text('로그인으로 돌아가기')),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : _close, child: const Text('닫기')),
        FilledButton(onPressed: _busy ? null : _submit, child: Text(action)),
      ],
    );
  }
}
