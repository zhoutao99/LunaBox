import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;

class VaultApiException implements Exception {
  VaultApiException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'VaultApiException($code): $message';
}

class VaultApi {
  VaultApi._(this._libraryPath);

  final String _libraryPath;

  static Future<VaultApi> create() async {
    return VaultApi._(_resolveLibraryPath());
  }

  static String _resolveLibraryPath() {
    if (Platform.isAndroid) {
      return 'libpwb_ffi.so';
    }
    if (Platform.isWindows) {
      final override =
          Platform.environment['LUNABOX_FFI_PATH'] ??
          Platform.environment['PWB_FFI_PATH'];
      if (override != null &&
          override.isNotEmpty &&
          File(override).existsSync()) {
        return override;
      }
      final executableDirectory = File(Platform.resolvedExecutable).parent.path;
      final besideExecutable = p.join(executableDirectory, 'pwb_ffi.dll');
      if (File(besideExecutable).existsSync()) {
        return besideExecutable;
      }
      final fromWorkingDirectory = p.join(
        Directory.current.path,
        'pwb_ffi.dll',
      );
      if (File(fromWorkingDirectory).existsSync()) {
        return fromWorkingDirectory;
      }
      return besideExecutable;
    }
    if (Platform.isLinux || Platform.isMacOS) {
      return Platform.isLinux ? 'libpwb_ffi.so' : 'libpwb_ffi.dylib';
    }
    throw VaultApiException(
      'unsupported_platform',
      'The native vault core is not implemented for this platform.',
    );
  }

  Future<Map<String, dynamic>> call(
    Map<String, Object?> request, {
    bool runInIsolate = true,
  }) async {
    final requestJson = jsonEncode(request);
    String responseJson;
    try {
      if (runInIsolate) {
        responseJson = await Isolate.run(
          () => _callNative(_libraryPath, requestJson),
        );
      } else {
        responseJson = _callNative(_libraryPath, requestJson);
      }
    } catch (error) {
      throw VaultApiException(
        'native_unavailable',
        'Could not load or call the native vault core: $error',
      );
    }

    final decoded = jsonDecode(responseJson);
    if (decoded is! Map<String, dynamic>) {
      throw VaultApiException(
        'invalid_response',
        'Native core returned invalid JSON.',
      );
    }
    if (decoded['ok'] != true) {
      throw VaultApiException(
        decoded['error'] as String? ?? 'unknown_error',
        decoded['message'] as String? ?? 'Unknown native error.',
      );
    }
    final data = decoded['data'];
    if (data is Map<String, dynamic>) {
      return data;
    }
    throw VaultApiException(
      'invalid_response',
      'Native core response has no data.',
    );
  }
}

String _callNative(String libraryPath, String requestJson) {
  final library = DynamicLibrary.open(libraryPath);
  final call = library
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('pwb_call');
  final freeString = library
      .lookupFunction<
        Void Function(Pointer<Utf8>),
        void Function(Pointer<Utf8>)
      >('pwb_free_string');

  final requestPointer = requestJson.toNativeUtf8();
  Pointer<Utf8> responsePointer = nullptr;
  try {
    responsePointer = call(requestPointer);
    if (responsePointer == nullptr) {
      return '{"ok":false,"error":"native_error","message":"native call returned null"}';
    }
    return responsePointer.toDartString();
  } finally {
    malloc.free(requestPointer);
    if (responsePointer != nullptr) {
      freeString(responsePointer);
    }
  }
}
