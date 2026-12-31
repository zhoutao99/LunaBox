class WindowsHelloEnvelope {
  const WindowsHelloEnvelope({
    required this.vaultId,
    required this.protectedDeviceKey,
    required this.wrappedVaultKey,
  });

  final String vaultId;

  /// Base64-encoded device key protected by Windows DPAPI.
  final String protectedDeviceKey;

  final Map<String, dynamic> wrappedVaultKey;

  factory WindowsHelloEnvelope.fromJson(Map<String, dynamic> json) {
    return WindowsHelloEnvelope(
      vaultId: json['vault_id'] as String,
      protectedDeviceKey: json['protected_device_key'] as String,
      wrappedVaultKey: Map<String, dynamic>.from(
        json['wrapped_vault_key'] as Map,
      ),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'version': 1,
      'vault_id': vaultId,
      'protected_device_key': protectedDeviceKey,
      'wrapped_vault_key': wrappedVaultKey,
    };
  }
}
