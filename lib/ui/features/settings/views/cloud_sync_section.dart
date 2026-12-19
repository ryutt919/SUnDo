import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;

import '../../../../data/repositories/cloud_sync_repository.dart';
import '../../../core/widgets.dart';

/// 설정의 "기기 간 동기화": 폰과 PC가 같은 계정으로 로그인하면 루틴과 투두가 맞춰진다.
class CloudSyncSection extends StatelessWidget {
  const CloudSyncSection({super.key});

  @override
  Widget build(BuildContext context) {
    final cloud = context.watch<CloudSyncRepository>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('기기 간 동기화'),
        if (!cloud.signedIn)
          ListTile(
            title: const Text('로그인해서 폰과 PC 맞추기'),
            subtitle: const Text('같은 계정으로 로그인한 기기끼리 루틴, 기록, 투두가 바로 맞춰져요'),
            trailing: const Icon(Icons.login),
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => _LoginDialog(cloud: cloud),
            ),
          )
        else ...[
          ListTile(
            title: Text(cloud.email!),
            subtitle: Text(_status(cloud)),
            trailing: cloud.busy
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync),
            onTap: cloud.busy ? null : cloud.sync,
          ),
          ListTile(
            title: const Text('로그아웃'),
            subtitle: const Text('이 기기의 데이터는 그대로 남아요'),
            trailing: const Icon(Icons.logout),
            onTap: () async {
              if (!await confirmDialog(context, '동기화를 멈추고 로그아웃할까요?', ok: '로그아웃')) return;
              await cloud.signOut();
            },
          ),
        ],
      ],
    );
  }

  static String _status(CloudSyncRepository c) {
    if (c.lastError != null) return '동기화 실패: 연결을 확인해 주세요. 눌러서 다시 시도';
    final t = c.lastSyncedAt;
    if (t == null) return '맞추는 중';
    String two(int v) => v.toString().padLeft(2, '0');
    return '마지막 동기화 ${two(t.hour)}:${two(t.minute)}:${two(t.second)}. 눌러서 지금 맞추기';
  }
}

class _LoginDialog extends StatefulWidget {
  const _LoginDialog({required this.cloud});
  final CloudSyncRepository cloud;

  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<_LoginDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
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
    if (widget.cloud.signedIn) _close();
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
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _show(String message, {bool error = true}) => setState(() {
    _message = message;
    _isError = error;
  });

  /// Supabase가 영어로 주는 흔한 오류를 우리말로 바꾼다. 모르는 오류는 원문을 보여 준다.
  static String _authMessage(AuthException e) {
    final m = e.message.toLowerCase();
    if (m.contains('invalid login credentials')) return '이메일 또는 비밀번호가 맞지 않아요';
    if (m.contains('email not confirmed')) return '아직 메일 인증 전이에요. 받은 메일의 링크를 먼저 눌러 주세요';
    if (m.contains('already registered')) return '이미 가입한 이메일이에요. 로그인을 눌러 주세요';
    if (m.contains('rate limit')) return '잠시 뒤에 다시 시도해 주세요';
    if (m.contains('password')) return '비밀번호를 확인해 주세요 (${e.message})';
    return e.message;
  }

  Future<void> _submit({required bool signUp}) async {
    if (_email.text.trim().isEmpty || _password.text.length < 6) {
      _show('이메일과 6자 이상 비밀번호를 넣어 주세요');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (signUp) {
        final ready = await widget.cloud.signUp(_email.text, _password.text);
        if (!ready) {
          _show(
            '확인 메일을 보냈어요. 이 폰에서 메일의 링크를 누르면 앱으로 돌아와 로그인돼요. '
            '다른 기기에서 눌렀다면 여기서 로그인을 눌러 주세요',
            error: false,
          );
          return;
        }
      } else {
        await widget.cloud.signIn(_email.text, _password.text);
      }
      _close();
    } on AuthException catch (e) {
      _show(_authMessage(e));
    } on Exception catch (e) {
      debugPrint('로그인 연결 실패: $e');
      _show('서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('기기 간 동기화'),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '폰과 PC에서 같은 계정으로 로그인하세요. 처음 로그인한 기기의 데이터가 기준이 되고, 다음 기기는 그 데이터를 받아요.',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            TextField(
              controller: _email,
              decoration: const InputDecoration(labelText: '이메일'),
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _password,
              decoration: const InputDecoration(labelText: '비밀번호'),
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              onSubmitted: (_) => _submit(signUp: false),
            ),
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
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => _submit(signUp: true), child: const Text('가입')),
        FilledButton(onPressed: _busy ? null : () => _submit(signUp: false), child: const Text('로그인')),
      ],
    );
  }
}
