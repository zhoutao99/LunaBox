import 'package:flutter/services.dart';

String formatDateTime(int unixSeconds) {
  if (unixSeconds <= 0) return '—';
  final date = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)} '
      '${two(date.hour)}:${two(date.minute)}';
}

String backupFileName() {
  final now = DateTime.now();
  String two(int value) => value.toString().padLeft(2, '0');
  return 'lunabox-${now.year}${two(now.month)}${two(now.day)}-'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}'
      '${now.millisecond.toString().padLeft(3, '0')}.pwb';
}

/// Formats a WebDAV timestamp in the device's local timezone.
String formatBackupTime(DateTime? date) {
  if (date == null) return '时间未知';
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}

String friendlyError(Object error) {
  final message = error.toString();
  if (message.contains('authentication_failed')) {
    return '密码不正确，或文件已损坏。';
  }
  if (message.contains('invalid_recovery_code')) {
    return '恢复密钥不正确，请检查空格和字符。';
  }
  if (message.contains('invalid_format')) {
    return '这不是有效的 PWB 备份文件。';
  }
  if (message.contains('invalid_input')) {
    return message.replaceFirst(RegExp(r'^.*invalid input:\s*'), '');
  }
  if (message.contains('native_unavailable')) {
    return '无法加载本地安全核心，请确认应用包含 pwb_ffi 动态库。';
  }
  if (message.contains('invalid_request')) {
    return '请求参数无效。';
  }
  if (error is PlatformException) {
    return switch (error.code) {
      'cancelled' => '已取消指纹验证。',
      'locked_out' => '指纹尝试次数过多，请稍后再试或使用主密码。',
      'locked_out_permanent' => '指纹已锁定，请使用主密码。',
      'biometric_unavailable' => '当前设备不支持强指纹识别，或尚未录入指纹。',
      'key_invalidated' || 'biometric_key_missing' => '指纹密钥已失效，请重新用主密码启用。',
      'biometric_enroll_failed' || 'biometric_crypto_failed' => '指纹绑定失败，请重试。',
      'windows_hello_cancelled' => '已取消 Windows PIN 验证。',
      'windows_hello_unavailable' =>
        '当前 Windows 用户未配置可用的 Windows Hello PIN，或 Windows Hello 不可用。',
      'windows_hello_busy' => 'Windows Hello 正忙，请稍后重试。',
      'windows_hello_key_invalidated' => 'Windows PIN 密钥已失效，请使用主密码解锁后重新启用。',
      'windows_hello_not_foreground' => '请让 LunaBox 窗口保持在前台后重试 Windows PIN 验证。',
      'windows_hello_locked_out' => 'Windows PIN 尝试次数过多，请稍后再试或使用主密码。',
      'windows_hello_failed' => 'Windows PIN 验证失败，请重试或使用主密码。',
      _ => error.message ?? '操作失败。',
    };
  }
  return message.replaceFirst(RegExp(r'^.*VaultApiException\([^)]*\):\s*'), '');
}
