## 0.6.0

- **Breaking:** the package now ships the `BlossomCache` interface with two implementations that need no storage: `MemoryBlossomCache` and the `BoundedBlossomCache` decorator. Persistent storage is left to the app, which knows its platform and already has a database. `IdbBlossomCache`, `FileBlossomCache` and the `package:blossom_cache/blossom_cache_io.dart` library are removed, and so are the `idb_shim`, `sembast` and `path` dependencies. Migration: extend `BlossomCache` on top of your own storage. In tests, replace `IdbBlossomCache.open(factory: newIdbFactoryMemory())` with `MemoryBlossomCache()`.
- **Breaking (implementers only):** backends should now extend `BlossomCache` instead of implementing it, and inherit the defaults of `putStream` and `getStream`. Methods added in later versions will come with a default, so a backend that extends keeps compiling. A backend that keeps `implements BlossomCache` must add `putStream` and `getStream`.
- Add `MemoryBlossomCache`, for tests and ephemeral caches.
- Export `sha256Hex`, so custom backends derive the same key as `put`.
- Add `BlobDescriptor.toMap` and `BlobDescriptor.fromMap`, a lossless JSON-encodable round-trip for backends that persist descriptors. Unlike `toJson`, it keeps every holder and microsecond precision.
- Add `BlossomCache.putStream` and `BlossomCache.getStream`, to write a blob from a stream and to read it, or a byte range of it, as a stream. Large blobs such as videos no longer have to fit in memory when the backend overrides them. Both default to `put` and `get`. `BoundedBlossomCache.putStream` writes first and evicts afterwards, since the size is only known at the end of the stream.
- Lower the minimum Dart SDK from 3.11.5 to 3.8.0.
- Fix `BoundedBlossomCache.put` evicting blobs before throwing `BlossomCacheOverflowException` when pinned blobs left too little room. It now checks first and leaves the cache unchanged, as documented.

## 0.5.1

- Add `FileBlossomCache`, a disk-backed cache for native and server, in the new `package:blossom_cache/blossom_cache_io.dart` library. Each blob is its own file named by its sha256, and only the metadata lives in a sembast database, so caches of several GB no longer have to fit in memory.
- `FileBlossomCache.put` rejects a `sha256` that is not 64 lowercase hex characters, since it becomes a file name.
- Add `path: ^1.9.0` and `sembast: ^3.9.0` dependencies. Both were already pulled in through `idb_shim`.

## 0.5.0

- Pins are now held per holder. `pin(sha256, by: holder)` and `unpin(sha256, by: holder)` add or release one holder's pin, and a blob stays protected from eviction until every holder has released it. `by` defaults to `BlossomCache.defaultHolder`, so `pin(sha)` and `unpin(sha)` keep working for single-consumer apps.
- Add `BlossomCache.unpinAll(holder)` to release every pin a holder has, e.g. on per-account logout. Returns the number of blobs that lost a pin.
- Add `BlobDescriptor.pinnedBy`. `BlobDescriptor.pinned` is now a getter, `true` when `pinnedBy` is not empty.
- Re-putting an existing blob now keeps its pins instead of resetting them.
- **Breaking:** `put(pinned: true)` is replaced by `put(pinBy: holder)`. Migration: `put(bytes, pinned: true)` → `put(bytes, pinBy: BlossomCache.defaultHolder)`.
- **Breaking:** the `BlobDescriptor` constructor takes `pinnedBy:` instead of `pinned:`.
- **Breaking (implementers only):** custom `BlossomCache` implementations must accept `by` in `pin`/`unpin` and provide `unpinAll`.
- Blobs pinned by earlier versions are read as pinned by `BlossomCache.defaultHolder`. No schema change, nothing is dropped.

## 0.4.0

- Add `BlossomCache.clearAllLocalData()`, which wipes every blob and its metadata (pinned ones included) and leaves the cache usable. On `IdbBlossomCache` it clears both object stores in a single transaction, so it also reclaims any orphaned chunk.
- **Breaking (implementers only):** custom `BlossomCache` implementations must now provide `clearAllLocalData`. Callers of the built-in caches are unaffected.

## 0.3.0

- Fix Android `CursorWindow` ~2 MB row limit when `idb_shim` is backed by sqflite: `IdbBlossomCache` now stores blobs as fixed-size chunks instead of a single row, so blobs larger than ~2 MB round-trip correctly on Android.
- Add `chunkSize` parameter to `IdbBlossomCache.open()` (default 1 MB). Raise it on web for fewer round-trips, lower it for constrained devices.
- **Breaking (on-disk):** database schema bumped to version 2. Caches written by 0.2.0 and earlier are dropped on first open with this version; the API is unchanged.

## 0.2.0

- **Breaking:** `BlossomCache.put` now takes `bytes` as the only positional argument; the hash moves to an optional `sha256:` named parameter. When omitted, the cache computes the sha256 from the bytes via `package:crypto`. Migration: `cache.put(sha, bytes)` → `cache.put(bytes, sha256: sha)`, or drop the `sha256:` argument entirely to let the cache hash it.
- Add `crypto: ^3.0.7` dependency.

## 0.1.0

- Initial version.
