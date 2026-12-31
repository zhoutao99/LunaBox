import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:lunabox/src/backup/webdav_client.dart';

void main() {
  test('WebDAV client uploads, lists and restores the same bytes', () async {
    final context = SecurityContext()
      ..useCertificateChain('test/fixtures/localhost_cert.pem')
      ..usePrivateKey('test/fixtures/localhost_key.pem');
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    final files = <String, List<int>>{};
    final directories = <String>{};
    final expectedAuthorization =
        'Basic ${base64Encode(utf8.encode('alice:secret'))}';
    final directoryPath = '/dav/PasswordVault/';

    server.listen((request) async {
      final response = request.response;
      try {
        if (request.uri.hasQuery || request.uri.hasFragment) {
          response.statusCode = HttpStatus.badRequest;
          await response.close();
          return;
        }
        if (request.headers.value(HttpHeaders.authorizationHeader) !=
            expectedAuthorization) {
          response.statusCode = HttpStatus.unauthorized;
          await response.close();
          return;
        }
        final path = request.uri.path;
        if (request.method == 'MKCOL') {
          response.statusCode = directories.add(path) ? 201 : 405;
          await response.close();
          return;
        }
        if (request.method == 'PROPFIND' && path == directoryPath) {
          final entries = <String>[
            '<d:response><d:href>$directoryPath</d:href>'
                '<d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype>'
                '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
          ];
          for (final entry in files.entries) {
            entries.add(
              '<d:response><d:href>$directoryPath${entry.key}</d:href>'
              '<d:propstat><d:prop>'
              '<d:getcontentlength>${entry.value.length}</d:getcontentlength>'
              '<d:getlastmodified>${HttpDate.format(DateTime.now().toUtc())}</d:getlastmodified>'
              '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
            );
          }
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
          final name = path.substring(directoryPath.length);
          final bytes = <int>[];
          await for (final chunk in request) {
            bytes.addAll(chunk);
          }
          files[name] = bytes;
          response.statusCode = 201;
          await response.close();
          return;
        }
        if (request.method == 'GET' && path.startsWith(directoryPath)) {
          final name = path.substring(directoryPath.length);
          final bytes = files[name];
          if (bytes == null) {
            response.statusCode = 404;
          } else {
            response.statusCode = 200;
            response.add(bytes);
          }
          await response.close();
          return;
        }
        if (request.method == 'DELETE' && path.startsWith(directoryPath)) {
          final name = path.substring(directoryPath.length);
          response.statusCode = files.remove(name) != null
              ? HttpStatus.noContent
              : 404;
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
    final httpClient = IOClient(io);
    final client = WebDavClient(
      WebDavConfig(
        serverUrl: 'https://127.0.0.1:${server.port}/dav/',
        username: 'alice',
        password: 'secret',
        directory: 'PasswordVault',
      ),
      client: httpClient,
    );

    await client.testConnection();
    await expectLater(
      client.deleteBackup('../vault-test.pwb'),
      throwsA(isA<WebDavException>()),
    );
    final payload = Uint8List.fromList(<int>[1, 2, 3, 4, 250]);
    await client.uploadBackup('vault-test.pwb', payload);

    final backups = await client.listBackups();
    expect(backups, hasLength(1));
    expect(backups.single.name, 'vault-test.pwb');
    expect(backups.single.size, payload.length);

    final downloaded = await client.downloadBackup('vault-test.pwb');
    expect(downloaded, payload);

    final secondPayload = Uint8List.fromList(<int>[9, 8, 7]);
    await client.uploadBackup('vault-test-2.pwb', secondPayload);
    expect(await client.listBackups(), hasLength(2));

    await expectLater(
      client.deleteBackup('does-not-exist.pwb'),
      throwsA(isA<WebDavException>()),
    );
    expect(await client.listBackups(), hasLength(2));

    await client.deleteBackup('vault-test.pwb');
    final remaining = await client.listBackups();
    expect(remaining, hasLength(1));
    expect(remaining.single.name, 'vault-test-2.pwb');

    await expectLater(
      client.deleteBackup('vault-test-2.pwb'),
      throwsA(isA<WebDavException>()),
    );
    expect((await client.listBackups()).single.name, 'vault-test-2.pwb');

    httpClient.close();
    await server.close(force: true);
  });
}
