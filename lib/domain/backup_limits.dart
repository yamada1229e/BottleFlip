class BackupLimitException extends FormatException {
  const BackupLimitException(super.message);
}

abstract final class BackupLimits {
  static const maxBytes = 32 * 1024 * 1024;
  static const maxPlayers = 100;
  static const maxRecords = 20000;
  static const maxFramesPerRecord = 512;
  static const maxFrames = 300000;
  static const maxCorrectionsPerRecord = 128;
  static const maxCorrections = 40000;
  static const maxDepth = 16;
  static const _maxSeparators = 3500000;

  static void checkBytes(int bytes) {
    if (bytes > maxBytes) {
      throw const BackupLimitException('Backup exceeds 32 MiB');
    }
  }

  /// Bound parser work before jsonDecode allocates collections. Delimiters
  /// inside JSON strings do not contribute.
  static void inspect(String source, {required bool importing}) {
    if (importing) checkBytes(source.length);
    var bytes = 0;
    var depth = 0;
    var separators = 0;
    var quoted = false;
    var escaped = false;
    for (var i = 0; i < source.length; i++) {
      final unit = source.codeUnitAt(i);
      if (importing) {
        // Each surrogate pair contributes four bytes. An unpaired surrogate
        // is encoded as U+FFFD by Dart's UTF-8 encoder.
        bytes += switch (unit) {
          <= 0x7f => 1,
          <= 0x7ff => 2,
          >= 0xdc00 && <= 0xdfff
              when i > 0 &&
                  source.codeUnitAt(i - 1) >= 0xd800 &&
                  source.codeUnitAt(i - 1) <= 0xdbff =>
            1,
          _ => 3,
        };
        checkBytes(bytes);
      }
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (unit == 0x5c) {
          escaped = true;
        } else if (unit == 0x22) {
          quoted = false;
        }
        continue;
      }
      switch (unit) {
        case 0x22:
          quoted = true;
        case 0x5b || 0x7b: // [ or {
          if (++depth > maxDepth) {
            throw const BackupLimitException('Backup is nested too deeply');
          }
          separators++;
        case 0x5d || 0x7d: // ] or }
          if (--depth < 0) throw const FormatException('Invalid JSON');
        case 0x2c || 0x3a: // , or :
          separators++;
      }
      if (importing && separators > _maxSeparators) {
        throw const BackupLimitException('Backup has too many JSON elements');
      }
    }
  }
}
