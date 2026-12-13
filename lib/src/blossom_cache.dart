import 'dart:typed_data';

import 'blob_descriptor.dart';

/// A local, network-free Blossom blob store.
///
/// Blobs are addressed by their sha256 hash. The caller may supply the hash
/// (cheap when it is already known, e.g. from a Blossom server response) or
/// let the cache compute it.
///
/// Implementations may be backed by memory, disk, IndexedDB, or anything else.
/// All operations are asynchronous so the same interface fits sync and async
/// backends uniformly.
///
/// Backends should extend this class rather than implement it: methods added
/// in later versions come with a default built on the existing ones, so a
/// backend that extends keeps compiling.
abstract class BlossomCache {
  /// Holder used by [pin] and [unpin] when the caller does not name one.
  static const defaultHolder = 'default';

  /// Stores [bytes] and returns the descriptor.
  ///
  /// If [sha256] is `null` the cache computes it from [bytes]; otherwise the
  /// supplied value is used as-is and is not verified.
  ///
  /// Putting the same key twice overwrites the previous bytes and refreshes
  /// the descriptor's [BlobDescriptor.uploadedAt]. Existing pins are kept.
  ///
  /// When [pinBy] is set, the blob is pinned on behalf of that holder, as if
  /// [pin] had been called with it.
  Future<BlobDescriptor> put(
    Uint8List bytes, {
    String? sha256,
    String? type,
    String? pinBy,
  });

  /// Stores the bytes of [bytes] as they arrive, with the same rules as
  /// [put].
  ///
  /// The default collects the stream in memory and calls [put]. Override it
  /// when the storage can write chunks as they arrive.
  Future<BlobDescriptor> putStream(
    Stream<List<int>> bytes, {
    String? sha256,
    String? type,
    String? pinBy,
  }) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in bytes) {
      builder.add(chunk);
    }
    return put(builder.takeBytes(), sha256: sha256, type: type, pinBy: pinBy);
  }

  /// Returns the bytes for [sha256], or `null` if absent.
  ///
  /// On a successful hit, implementations MUST update the blob's
  /// [BlobDescriptor.lastAccessedAt] to the current time so that LRU-based
  /// eviction can rely on it.
  Future<Uint8List?> get(String sha256);

  /// Streams the bytes of [sha256] from [start] to [end], or returns `null`
  /// if absent. [end] is exclusive and defaults to the blob's size.
  ///
  /// The range follows the rules of [List.sublist]: the returned future
  /// throws a [RangeError] when it falls outside the blob. Updates
  /// [BlobDescriptor.lastAccessedAt] on a hit, like [get].
  ///
  /// The default loads the whole blob through [get]. Override it when the
  /// storage can read a range on its own.
  Future<Stream<List<int>>?> getStream(
    String sha256, {
    int start = 0,
    int? end,
  }) async {
    final bytes = await get(sha256);
    if (bytes == null) return null;
    final stop = RangeError.checkValidRange(start, end, bytes.length);
    return Stream.value(Uint8List.sublistView(bytes, start, stop));
  }

  /// Returns the descriptor for [sha256] without loading the bytes, or `null`
  /// if absent. Equivalent to a Blossom HEAD request.
  Future<BlobDescriptor?> head(String sha256);

  /// Removes the blob with [sha256]. Returns `true` if it existed. Manual
  /// deletion ignores pins, whoever holds them.
  Future<bool> delete(String sha256);

  /// Pins the blob on behalf of [by]. A backend that evicts on its own skips
  /// a blob while at least one holder pins it. Returns `true` if [by] was
  /// added, `false` if it already held a pin or the blob does not exist.
  Future<bool> pin(String sha256, {String by = defaultHolder});

  /// Releases the pin held by [by]. The blob stays pinned if other holders
  /// remain. Returns `true` if [by] was removed, `false` if it held no pin or
  /// the blob does not exist.
  Future<bool> unpin(String sha256, {String by = defaultHolder});

  /// Releases every pin held by [by], e.g. when an account logs out. Returns
  /// the number of blobs that lost a pin.
  Future<int> unpinAll(String by);

  /// Lists every blob descriptor currently held by the cache.
  Future<List<BlobDescriptor>> list();

  /// Removes every blob and its metadata, pinned ones included.
  ///
  /// The cache stays usable afterwards. Idempotent: clearing an empty cache
  /// is a no-op.
  Future<void> clearAllLocalData();
}
