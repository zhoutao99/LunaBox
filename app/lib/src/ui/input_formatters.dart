import 'package:flutter/services.dart';

/// Limits a new master password to English letters, digits, and English symbols.
///
/// This accepts non-space printable ASCII and strips Chinese characters,
/// full-width forms, other languages, emoji, spaces, and control characters.
///
/// Verification fields deliberately do not use this filter: unlock, restore,
/// and the "current master password" field must still accept passwords created
/// before this input rule existed, otherwise those vaults could not be opened.
final TextInputFormatter asciiMasterPasswordFormatter =
    FilteringTextInputFormatter.allow(RegExp(r'[!-~]'));
