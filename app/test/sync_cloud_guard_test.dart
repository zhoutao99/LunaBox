import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:lunabox/src/backup/sync_naming.dart';
import 'package:lunabox/src/backup/webdav_client.dart';
import 'package:lunabox/src/backup/webdav_config_store.dart';
import 'package:lunabox/src/core/vault_api.dart';
import 'package:lunabox/src/core/vault_controller.dart';
import 'package:path/path.dart' as p;

const _password = 'correct horse battery staple';

class _LocalhostCertificateOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.badCertificateCallback = (certificate, host, port) =>
        host == '127.0.0.1';
    return client;
  }
}

void main() {
  test(
    'first sync refuses a directory that belongs to another password library',
    () async {
      if (!Platform.isWindows) return;

      const directoryPath = '/dav/PasswordVault/';
      final files = <String, Uint8List>{};
      final modified = <String, DateTime>{};
      final context = SecurityContext()
        ..useCertificateChain('test/fixtures/localhost_cert.pem')
        ..usePrivateKey('test/fixtures/localhost_key.pem');
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      server.listen((request) async {
        final response = request.response;
        try {
          final path = request.uri.path;
          if (request.method == 'PROPFIND') {
            if (path != directoryPath) {
              response.statusCode = 404;
              await response.close();
              return;
            }
            final entries = <String>[
              '<d:response><d:href>$directoryPath</d:href>'
                  '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype>'
                  '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
              for (final name in files.keys)
                '<d:response><d:href>$directoryPath$name</d:href>'
                    '<d:propstat><d:prop>'
                    '<d:getcontentlength>${files[name]!.length}</d:getcontentlength>'
                    '<d:getlastmodified>${HttpDate.format(modified[name] ?? DateTime.now().toUtc())}</d:getlastmodified>'
                    '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
            ];
            response.statusCode = 207;
            response.headers.contentType = ContentType(
              'application',
              'xml',
              charset: 'utf-8',
            );
            response.write(
              '<?xml version="1.0" encoding="utf-8"?>'
              '<d:multistatus xmlns:d="DAV:">${entries.join()}</d:multistatus>',
            );
            await response.close();
            return;
          }
          if (request.method == 'PUT' && path.startsWith(directoryPath)) {
            final name = Uri.decodeComponent(
              path.substring(directoryPath.length),
            );
            final bytes = <int>[];
            await for (final chunk in request) {
              bytes.addAll(chunk);
            }
            files[name] = Uint8List.fromList(bytes);
            modified[name] = DateTime.now().toUtc();
            response.statusCode = HttpStatus.created;
            await response.close();
            return;
          }
          if (request.method == 'GET' && path.startsWith(directoryPath)) {
            final name = Uri.decodeComponent(
              path.substring(directoryPath.length),
            );
            final bytes = files[name];
            if (bytes == null) {
              response.statusCode = HttpStatus.notFound;
            } else {
              response.statusCode = HttpStatus.ok;
              response.add(bytes);
            }
            await response.close();
            return;
          }
          if (request.method == 'DELETE' && path.startsWith(directoryPath)) {
            final name = Uri.decodeComponent(
              path.substring(directoryPath.length),
            );
            response.statusCode = files.remove(name) != null
                ? HttpStatus.noContent
                : HttpStatus.notFound;
            await response.close();
            return;
          }
          if (request.method == 'MKCOL') {
            response.statusCode = HttpStatus.created;
            await response.close();
            return;
          }
          response.statusCode = 404;
          await response.close();
        } catch (_) {
          response.statusCode = 500;
          await response.close();
        }
      });

      final io = HttpClient()
        ..badCertificateCallback = (certificate, host, port) =>
            host == '127.0.0.1';
      final directHttp = IOClient(io);
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = _LocalhostCertificateOverrides();
      addTearDown(() async {
        HttpOverrides.global = previousOverrides;
        directHttp.close();
        await server.close(force: true);
      });

      final supportController = VaultController();
      addTearDown(supportController.lock);
      await supportController.initialize();
      await supportController.createVault(_password);
      final localVaultId = supportController.snapshot!.vaultId;

      final api = await VaultApi.create();
      final foreign = await api.call(<String, Object?>{
        'op': 'create_vault',
        'password': _password,
      });
      final foreignId = foreign['vault_id'] as String;
      final foreignBytes = Uint8List.fromList(
        base64Decode(foreign['bytes'] as String),
      );
      await api.call(<String, Object?>{
        'op': 'lock',
        'session_id': foreign['session_id'],
      });
      expect(localVaultId, isNot(foreignId));

      final directClient = WebDavClient(
        WebDavConfig(
          serverUrl: 'https://127.0.0.1:${server.port}/dav/',
          username: 'alice',
          password: 'secret',
          directory: 'PasswordVault',
        ),
        client: directHttp,
      );
      final foreignSyncName =
          '${syncSnapshotPrefixForVault(foreignId)}1234567890.pwb';
      await directClient.uploadBackup(foreignSyncName, foreignBytes);

      final supportDirectory = p.dirname(supportController.vaultPath!);
      final protectedPassword = await supportController.protectSecret('secret');
      await WebDavConfigStore.save(
        supportDirectory,
        WebDavConfig(
          serverUrl: 'https://127.0.0.1:${server.port}/dav/',
          username: 'alice',
          password: 'secret',
          directory: 'PasswordVault',
        ),
        protectedPassword: protectedPassword,
      );

      await supportController.syncManager.syncNowManual();
      expect(
        supportController.syncManager.lastError,
        contains('云端目录已属于另一个密码库'),
      );
      final ownPrefix = syncSnapshotPrefixForVault(localVaultId);
      expect(files.keys.where((name) => name.startsWith(ownPrefix)), isEmpty);

      files.remove(foreignSyncName);
      final foreignManualName = 'lunabox-foreign-library.pwb';
      await directClient.uploadBackup(foreignManualName, foreignBytes);
      await supportController.syncManager.syncNowManual();
      expect(
        supportController.syncManager.lastError,
        contains('云端目录已属于另一个密码库'),
      );
      expect(files.keys.toList(), <String>[foreignManualName]);
      expect(files.keys.where((name) => name.startsWith(ownPrefix)), isEmpty);
    },
    skip:
        Platform.environment['LUNABOX_APPDATA'] == null ||
        Platform.environment['LUNABOX_APPDATA']!.isEmpty,
  );
}
