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
            onTap: () => showDialog<void>(context: context, builder: (_) => _LoginDialog(cloud: cloud)),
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

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit({required bool signUp}) async {
    if (_email.text.trim().isEmpty || _password.text.length < 6) {
      setState(() => _message = '이메일과 6자 이상 비밀번호를 넣어 주세요');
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
          setState(() => _message = '확인 메일을 보냈어요. 메일의 링크를 누른 뒤 로그인해 주세요');
          return;
        }
      } else {
        await widget.cloud.signIn(_email.text, _password.text);
      }
      if (mounted) Navigator.pop(context);
    } on AuthException catch (e) {
      setState(() => _message = e.message);
    } on Exception catch (e) {
      setState(() => _message = '연결하지 못했어요: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('기기 간 동기화'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('폰과 PC에서 같은 계정으로 로그인하세요. 처음 로그인한 기기의 데이터가 기준이 되고, 다음 기기는 그 데이터를 받아요.'),
          TextField(
            controller: _email,
            decoration: const InputDecoration(labelText: '이메일'),
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
          ),
          TextField(
            controller: _password,
            decoration: const InputDecoration(labelText: '비밀번호'),
            obscureText: true,
            onSubmitted: (_) => _submit(signUp: false),
          ),
          if (_message != null)
            Padding(padding: const EdgeInsets.only(top: 12), child: Text(_message!)),
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => _submit(signUp: true), child: const Text('가입')),
        FilledButton(onPressed: _busy ? null : () => _submit(signUp: false), child: const Text('로그인')),
      ],
    );
  }
}
