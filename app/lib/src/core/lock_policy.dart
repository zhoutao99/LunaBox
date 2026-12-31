import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

enum LockPolicy { convenience, balanced, strict }

const List<int> lockTimeoutOptions = <int>[60, 300, 600, 1800, 3600];
const int defaultBalancedLockTimeoutSeconds = 1800;

String lockPolicyStorageName(LockPolicy policy) {
  return switch (policy) {
    LockPolicy.convenience => 'convenience',
    LockPolicy.balanced => 'balanced',
    LockPolicy.strict => 'strict',
  };
}

LockPolicy? lockPolicyFromStorage(String? value) {
  return switch (value) {
    'convenience' => LockPolicy.convenience,
    'balanced' => LockPolicy.balanced,
    'strict' => LockPolicy.strict,
    _ => null,
  };
}

extension LockPolicyPresentation on LockPolicy {
  String get label {
    return switch (this) {
      LockPolicy.convenience => '便捷',
      LockPolicy.balanced => '平衡',
      LockPolicy.strict => '严格',
    };
  }

  String get description {
    return switch (this) {
      LockPolicy.convenience =>
        '应用运行期间跟随系统会话：系统解锁后保持已解锁状态，不因失去焦点或最小化自动锁定。手动锁定仍然生效。',
      LockPolicy.balanced => '离开应用后在设定时间内返回无需再次输入主密码；超过时间自动锁定。',
      LockPolicy.strict => '失去焦点或进入后台时立即锁定。',
    };
  }
}

String lockTimeoutLabel(int seconds) {
  return switch (seconds) {
    60 => '1 分钟',
    300 => '5 分钟',
    600 => '10 分钟',
    1800 => '30 分钟',
    3600 => '1 小时',
    _ => '$seconds 秒',
  };
}

class LockSettings {
  const LockSettings({
    this.policy = LockPolicy.balanced,
    this.balancedTimeoutSeconds = defaultBalancedLockTimeoutSeconds,
  });

  final LockPolicy policy;
  final int balancedTimeoutSeconds;
}

class LockSettingsStore {
  static const String fileName = 'lock_settings.json';

  static Future<LockSettings> load(String supportDirectory) async {
    final file = File(p.join(supportDirectory, fileName));
    if (!await file.exists()) return const LockSettings();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return const LockSettings();
      final policy =
          lockPolicyFromStorage(decoded['policy'] as String?) ??
          LockPolicy.balanced;
      final rawTimeout = decoded['balanced_timeout_seconds'];
      final timeout =
          rawTimeout is int && lockTimeoutOptions.contains(rawTimeout)
          ? rawTimeout
          : defaultBalancedLockTimeoutSeconds;
      return LockSettings(policy: policy, balancedTimeoutSeconds: timeout);
    } catch (_) {
      return const LockSettings();
    }
  }

  static Future<void> save(
    String supportDirectory,
    LockSettings settings,
  ) async {
    final file = File(p.join(supportDirectory, fileName));
    await file.writeAsString(
      jsonEncode(<String, Object?>{
        'version': 1,
        'policy': lockPolicyStorageName(settings.policy),
        'balanced_timeout_seconds': settings.balancedTimeoutSeconds,
      }),
      flush: true,
    );
  }
}
