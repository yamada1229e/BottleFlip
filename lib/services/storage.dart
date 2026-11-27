import '../domain/models.dart';
import 'platform.dart' as platform;
import 'snapshot.dart';

enum SnapshotWrite { save, restore, undoRestore, erase }

abstract interface class FlipStore {
  Future<FlipData> load();
  bool get hasPrevious;
  FlipData loadPrevious();
  Future<void> save(FlipData data, {SnapshotWrite kind = SnapshotWrite.save});
}

class SnapshotConflict implements Exception {
  const SnapshotConflict(this.latest);
  final FlipData latest;
}

class LocalSnapshotUnavailable implements Exception {
  const LocalSnapshotUnavailable({this.missing = false});
  final bool missing;
}

class LocalFlipStore implements FlipStore {
  LocalFlipStore({
    this._read = platform.loadSnapshot,
    this._persist = platform.saveSnapshot,
  });

  // Only restores need the envelope. An ordinary v1 snapshot can be read
  // in place, and the active/previous pair is committed in a single write.
  static const _header = 'bottleflip-local-v2\n';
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
    var active = value;
    if (value.startsWith(_header)) {
      final divider = value.indexOf('\n', _header.length);
      if (divider == -1 || divider - _header.length > 10) {
        throw const FormatException('Invalid local snapshot');
      }
      final length = int.tryParse(value.substring(_header.length, divider));
      final start = divider + 1;
      if (length == null || length <= 0 || length >= value.length - start) {
        throw const FormatException('Invalid local snapshot');
      }
      active = value.substring(start, start + length);
      _previous = value.substring(start + length);
    }
    final data = FlipData.decodeStored(active);
    _current = active;
    _usable = true;
    return data;
  }

  @override
  Future<void> save(
    FlipData data, {
    SnapshotWrite kind = SnapshotWrite.save,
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
    final previous = switch (kind) {
      SnapshotWrite.save => _previous,
      SnapshotWrite.restore => _current ?? _previous,
      SnapshotWrite.undoRestore || SnapshotWrite.erase => null,
    };
    final encoded = data.encode();
    final value = previous == null
        ? encoded
        : '$_header${encoded.length}\n$encoded$previous';
    if (!await _persist(value, _revision)) {
      throw SnapshotConflict(await load());
    }
    _revision = value;
    _current = encoded;
    _previous = previous;
    _hadSnapshot = _usable = true;
  }
}
