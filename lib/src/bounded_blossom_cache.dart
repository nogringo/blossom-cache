import 'dart:typed_data';

import 'blob_descriptor.dart';
import 'blossom_cache.dart';
import 'blossom_cache_exception.dart';
import 'sha256_hex.dart';

/// A [BlossomCache] that caps the total stored size and evicts blobs in LRU
/// order (`lastAccessedAt` ascending) when a `put` would exceed [maxSize].
///
/// Blobs pinned by any holder ([BlobDescriptor.pinned]) are skipped during
/// eviction. If the cache cannot make enough room (single blob too large, or
/// every non-pinned blob put together still isn't enough), `put` throws
/// [BlossomCacheOverflowException] and the cache is left unchanged.
///
/// `putStream` cannot know the size before the stream ends, so it writes the
/// blob first and evicts afterwards. While it writes, the inner storage can
/// exceed [maxSize] by that blob. A new blob that cannot fit is removed again
/// before the call throws.
///
/// Not concurrency-safe: it is assumed that calls into the same instance are
/// serialised by the caller. Every `put` reads the full inner descriptor list
/// to compute current usage, so this decorator scales linearly with blob
/// count. Fine for a few thousand blobs, slow past that.
class BoundedBlossomCache extends BlossomCache {
  /// The wrapped cache. Do not call its methods directly; bypassing the
  /// decorator skips eviction accounting.
  final BlossomCache inner;

  /// Maximum total size, in bytes, of all stored blobs.
  final int maxSize;

  BoundedBlossomCache({required this.inner, required this.maxSize}) {
    if (maxSize <= 0) {
      throw ArgumentError.value(maxSize, 'maxSize', 'must be > 0');
    }
  }

  @override
  Future<BlobDescriptor> put(
    Uint8List bytes, {
    String? sha256,
    String? type,
    String? pinBy,
  }) async {
    final key = sha256 ?? sha256Hex(bytes);
    await _makeRoom(await inner.list(), key, bytes.length);
    return inner.put(bytes, sha256: key, type: type, pinBy: pinBy);
  }

  @override
  Future<BlobDescriptor> putStream(
    Stream<List<int>> bytes, {
    String? sha256,
    String? type,
    String? pinBy,
  }) async {
    final before = await inner.list();
    final added = await inner.putStream(
      bytes,
      sha256: sha256,
      type: type,
      pinBy: pinBy,
    );
    try {
      await _makeRoom(before, added.sha256, added.size);
    } on BlossomCacheOverflowException {
      if (!before.any((d) => d.sha256 == added.sha256)) {
        await inner.delete(added.sha256);
      }
      rethrow;
    }
    return added;
  }

  /// Evicts LRU blobs from [all], other than [key], until a blob of [size]
  /// bytes fits. Throws without evicting anything when that is impossible.
  Future<void> _makeRoom(List<BlobDescriptor> all, String key, int size) async {
    if (size > maxSize) {
      throw BlossomCacheOverflowException(
        'Blob alone exceeds maxSize',
        requestedBytes: size,
        maxSize: maxSize,
      );
    }

    final others = all.where((d) => d.sha256 != key);
    final mustFree = others.fold<int>(size, (s, d) => s + d.size) - maxSize;
    if (mustFree <= 0) return;

    final evictable = others.where((d) => !d.pinned).toList()
      ..sort((a, b) => a.lastAccessedAt.compareTo(b.lastAccessedAt));

    if (evictable.fold<int>(0, (s, d) => s + d.size) < mustFree) {
      throw BlossomCacheOverflowException(
        'Cannot make room: pinned blobs prevent eviction',
        requestedBytes: size,
        maxSize: maxSize,
      );
    }

    var freed = 0;
    for (final d in evictable) {
      if (freed >= mustFree) break;
      if (await inner.delete(d.sha256)) freed += d.size;
    }
  }

  @override
  Future<Uint8List?> get(String sha256) => inner.get(sha256);

  @override
  Future<Stream<List<int>>?> getStream(
    String sha256, {
    int start = 0,
    int? end,
  }) => inner.getStream(sha256, start: start, end: end);

  @override
  Future<BlobDescriptor?> head(String sha256) => inner.head(sha256);

  @override
  Future<bool> delete(String sha256) => inner.delete(sha256);

  @override
  Future<bool> pin(String sha256, {String by = BlossomCache.defaultHolder}) =>
      inner.pin(sha256, by: by);

  @override
  Future<bool> unpin(String sha256, {String by = BlossomCache.defaultHolder}) =>
      inner.unpin(sha256, by: by);

  @override
  Future<int> unpinAll(String by) => inner.unpinAll(by);

  @override
  Future<List<BlobDescriptor>> list() => inner.list();

  @override
  Future<void> clearAllLocalData() => inner.clearAllLocalData();
}
