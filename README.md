# blossom_cache

The cache interface for [Blossom](https://github.com/hzrd149/blossom) blobs in Dart, with an in-memory implementation and an LRU size cap. Pure Dart: it runs on web, native, and server.

This package stores nothing on disk. Persistent storage depends on the platform and on the app (SQLite, IndexedDB, plain files, ...), so you extend `BlossomCache` on top of the storage your app already uses (see [Custom backends](#custom-backends)). A library can then accept a `BlossomCache` without pulling a database into its users' apps.

Blobs are addressed by their sha256 hash. The cache computes the hash from the bytes by default; callers that already have one (e.g. from a Blossom server response, or from a faster platform digest like `crypto.subtle.digest` on web) can pass it via the `sha256:` parameter to skip the computation. Supplied hashes are trusted as-is and not verified.

## Usage

```dart
import 'dart:typed_data';
import 'package:blossom_cache/blossom_cache.dart';

final BlossomCache cache = MemoryBlossomCache(); // or your own backend
```

Then:

```dart
// Hash computed by the cache:
final descriptor = await cache.put(bytes, type: 'image/png');
final sha = descriptor.sha256;

// Or, when you already have it:
await cache.put(bytes, sha256: sha, type: 'image/png');

final read = await cache.get(sha);    // Uint8List?, updates lastAccessedAt
final meta = await cache.head(sha);   // BlobDescriptor?, metadata only
final all  = await cache.list();      // List<BlobDescriptor>
await cache.delete(sha);              // bool, manual delete

await cache.pin(sha);                 // protect from future auto-eviction
await cache.unpin(sha);
await cache.pin(sha, by: 'chat');     // pin on behalf of a holder
await cache.unpinAll('chat');         // release every pin that holder has

await cache.clearAllLocalData();      // wipe everything, pinned included
```

`clearAllLocalData` leaves the cache open and usable, so it fits a "clear cache" button or a logout flow:

```dart
Future<void> logout() async {
  await cache.clearAllLocalData();
  // ... then the rest of your session cleanup
}
```

`MemoryBlossomCache` keeps everything in memory and loses it with the instance. It suits tests and short-lived caches.

## Large blobs

`putStream` and `getStream` move bytes as a stream, so a backend that supports them never holds a whole video in memory. `getStream` also reads a byte range, which is what a player seeking through a video needs:

```dart
// response is a package:http StreamedResponse.
await cache.putStream(response.stream, sha256: sha, type: 'video/mp4');

// Bytes 1000 to 1999, or null if the blob is absent.
final range = await cache.getStream(sha, start: 1000, end: 2000);
```

`start` and `end` work like in `List.sublist`: `end` is exclusive and defaults to the blob's size, and a range outside the blob throws a `RangeError`.

`MemoryBlossomCache` uses the default implementations, which go through `put` and `get` and hold the whole blob in memory. A persistent backend overrides them to stream from its storage.

## Bounded cache (LRU eviction)

Wrap any `BlossomCache` in a `BoundedBlossomCache` to cap total size. When a `put` would exceed the limit, the decorator evicts blobs by `lastAccessedAt` ascending (LRU), skipping pinned blobs:

```dart
final cache = BoundedBlossomCache(
  inner: MemoryBlossomCache(), // or your own backend
  maxSize: 50 * 1024 * 1024, // 50 MB
);
```

If the cache cannot make enough room (a single blob is bigger than `maxSize`, or every remaining blob is pinned), `put` throws `BlossomCacheOverflowException` and the cache is left unchanged.

`putStream` only learns the size at the end of the stream, so it writes the blob first and evicts afterwards. While it writes, the storage can exceed `maxSize` by that blob. A new blob that cannot fit is removed again before the call throws.

Every `put` reads `inner.list()` to compute the current usage, so its cost grows with the number of blobs. That is fine for a few thousand. For a large persistent cache, evict inside your storage instead, where an index on `lastAccessedAt` makes it cheap.

## Pinning

A blob can be pinned by several holders. `BoundedBlossomCache` will not auto-evict a blob while at least one holder pins it. Manual `delete` ignores pins and always removes the blob.

A holder is any string you choose: a feature name, an account pubkey, etc. `pin` and `unpin` use `BlossomCache.defaultHolder` when none is given, which is enough for a single consumer.

```dart
// Avatar, evictable
await cache.put(avatarBytes, type: 'image/png');

// Important file, never auto-evicted while 'chat' holds it
await cache.put(fileBytes, type: 'application/pdf', pinBy: 'chat');

// Another feature needs it too
await cache.pin(fileSha, by: 'drafts');

// 'chat' lets go, the blob stays pinned by 'drafts'
await cache.unpin(fileSha, by: 'chat');
```

Holders make per-account logout possible without touching other accounts:

```dart
Future<void> logout(String pubkey) async {
  await cache.unpinAll(pubkey); // blobs no one else pins become evictable
}
```

Re-putting a blob keeps its existing holders. `BlobDescriptor.pinnedBy` lists them and `BlobDescriptor.pinned` is `true` when that set is not empty.

## Custom backends

Extend `BlossomCache` and implement its nine abstract methods against the storage of your choice: `put`, `get`, `head`, `delete`, `pin`, `unpin`, `unpinAll`, `list`, `clearAllLocalData`. `putStream` and `getStream` have defaults built on `put` and `get`: override them when your storage can stream.

Extend rather than implement: methods added in later versions come with a default, so a backend that extends keeps compiling.

Every implementation must follow these rules:

- `put` and `putStream` use the given `sha256` as the key, without verifying it, and `sha256Hex(bytes)` when none is given. Putting an existing key replaces the bytes, refreshes `uploadedAt`, and keeps the existing holders, plus `pinBy` if set.
- `get` and `getStream` update `lastAccessedAt` on a hit. `head`, `pin` and `unpin` do not. LRU eviction relies on it.
- `getStream` takes `start` and `end` like `List.sublist`, and its future throws a `RangeError` for a range outside the blob.
- `delete` ignores pins.
- `pin` and `unpin` return `true` only when they changed something, and `false` for a missing blob. `unpinAll` returns the number of blobs that lost a pin.
- `clearAllLocalData` removes everything, pinned blobs included, and leaves the cache usable.

To persist descriptors, `BlobDescriptor.toMap` and `BlobDescriptor.fromMap` round-trip them through JSON, holders and microseconds included. `toJson` is the Blossom protocol shape and drops both.

`MemoryBlossomCache` is a short reference implementation. [`test/blossom_cache_contract.dart`](test/blossom_cache_contract.dart) checks every rule above: copy it into your tests and run `testBlossomCacheContract` against your backend.
