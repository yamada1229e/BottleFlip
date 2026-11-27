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
