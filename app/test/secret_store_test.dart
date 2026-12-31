import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:lunabox/src/backup/webdav_client.dart';
import 'package:lunabox/src/backup/webdav_config_store.dart';
import 'package:lunabox/src/core/vault_controller.dart';

void main() {
  test(
    'platform secret store persists the WebDAV password without plaintext',
    () async {
      if (!Platform.isWindows) return;
      final controller = VaultController();
      await controller.initialize();

      const plain = 's3cret-密码';
      final protected = await controller.protectSecret(plain);
      expect(protected, isNot(contains('s3cret')));
      expect(await controller.unprotectSecret(protected), plain);

      final support = p.dirname(controller.vaultPath!);
      final config = WebDavConfig(
        serverUrl: 'https://example.test/dav/',
        username: 'alice',
        password: plain,
        directory: 'PasswordVault',
      );
      await WebDavConfigStore.save(
        support,
        config,
        protectedPassword: protected,
      );
      final raw = await File(p.join(support, 'webdav.json')).readAsString();
      expect(raw, isNot(contains('s3cret')));
      expect(raw, contains('password_protected'));

      final loaded = await WebDavConfigStore.load(support);
      expect(loaded.serverUrl, 'https://example.test/dav/');
      expect(loaded.username, 'alice');
      expect(loaded.directory, 'PasswordVault');
      expect(loaded.password, isEmpty);

      final token = await WebDavConfigStore.readProtectedPassword(support);
      expect(token, protected);
      expect(await controller.unprotectSecret(token!), plain);
    },
  );
}
