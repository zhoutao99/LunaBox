import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Copies sensitive values and clears the clipboard while the copied value is
/// still the current clipboard content.
class ClipboardVault {
  static const int _attempts = 6;
  static const Duration _retryDelay = Duration(milliseconds: 30);

  static Timer? _timer;
  static String? _lastCopied;

  static Future<bool> copy(
    BuildContext context,
    String value, {
    int clearAfterSeconds = 30,
    String label = '已复制',
  }) async {
    if (value.isEmpty) return false;
    final copied = await _setTextWithRetry(value);
    if (!copied) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('复制失败，请重试。')));
      }
      return false;
    }
    _lastCopied = value;
    _timer?.cancel();
    _timer = Timer(Duration(seconds: clearAfterSeconds), () async {
      final copiedValue = value;
      try {
        final current = await Clipboard.getData(Clipboard.kTextPlain);
        if (current?.text == copiedValue) {
          await _setTextWithRetry('');
          if (_lastCopied == copiedValue) _lastCopied = null;
        }
      } catch (_) {
        // Reading the clipboard is not available on every background state.
      }
    });

    if (context.mounted) {
      final seconds = clearAfterSeconds > 0 ? '，$clearAfterSeconds 秒后清除' : '';
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('$label$seconds')));
    }
    return true;
  }

  /// Cancels the pending timer and clears the clipboard immediately if it
  /// still contains the last value copied by this app.
  static Future<void> clearNow() async {
    _timer?.cancel();
    _timer = null;
    final lastCopied = _lastCopied;
    _lastCopied = null;
    if (lastCopied == null) return;
    try {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      if (current?.text == lastCopied) {
        await _setTextWithRetry('');
      }
    } catch (_) {
      // Clipboard access can be unavailable while the app is backgrounded.
    }
  }

  /// The Windows clipboard can be held by another process for a few
  /// milliseconds. Retry both the write and the read-back check so a single
  /// busy moment does not silently produce an empty clipboard.
  static Future<bool> _setTextWithRetry(String value) async {
    for (var attempt = 0; attempt < _attempts; attempt++) {
      try {
        await Clipboard.setData(ClipboardData(text: value));
        final current = await Clipboard.getData(Clipboard.kTextPlain);
        if (current?.text == value) return true;
      } catch (_) {
        // Try again; another clipboard owner may be releasing the clipboard.
      }
      if (attempt < _attempts - 1) {
        await Future<void>.delayed(_retryDelay);
      }
    }
    return false;
  }
}
