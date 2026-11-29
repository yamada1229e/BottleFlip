const legacySnapshotHeader = 'bottleflip-local-v2\n';

(String, String?) splitLegacySnapshot(String value) {
  if (!value.startsWith(legacySnapshotHeader)) return (value, null);
  final divider = value.indexOf('\n', legacySnapshotHeader.length);
  if (divider == -1 || divider - legacySnapshotHeader.length > 10) {
    throw const FormatException('Invalid local snapshot');
  }
  final length = int.tryParse(
    value.substring(legacySnapshotHeader.length, divider),
  );
  final start = divider + 1;
  if (length == null || length <= 0 || length >= value.length - start) {
    throw const FormatException('Invalid local snapshot');
  }
  return (
    value.substring(start, start + length),
    value.substring(start + length),
  );
}

class LocalStorageUpgradeBlocked implements Exception {
  const LocalStorageUpgradeBlocked();
}

/// The platform's comparison token can represent unreadable data as well.
class SnapshotRead {
  const SnapshotRead(
    this.value,
    this.revision, {
    this.previouslyStored = false,
  });

  final String? value;
  final Object? revision;
  final bool previouslyStored;
}
