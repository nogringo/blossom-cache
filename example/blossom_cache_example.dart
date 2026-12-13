import 'dart:typed_data';

import 'package:blossom_cache/blossom_cache.dart';

// MemoryBlossomCache keeps blobs in memory. For a persistent cache, implement
// BlossomCache on top of your app's own storage.

Future<void> main() async {
  final cache = BoundedBlossomCache(
    inner: MemoryBlossomCache(),
    maxSize: 50 * 1024 * 1024,
  );

  final bytes = Uint8List.fromList('hello'.codeUnits);

  // Omit `sha256:` to have the cache compute it from the bytes.
  final descriptor = await cache.put(bytes, type: 'text/plain');
  final sha = descriptor.sha256;
  print('Stored $sha (${descriptor.size} B)');

  final read = await cache.get(sha);
  print('Read back: ${String.fromCharCodes(read!)}');

  await cache.pin(sha);
  print('Pinned: ${(await cache.head(sha))!.pinned}');

  print('All blobs: ${(await cache.list()).length}');
}
