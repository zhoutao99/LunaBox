import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

class WebDavConfig {
  WebDavConfig({
    required this.serverUrl,
    required this.username,
    required this.password,
    required this.directory,
  });

  final String serverUrl;
  final String username;
  final String password;
  final String directory;
}

class WebDavBackup {
  const WebDavBackup({
    required this.name,
    required this.size,
    required this.modified,
  });

  final String name;
  final int size;
  final DateTime? modified;
}

class WebDavException implements Exception {
  WebDavException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      statusCode == null ? message : '$message (HTTP $statusCode)';
}

class WebDavClient {
  WebDavClient(this.config, {http.Client? client}) : _injectedClient = client {
    final parsed = Uri.tryParse(config.serverUrl.trim());
    if (parsed == null || parsed.host.isEmpty) {
      throw WebDavException('WebDAV 地址无效。');
    }
    if (parsed.scheme != 'https') {
      throw WebDavException('WebDAV 必须使用 HTTPS，避免账号和密码在传输中泄露。');
    }
  }

  final WebDavConfig config;
  final http.Client? _injectedClient;

  Uri get _baseUri {
    final parsed = Uri.parse(config.serverUrl.trim());
    final path = parsed.path.endsWith('/') ? parsed.path : '${parsed.path}/';
    // Strip any empty query/fragment markers. Some WebDAV servers (notably
    // Jianguoyun) reject URLs ending in "/?#" with HTTP 400.
    return Uri.parse(parsed.origin).replace(path: path);
  }

  List<String> get _directorySegments => config.directory
      .split('/')
      .map((segment) => segment.trim())
      .where((segment) => segment.isNotEmpty)
      .toList(growable: false);

  Uri get _directoryUri {
    final base = _baseUri;
    final suffix = _directorySegments
        .map((segment) => '${Uri.encodeComponent(segment)}/')
        .join();
    return base.replace(path: '${base.path}$suffix');
  }

  Uri _fileUri(String name) {
    final directory = _directoryUri;
    return directory.replace(
      path: '${directory.path}${Uri.encodeComponent(name)}',
    );
  }

  String? get _authorization {
    if (config.username.isEmpty && config.password.isEmpty) return null;
    final token = base64Encode(
      utf8.encode('${config.username}:${config.password}'),
    );
    return 'Basic $token';
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    Map<String, String>? headers,
    List<int>? body,
  }) async {
    final request = http.Request(method, uri);
    request.headers.addAll(headers ?? const <String, String>{});
    final authorization = _authorization;
    if (authorization != null) {
      request.headers['Authorization'] = authorization;
    }
    if (body != null) {
      request.bodyBytes = body;
    }
    final client = _injectedClient ?? http.Client();
    try {
      final streamed = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      return await http.Response.fromStream(streamed)
          .timeout(const Duration(seconds: 30));
    } on SocketException catch (error) {
      throw WebDavException('网络连接失败：${error.message}');
    } on HttpException catch (error) {
      throw WebDavException('HTTP 连接失败：${error.message}');
    } finally {
      if (_injectedClient == null) {
        client.close();
      }
    }
  }

  Future<void> ensureDirectory() async {
    var current = _baseUri;
    for (final segment in _directorySegments) {
      current = current.replace(
        path: '${current.path}${Uri.encodeComponent(segment)}/',
      );

      // Check first instead of inferring existence from MKCOL status codes.
      // Some providers return 405 or 400 for an existing collection, while
      // others return 301/302. A read-only PROPFIND probe avoids treating any
      // of those as a hard failure.
      final probe = await _send(
        'PROPFIND',
        current,
        headers: const <String, String>{
          'Depth': '0',
          'Content-Type': 'application/xml; charset=utf-8',
        },
        body: utf8.encode(_propfindBody),
      );
      if (probe.statusCode == 207 || probe.statusCode == 200) {
        continue;
      }
      if (probe.statusCode != 404) {
        throw WebDavException(
          '无法访问 WebDAV 目录，请检查地址、权限和目录状态。',
          statusCode: probe.statusCode,
        );
      }

      final response = await _send('MKCOL', current);
      if (<int>[200, 201, 204, 405].contains(response.statusCode)) {
        continue;
      }
      if (<int>[301, 302, 400, 405].contains(response.statusCode)) {
        // A concurrent creator or a provider-specific "already exists"
        // response: verify that the directory is actually addressable.
        final verify = await _send(
          'PROPFIND',
          current,
          headers: const <String, String>{
            'Depth': '0',
            'Content-Type': 'application/xml; charset=utf-8',
          },
          body: utf8.encode(_propfindBody),
        );
        if (verify.statusCode == 207 || verify.statusCode == 200) {
          continue;
        }
      }
      throw WebDavException(
        '无法创建 WebDAV 目录，请检查地址、权限和剩余空间。',
        statusCode: response.statusCode,
      );
    }
  }

  Future<void> testConnection() async {
    await ensureDirectory();
    await listBackups(ensureParent: false);
  }

  Future<List<WebDavBackup>> listBackups({bool ensureParent = true}) async {
    if (ensureParent) await ensureDirectory();
    final response = await _send(
      'PROPFIND',
      _directoryUri,
      headers: const <String, String>{
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      },
      body: utf8.encode(_propfindBody),
    );
    if (response.statusCode != 207 && response.statusCode != 200) {
      throw WebDavException(
        '无法读取 WebDAV 备份列表。',
        statusCode: response.statusCode,
      );
    }

    final document = XmlDocument.parse(
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
    final backups = <WebDavBackup>[];
    for (final element in document.descendants.whereType<XmlElement>()) {
      if (element.name.local != 'response') continue;
      final href = _firstDescendantText(element, 'href');
      if (href == null || href.trim().isEmpty) continue;
      final decoded = Uri.tryParse(href.trim());
      if (decoded == null) continue;
      if (href.trim().endsWith('/')) continue;
      final name = decoded.pathSegments.isEmpty
          ? ''
          : Uri.decodeComponent(decoded.pathSegments.last);
      if (!name.toLowerCase().endsWith('.pwb')) continue;
      final size =
          int.tryParse(
            _firstDescendantText(element, 'getcontentlength')?.trim() ?? '',
          ) ??
          0;
      DateTime? modified;
      final modifiedText = _firstDescendantText(element, 'getlastmodified');
      if (modifiedText != null) {
        try {
          modified = HttpDate.parse(modifiedText.trim());
        } catch (_) {
          modified = null;
        }
      }
      backups.add(WebDavBackup(name: name, size: size, modified: modified));
    }
    backups.sort((a, b) {
      final aTime = a.modified;
      final bTime = b.modified;
      if (aTime != null && bTime != null) return bTime.compareTo(aTime);
      if (aTime != null) return -1;
      if (bTime != null) return 1;
      return b.name.compareTo(a.name);
    });
    return backups;
  }

  Future<void> uploadBackup(
    String name,
    Uint8List bytes, {
    bool ensureParent = true,
  }) async {
    if (ensureParent) await ensureDirectory();
    final response = await _send(
      'PUT',
      _fileUri(name),
      headers: const <String, String>{
        'Content-Type': 'application/octet-stream',
      },
      body: bytes,
    );
    if (!<int>[200, 201, 204].contains(response.statusCode)) {
      throw WebDavException(
        '上传备份失败，请检查 WebDAV 权限和剩余空间。',
        statusCode: response.statusCode,
      );
    }
  }

  Future<Uint8List> downloadBackup(String name) async {
    final response = await _send('GET', _fileUri(name));
    if (response.statusCode != 200) {
      throw WebDavException(
        '下载备份失败，文件可能已被删除。',
        statusCode: response.statusCode,
      );
    }
    return response.bodyBytes;
  }

  /// Internal sync snapshots are disposable transport files. They use their
  /// own `sync-` prefix so they never appear in the manual backup list.
  Future<void> deleteSyncSnapshot(String name) async {
    if (!isSyncSnapshotName(name) ||
        name.contains('/') ||
        name.contains('\\') ||
        name == '.' ||
        name == '..' ||
        name.length != name.trim().length) {
      throw WebDavException('同步快照文件名无效，已拒绝删除。');
    }
    final response = await _send('DELETE', _fileUri(name));
    if (response.statusCode != 200 &&
        response.statusCode != 204 &&
        response.statusCode != 404) {
      throw WebDavException(
        '清理旧同步快照失败，请检查权限或稍后重试。',
        statusCode: response.statusCode,
      );
    }
  }

  /// Deletes a backup after a fresh online listing proves that the target
  /// exists and that at least one other backup will remain.
  Future<void> deleteBackup(String name) async {
    if (name.isEmpty ||
        name.contains('/') ||
        name.contains('\\') ||
        name == '.' ||
        name == '..' ||
        !name.toLowerCase().endsWith('.pwb')) {
      throw WebDavException('备份文件名无效，已拒绝删除。');
    }
    final latest = await listBackups();
    if (latest.length < 2) {
      throw WebDavException('至少保留 1 份云端备份；当前只有 ${latest.length} 份，无法删除。');
    }
    if (!latest.any((backup) => backup.name == name)) {
      throw WebDavException('要删除的备份已不存在，云端列表可能已更新。');
    }
    final response = await _send('DELETE', _fileUri(name));
    if (!<int>[200, 204].contains(response.statusCode)) {
      throw WebDavException(
        '删除云端备份失败，请检查权限或稍后重试。',
        statusCode: response.statusCode,
      );
    }
  }
}

bool isSyncSnapshotName(String name) =>
    name.startsWith('sync-') && name.toLowerCase().endsWith('.pwb');

const String _propfindBody = '''<?xml version="1.0" encoding="utf-8" ?>
<d:propfind xmlns:d="DAV:">
  <d:prop>
    <d:getlastmodified/>
    <d:getcontentlength/>
  </d:prop>
</d:propfind>''';

String? _firstDescendantText(XmlElement element, String localName) {
  for (final child in element.descendants.whereType<XmlElement>()) {
    if (child.name.local == localName) return child.innerText;
  }
  return null;
}
