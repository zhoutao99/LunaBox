import 'dart:io';

import 'package:flutter/services.dart';

class BiometricEnrollment {
  const BiometricEnrollment({required this.iv, required this.ciphertext});

  final String iv;
  final String ciphertext;
}

class BiometricEnvelope {
  const BiometricEnvelope({
    required this.vaultId,
    required this.alias,
    required this.deviceKeyIv,
    required this.deviceKeyCiphertext,
    required this.wrappedVaultKey,
  });

  final String vaultId;
  final String alias;
  final String deviceKeyIv;
  final String deviceKeyCiphertext;
  final Map<String, dynamic> wrappedVaultKey;

  factory BiometricEnvelope.fromJson(Map<String, dynamic> json) {
    return BiometricEnvelope(
      vaultId: json['vault_id'] as String,
      alias: json['alias'] as String,
      deviceKeyIv: json['device_key_iv'] as String,
      deviceKeyCiphertext: json['device_key_ciphertext'] as String,
      wrappedVaultKey: Map<String, dynamic>.from(
        json['wrapped_vault_key'] as Map,
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'version': 1,
      'vault_id': vaultId,
      'alias': alias,
      'device_key_iv': deviceKeyIv,
      'device_key_ciphertext': deviceKeyCiphertext,
      'wrapped_vault_key': wrappedVaultKey,
    };
  }
}

class BiometricService {
  static const MethodChannel _channel = MethodChannel('pwb/native');

  static Future<bool> isAvailable() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('biometricAvailable') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<BiometricEnrollment> enroll(
    String alias,
    Uint8List deviceKey,
  ) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'biometricEnroll',
      <String, Object?>{'alias': alias, 'deviceKey': deviceKey},
    );
    if (result == null) {
      throw PlatformException(
        code: 'biometric_enroll_failed',
        message: 'The device did not return a biometric envelope.',
      );
    }
    return BiometricEnrollment(
      iv: result['iv'] as String,
      ciphertext: result['ciphertext'] as String,
    );
  }

  static Future<Uint8List> unlock(
    String alias,
    String iv,
    String ciphertext,
  ) async {
    final result = await _channel.invokeMethod<Uint8List>(
      'biometricUnlock',
      <String, Object?>{'alias': alias, 'iv': iv, 'ciphertext': ciphertext},
    );
    if (result == null) {
      throw PlatformException(
        code: 'biometric_unlock_failed',
        message: 'The device did not return the wrapped key.',
      );
    }
    return result;
  }

  static Future<void> delete(String alias) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('biometricDelete', <String, Object?>{
        'alias': alias,
      });
    } on PlatformException {
      // Best effort cleanup.
    } on MissingPluginException {
      // Not available on this build.
    }
  }
}
