import 'dart:async';

import '../domain/models.dart';
import 'capture_ports.dart' show VideoChange;
import 'platform.dart' as platform;
import 'snapshot.dart';

enum SnapshotWrite { save, restore, undoRestore, erase }

abstract interface class FlipStore {
  Future<FlipData> load();
  bool get hasPrevious;
  FutureOr<FlipData> loadPrevious();
  Future<void> save(
    FlipData data, {
    SnapshotWrite kind = SnapshotWrite.save,
    String? redactPlayerId,
  });
}

// The Web store can acknowledge media receipts in the same transaction as the
// snapshot they describe. Native platforms currently have no video library.
abstract interface class VideoCreditStore {
  Future<void> saveVideoCredits(
    FlipData data,
    List<VideoChange> changes, {
    required bool changed,
  });
}

class VideoChangesConflict implements Exception {
  const VideoChangesConflict();
}

class SnapshotConflict implements Exception {
  const SnapshotConflict(this.latest);
  final FlipData latest;
}

class LocalSnapshotUnavailable implements Exception {
  const LocalSnapshotUnavailable({this.missing = false});
  final bool missing;
}

FlipStore createLocalFlipStore() => platform.createFlipStore();

class LocalFlipStore implements FlipStore {
  LocalFlipStore({required this._read, required this._persist});

  final Future<SnapshotRead> Function() _read;
  final Future<bool> Function(String, Object?) _persist;
  String? _current, _previous;
  Object? _revision;
  bool _revisionKnown = false;
  bool _hadSnapshot = false;
  bool _usable = false;

  @override
  bool get hasPrevious => _previous != null;

  @override
  FlipData loadPrevious() {
    final previous = _previous;
    if (previous == null) throw StateError('No previous snapshot');
    return FlipData.decodeStored(previous);
  }

  @override
  Future<FlipData> load() async {
    _usable = false;
    _revisionKnown = false;
    _current = _previous = null;
    final snapshot = await _read();
    _revision = snapshot.revision;
    _revisionKnown = true;
    _hadSnapshot |= snapshot.previouslyStored || snapshot.revision != null;
    final value = snapshot.value;
    if (value == null) {
      if (_revision != null || _hadSnapshot) {
        throw LocalSnapshotUnavailable(missing: _revision == null);
      }
      _usable = true;
      return FlipData();
    }
    final (active, previous) = splitLegacySnapshot(value);
    _previous = previous;
    final data = FlipData.decodeStored(active);
    _current = active;
    _usable = true;
    return data;
  }

  @override
  Future<void> save(
    FlipData data, {
    SnapshotWrite kind = SnapshotWrite.save,
    String? redactPlayerId,
  }) async {
    if (!_revisionKnown) {
      try {
        await load();
      } catch (_) {
        if (!_revisionKnown || kind == SnapshotWrite.save) rethrow;
      }
    }
    if (!_usable && kind == SnapshotWrite.save) {
      throw const LocalSnapshotUnavailable();
    }
    var previous = switch (kind) {
      SnapshotWrite.save => _previous,
      SnapshotWrite.restore => _current ?? _previous,
      SnapshotWrite.undoRestore || SnapshotWrite.erase => null,
    };
    if (redactPlayerId != null && previous != null) {
      previous = FlipData.decodeStored(previous)
          .withoutPlayer(redactPlayerId)
          .encode();
    }
    final encoded = data.encode();
    final value = previous == null
        ? encoded
        : '$legacySnapshotHeader${encoded.length}\n$encoded$previous';
    if (!await _persist(value, _revision)) {
      throw SnapshotConflict(await load());
    }
    _revision = value;
    _current = encoded;
    _previous = previous;
    _hadSnapshot = _usable = true;
  }
}
