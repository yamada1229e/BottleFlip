import '../domain/models.dart';
import 'platform.dart' as platform;

abstract interface class FlipStore {
  Future<FlipData> load();
  Future<void> save(FlipData data);
}

class SnapshotConflict implements Exception {
  const SnapshotConflict(this.latest);
  final FlipData latest;
}

class LocalFlipStore implements FlipStore {
  String? _snapshot;

  @override
  Future<FlipData> load() async {
    final snapshot = _snapshot = await platform.loadSnapshot();
    return snapshot == null ? FlipData() : FlipData.decode(snapshot);
  }

  @override
  Future<void> save(FlipData data) async {
    final encoded = data.encode();
    if (!await platform.saveSnapshot(encoded, _snapshot)) {
      throw SnapshotConflict(await load());
    }
    _snapshot = encoded;
  }
}
