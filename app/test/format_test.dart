import 'package:flutter_test/flutter_test.dart';
import 'package:lunabox/src/ui/format.dart';

void main() {
  test('WebDAV backup time is converted to the local timezone', () {
    final utc = DateTime.utc(2026, 12, 29, 3, 4, 5);
    final local = utc.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    final expected =
        '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
    expect(formatBackupTime(utc), expected);
    if (local.timeZoneOffset != Duration.zero) {
      expect(formatBackupTime(utc), isNot('2026-12-29 03:04:05'));
    }
  });
}
