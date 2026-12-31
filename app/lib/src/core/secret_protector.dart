import 'dart:io';

import 'package:flutter/services.dart';

import 'vault_api.dart';

/// Protects small local secrets such as the WebDAV application password.
///
/// - Windows: DPAPI through the Rust FFI bridge.
/// - Android: Android Keystore AES-GCM through the native channel.
class SecretProtector {
  static const MethodChannel _channel = MethodChannel('pwb/native');

  static Future<String> protect(VaultApi api, String value) async {
    if (Platform.isWindows) {
      final result = await api.call(<String, Object?>{
        'op': 'protect_secret',
        'value': value,
      }, runInIsolate: false);
      return result['protected'] as String;
    }
    if (Platform.isAndroid) {
      final result = await _channel.invokeMethod<String>(
        'protectSecret',
        <String, Object?>{'value': value},
      );
      if (result == null) {
        throw StateError('Android Keystore returned no protected secret.');
      }
      return result;
    }
    throw UnsupportedError('No secure local secret store on this platform.');
  }

  static Future<String?> unprotect(VaultApi api, String protected) async {
    if (Platform.isWindows) {
      try {
        final result = await api.call(<String, Object?>{
          'op': 'unprotect_secret',
          'protected': protected,
        }, runInIsolate: false);
        return result['value'] as String?;
      } on VaultApiException catch (error) {
        if (error.code == 'secret_error' || error.code == 'invalid_request') {
          return null;
        }
        rethrow;
      }
    }
    if (Platform.isAndroid) {
      try {
        return await _channel.invokeMethod<String>(
          'unprotectSecret',
          <String, Object?>{'protected': protected},
        );
      } on PlatformException catch (error) {
        if (error.code.startsWith('secret_')) {
          return null;
        }
        rethrow;
      }
    }
    throw UnsupportedError('No secure local secret store on this platform.');
  }
}
