import 'dart:typed_data';

import 'package:blossom_cache/blossom_cache.dart';
import 'package:test/test.dart';

import 'blossom_cache_contract.dart';

Future<BoundedBlossomCache> _open(int maxSize) async =>
    BoundedBlossomCache(inner: MemoryBlossomCache(), maxSize: maxSize);

const _shaA =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _shaB =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _shaC =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
const _shaD =
    'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd';

Uint8List _bytes(int size, [int fill = 0]) =>
    Uint8List(size)..fillRange(0, size, fill);

void main() {
  group('BoundedBlossomCache', () {
    testBlossomCacheContract(() => _open(1 << 20));

    test('puts under the limit pass through unchanged', () async {
      final cache = await _open(100);
      await cache.put(_bytes(30), sha256: _shaA);
      await cache.put(_bytes(40), sha256: _shaB);
      expect((await cache.list()).map((d) => d.sha256).toSet(), {_shaA, _shaB});
    });

    test('evicts LRU when limit would be exceeded', () async {
      final cache = await _open(100);
      await cache.put(_bytes(40), sha256: _shaA);
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes(40), sha256: _shaB);
      await Future.delayed(const Duration(milliseconds: 5));

      // Touch A so B becomes the LRU.
      await cache.get(_shaA);
      await Future.delayed(const Duration(milliseconds: 5));

      // Inserting C (40 B) would push total to 120 > 100. B is the LRU.
      await cache.put(_bytes(40), sha256: _shaC);

      expect(await cache.head(_shaA), isNotNull);
      expect(await cache.head(_shaB), isNull, reason: 'B was LRU');
      expect(await cache.head(_shaC), isNotNull);
    });

    test('evicts multiple blobs if one is not enough', () async {
      final cache = await _open(100);
      await cache.put(_bytes(30), sha256: _shaA);
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes(30), sha256: _shaB);
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes(30), sha256: _shaC);
      await Future.delayed(const Duration(milliseconds: 5));

      // Insert D (60 B): current total 90, future would be 150, must free 50.
      // LRU order: A, B, C. Evicting A frees 30, B frees another 30 → enough.
      await cache.put(_bytes(60), sha256: _shaD);

      expect(await cache.head(_shaA), isNull);
      expect(await cache.head(_shaB), isNull);
      expect(await cache.head(_shaC), isNotNull);
      expect(await cache.head(_shaD), isNotNull);
    });

    test('pinned blobs are not evicted', () async {
      final cache = await _open(100);
      await cache.put(
        _bytes(40),
        sha256: _shaA,
        pinBy: BlossomCache.defaultHolder,
      );
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes(40), sha256: _shaB);
      await Future.delayed(const Duration(milliseconds: 5));

      await cache.put(_bytes(40), sha256: _shaC);

      expect(await cache.head(_shaA), isNotNull, reason: 'A is pinned');
      expect(await cache.head(_shaB), isNull, reason: 'B was LRU non-pinned');
      expect(await cache.head(_shaC), isNotNull);
    });

    test('throws when blob alone exceeds maxSize', () async {
      final cache = await _open(50);
      await expectLater(
        cache.put(_bytes(100), sha256: _shaA),
        throwsA(isA<BlossomCacheOverflowException>()),
      );
      expect(await cache.list(), isEmpty);
    });

    test('throws when all remaining blobs are pinned and cannot fit', () async {
      final cache = await _open(100);
      await cache.put(
        _bytes(40),
        sha256: _shaA,
        pinBy: BlossomCache.defaultHolder,
      );
      await cache.put(
        _bytes(40),
        sha256: _shaB,
        pinBy: BlossomCache.defaultHolder,
      );

      await expectLater(
        cache.put(_bytes(40), sha256: _shaC),
        throwsA(isA<BlossomCacheOverflowException>()),
      );

      // No state mutated: A and B still there, C absent.
      expect(await cache.head(_shaA), isNotNull);
      expect(await cache.head(_shaB), isNotNull);
      expect(await cache.head(_shaC), isNull);
    });

    test('a put that cannot fit evicts nothing', () async {
      final cache = await _open(100);
      await cache.put(
        _bytes(40),
        sha256: _shaA,
        pinBy: BlossomCache.defaultHolder,
      );
      await cache.put(_bytes(30), sha256: _shaB);

      // Must free 40, only B (30 B) is evictable.
      await expectLater(
        cache.put(_bytes(70), sha256: _shaC),
        throwsA(isA<BlossomCacheOverflowException>()),
      );

      expect((await cache.list()).map((d) => d.sha256).toSet(), {_shaA, _shaB});
    });

    test('re-put same key uses delta size (no spurious eviction)', () async {
      final cache = await _open(100);
      await cache.put(_bytes(40), sha256: _shaA);
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes(40), sha256: _shaB);

      // Re-put A with smaller bytes; future total = 80 - 40 + 20 = 60, no eviction.
      await cache.put(_bytes(20), sha256: _shaA);

      expect(await cache.head(_shaA), isNotNull);
      expect(await cache.head(_shaB), isNotNull);
      expect((await cache.head(_shaA))!.size, 20);
    });

    test('re-put same key larger triggers eviction of others', () async {
      final cache = await _open(100);
      await cache.put(_bytes(40), sha256: _shaA);
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes(40), sha256: _shaB);
      await Future.delayed(const Duration(milliseconds: 5));

      // Re-put A with bigger payload; future total = 80 - 40 + 90 = 130 > 100.
      // Must free 30. Only B is evictable (40 B) → enough.
      await cache.put(_bytes(90), sha256: _shaA);

      expect((await cache.head(_shaA))!.size, 90);
      expect(await cache.head(_shaB), isNull);
    });

    test('putStream evicts LRU after writing', () async {
      final cache = await _open(100);
      await cache.put(_bytes(40), sha256: _shaA);
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes(40), sha256: _shaB);
      await Future.delayed(const Duration(milliseconds: 5));

      await cache.putStream(Stream.value(_bytes(40)), sha256: _shaC);

      expect(await cache.head(_shaA), isNull, reason: 'A was LRU');
      expect(await cache.head(_shaB), isNotNull);
      expect(await cache.head(_shaC), isNotNull);
    });

    test('putStream removes a new blob that cannot fit', () async {
      final cache = await _open(100);
      await cache.put(
        _bytes(40),
        sha256: _shaA,
        pinBy: BlossomCache.defaultHolder,
      );
      await cache.put(_bytes(30), sha256: _shaB);

      await expectLater(
        cache.putStream(Stream.value(_bytes(70)), sha256: _shaC),
        throwsA(isA<BlossomCacheOverflowException>()),
      );

      expect((await cache.list()).map((d) => d.sha256).toSet(), {_shaA, _shaB});
    });

    test('putStream of a blob bigger than maxSize stores nothing', () async {
      final cache = await _open(50);
      await expectLater(
        cache.putStream(Stream.value(_bytes(100)), sha256: _shaA),
        throwsA(isA<BlossomCacheOverflowException>()),
      );
      expect(await cache.list(), isEmpty);
    });

    test('maxSize <= 0 is rejected', () async {
      final inner = MemoryBlossomCache();
      expect(
        () => BoundedBlossomCache(inner: inner, maxSize: 0),
        throwsArgumentError,
      );
      expect(
        () => BoundedBlossomCache(inner: inner, maxSize: -1),
        throwsArgumentError,
      );
    });
  });
}
