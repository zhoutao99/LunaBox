import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class AppPaths {
  static const MethodChannel _channel = MethodChannel('pwb/native');
  static const String appDataDirectoryName = 'LunaBox';
  static const String legacyAppDataDirectoryName = 'PWB Vault';
  static const String vaultFileName = 'lunabox.pwb';
  static const String legacyVaultFileName = 'vault.pwb';

  static Future<String> supportDirectory() async {
    if (Platform.isWindows) {
      final override =
          Platform.environment['LUNABOX_APPDATA'] ??
          Platform.environment['PWB_APPDATA'];
      final candidates = <String>[
        if (override != null && override.isNotEmpty) override,
        if (override == null || override.isEmpty)
          Platform.environment['APPDATA'] ?? '',
        if (override == null || override.isEmpty)
          Platform.environment['LOCALAPPDATA'] ?? '',
        if (override == null || override.isEmpty)
          Platform.environment['USERPROFILE'] ?? '',
        if (override == null || override.isEmpty) Directory.current.path,
      ].where((candidate) => candidate.isNotEmpty).toList(growable: false);

      Object? lastError;
      for (final base in candidates) {
        try {
          final directory = await _prepareDirectory(base);
          return directory.path;
        } catch (error) {
          lastError = error;
        }
      }
      throw StateError('No writable app data directory: $lastError');
    }

    if (Platform.isAndroid) {
      final filesDirectory = await _channel.invokeMethod<String>('getFilesDir');
      if (filesDirectory == null || filesDirectory.isEmpty) {
        throw StateError('Android files directory is unavailable.');
      }
      final directory = await _prepareDirectory(filesDirectory);
      return directory.path;
    }

    if (Platform.isLinux || Platform.isMacOS) {
      final home = Platform.environment['HOME'] ?? Directory.current.path;
      final directory = await _prepareDirectory(
        home,
        name: '.lunabox',
        legacyName: '.pwb_vault',
      );
      return directory.path;
    }

    throw UnsupportedError('Unsupported platform for local vault storage.');
  }

  static Future<Directory> _prepareDirectory(
    String base, {
    String name = appDataDirectoryName,
    String legacyName = legacyAppDataDirectoryName,
  }) async {
    final target = Directory(p.join(base, name));
    final legacy = Directory(p.join(base, legacyName));
    final targetExists = await target.exists();
    final legacyExists = await legacy.exists();

    if (!targetExists && legacyExists) {
      try {
        await legacy.rename(target.path);
      } catch (_) {
        await _copyDirectory(legacy, target);
      }
    } else if (targetExists && legacyExists) {
      // A previous migration may have been interrupted. Copy missing files
      // without overwriting anything already in the new directory.
      await _copyMissingFiles(legacy, target);
    }

    await target.create(recursive: true);
    await _migrateVaultFileNames(target);
    return target;
  }

  static Future<void> _migrateVaultFileNames(Directory directory) async {
    await _renameIfMissing(directory, legacyVaultFileName, vaultFileName);
    await _renameIfMissing(
      directory,
      '$legacyVaultFileName.pre-restore',
      '$vaultFileName.pre-restore',
    );
  }

  static Future<void> _renameIfMissing(
    Directory directory,
    String legacyName,
    String newName,
  ) async {
    final legacy = File(p.join(directory.path, legacyName));
    final target = File(p.join(directory.path, newName));
    if (!await target.exists() && await legacy.exists()) {
      try {
        await legacy.rename(target.path);
      } catch (_) {
        await legacy.copy(target.path);
      }
    }
  }

  static Future<void> _copyDirectory(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list(
      recursive: true,
      followLinks: false,
    )) {
      final relative = p.relative(entity.path, from: source.path);
      final destination = p.join(target.path, relative);
      if (entity is Directory) {
        await Directory(destination).create(recursive: true);
      } else if (entity is File) {
        await Directory(p.dirname(destination)).create(recursive: true);
        await entity.copy(destination);
      }
    }
  }

  static Future<void> _copyMissingFiles(
    Directory source,
    Directory target,
  ) async {
    await for (final entity in source.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final relative = p.relative(entity.path, from: source.path);
      final destination = p.join(target.path, relative);
      final file = File(destination);
      if (await file.exists()) continue;
      await Directory(p.dirname(destination)).create(recursive: true);
      await entity.copy(destination);
    }
  }
}
