import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../../data/repositories/cloud_sync_repository.dart';
import '../../../core/widgets.dart';
import 'login_dialog.dart';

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
              builder: (_) => LoginDialog(cloud: cloud),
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
