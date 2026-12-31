import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'webdav_client.dart';

/// Persists WebDAV connection settings.
///
/// The password is never stored in clear text. Callers protect it with the
/// platform secure store (Windows DPAPI or Android Keystore) and pass the
/// opaque token here.
class WebDavConfigStore {
  static File _file(String supportDirectory) =>
      File(p.join(supportDirectory, 'webdav.json'));

  static Future<WebDavConfig> load(String supportDirectory) async {
    final decoded = await _readJson(supportDirectory);
    return WebDavConfig(
      serverUrl: decoded['server_url'] as String? ?? '',
      username: decoded['username'] as String? ?? '',
      password: '',
      directory: decoded['directory'] as String? ?? 'PasswordVault',
    );
  }

  static Future<String?> readProtectedPassword(String supportDirectory) async {
    final decoded = await _readJson(supportDirectory);
    final value = decoded['password_protected'];
    return value is String && value.isNotEmpty ? value : null;
  }

  static Future<void> save(
    String supportDirectory,
    WebDavConfig config, {
    String? protectedPassword,
  }) async {
    final data = <String, Object?>{
      'server_url': config.serverUrl,
      'username': config.username,
      'directory': config.directory,
    };
    if (protectedPassword != null && protectedPassword.isNotEmpty) {
      data['password_protected'] = protectedPassword;
    }
    await _file(supportDirectory).writeAsString(jsonEncode(data), flush: true);
  }

  static Future<Map<String, dynamic>> _readJson(String supportDirectory) async {
    final file = _file(supportDirectory);
    if (!await file.exists()) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }
}
