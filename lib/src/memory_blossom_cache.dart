import 'dart:typed_data';

import 'blob_descriptor.dart';
import 'blossom_cache.dart';
import 'sha256_hex.dart';

/// A [BlossomCache] that keeps blobs in memory, for tests and ephemeral
/// caches. Nothing outlives the instance.
///
/// `put` stores a copy of the bytes, and `get` returns them read-only.
class MemoryBlossomCache implements BlossomCache {
  final _entries = <String, _Entry>{};

  @override
  Future<BlobDescriptor> put(
    Uint8List bytes, {
    String? sha256,
    String? type,
    String? pinBy,
  }) async {
    final key = sha256 ?? sha256Hex(bytes);
    final entry = _Entry(
      Uint8List.fromList(bytes).asUnmodifiableView(),
      type,
      DateTime.now().toUtc(),
      {...?_entries[key]?.pinnedBy, ?pinBy},
    );
    _entries[key] = entry;
    return entry.describe(key);
  }

  @override
  Future<Uint8List?> get(String sha256) async {
    final entry = _entries[sha256];
    if (entry == null) return null;
    entry.lastAccessedAt = DateTime.now().toUtc();
    return entry.bytes;
  }

  @override
  Future<BlobDescriptor?> head(String sha256) async =>
      _entries[sha256]?.describe(sha256);

  @override
  Future<bool> delete(String sha256) async => _entries.remove(sha256) != null;

  @override
  Future<bool> pin(
    String sha256, {
    String by = BlossomCache.defaultHolder,
  }) async => _entries[sha256]?.pinnedBy.add(by) ?? false;

  @override
  Future<bool> unpin(
    String sha256, {
    String by = BlossomCache.defaultHolder,
  }) async => _entries[sha256]?.pinnedBy.remove(by) ?? false;

  @override
  Future<int> unpinAll(String by) async {
    var released = 0;
    for (final entry in _entries.values) {
      if (entry.pinnedBy.remove(by)) released++;
    }
    return released;
  }

  @override
  Future<List<BlobDescriptor>> list() async => [
    for (final MapEntry(:key, :value) in _entries.entries) value.describe(key),
  ];

  @override
  Future<void> clearAllLocalData() async => _entries.clear();
}

class _Entry {
  _Entry(this.bytes, this.type, this.uploadedAt, this.pinnedBy)
    : lastAccessedAt = uploadedAt;

  final Uint8List bytes;
  final String? type;
  final DateTime uploadedAt;
  DateTime lastAccessedAt;
  final Set<String> pinnedBy;

  BlobDescriptor describe(String sha256) => BlobDescriptor(
    sha256: sha256,
    size: bytes.length,
    type: type,
    uploadedAt: uploadedAt,
    lastAccessedAt: lastAccessedAt,
    pinnedBy: pinnedBy,
  );
}
