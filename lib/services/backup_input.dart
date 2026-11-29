enum BackupSaveResult { saved, downloadStarted, cancelled }

class BackupInput {
  const BackupInput(this.byteLength, this.open, {this.release});

  final int? byteLength;
  final Stream<List<int>> Function() open;
  final Future<void> Function()? release;
}
