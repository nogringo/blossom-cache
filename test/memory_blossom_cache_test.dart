import 'dart:typed_data';

import 'package:blossom_cache/blossom_cache.dart';
import 'package:test/test.dart';

import 'blossom_cache_contract.dart';

void main() {
  group('MemoryBlossomCache', () {
    testBlossomCacheContract(() async => MemoryBlossomCache());

    test('keeps its own copy of the bytes', () async {
      final cache = MemoryBlossomCache();
      final bytes = Uint8List.fromList([1, 2, 3]);
      final sha = (await cache.put(bytes)).sha256;

      bytes[0] = 9;

      expect(await cache.get(sha), [1, 2, 3]);
    });

    test('returns read-only bytes', () async {
      final cache = MemoryBlossomCache();
      final sha = (await cache.put(Uint8List.fromList([1, 2, 3]))).sha256;

      final read = (await cache.get(sha))!;

      expect(() => read[0] = 9, throwsUnsupportedError);
      expect(await cache.get(sha), [1, 2, 3]);
    });
  });
}
