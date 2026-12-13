import 'dart:typed_data';

import 'package:blossom_cache/blossom_cache.dart';
import 'package:idb_shim/idb_client_memory.dart';
import 'package:test/test.dart';

import 'blossom_cache_contract.dart';

const _sha1 =
    '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';

Uint8List _bytes(List<int> v) => Uint8List.fromList(v);

void main() {
  group('IdbBlossomCache', () {
    testBlossomCacheContract(() async {
      final cache = await IdbBlossomCache.open(factory: newIdbFactoryMemory());
      addTearDown(cache.close);
      return cache;
    });

    test('reads a legacy pinned flag as the default holder', () async {
      final factory = newIdbFactoryMemory();
      var cache = await IdbBlossomCache.open(factory: factory);
      await cache.put(_bytes([1]), sha256: _sha1);
      await cache.close();

      final db = await factory.open('blossom_cache');
      final txn = db.transaction('blossom_meta', idbModeReadWrite);
      final store = txn.objectStore('blossom_meta');
      final raw = Map<String, Object?>.from(
        await store.getObject(_sha1) as Map,
      );
      raw
        ..remove('pinnedBy')
        ..['pinned'] = true;
      await store.put(raw, _sha1);
      await txn.completed;
      db.close();

      cache = await IdbBlossomCache.open(factory: factory);
      expect((await cache.head(_sha1))!.pinnedBy, {BlossomCache.defaultHolder});
      expect(await cache.unpin(_sha1), isTrue);
      expect((await cache.head(_sha1))!.pinned, isFalse);
      await cache.close();
    });

    test('round-trips a blob spanning multiple chunks', () async {
      final cache = await IdbBlossomCache.open(
        factory: newIdbFactoryMemory(),
        chunkSize: 1024,
      );
      // 2500 bytes => 3 chunks (1024 + 1024 + 452), exercises a partial tail.
      final bytes = Uint8List.fromList(List.generate(2500, (i) => i % 256));

      final descriptor = await cache.put(bytes);
      expect(descriptor.size, 2500);

      final read = await cache.get(descriptor.sha256);
      expect(read, equals(bytes));

      // Overwriting with a smaller blob must purge stale tail chunks so a
      // subsequent get returns exactly the new bytes, not a concatenation.
      final smaller = Uint8List.fromList(List.generate(500, (i) => i % 256));
      await cache.put(smaller, sha256: descriptor.sha256);
      expect(await cache.get(descriptor.sha256), equals(smaller));

      await cache.close();
    });

    test('reads blobs written with another chunkSize', () async {
      final factory = newIdbFactoryMemory();
      var cache = await IdbBlossomCache.open(factory: factory, chunkSize: 4);
      final sha = (await cache.put(_tenBytes)).sha256;
      await cache.close();

      for (final chunkSize in [8, 2]) {
        cache = await IdbBlossomCache.open(
          factory: factory,
          chunkSize: chunkSize,
        );
        expect(await cache.get(sha), _tenBytes, reason: 'chunkSize $chunkSize');
        await cache.close();
      }
    });

    test(
      'overwrite and delete leave no chunk after a chunkSize change',
      () async {
        final factory = newIdbFactoryMemory();
        var cache = await IdbBlossomCache.open(factory: factory, chunkSize: 2);
        final sha = (await cache.put(_tenBytes)).sha256;
        await cache.close();

        cache = await IdbBlossomCache.open(factory: factory, chunkSize: 8);
        await cache.put(_tenBytes, sha256: sha);
        await cache.close();
        expect(await _chunkCount(factory), 2);

        cache = await IdbBlossomCache.open(factory: factory, chunkSize: 2);
        expect(await cache.delete(sha), isTrue);
        await cache.close();
        expect(await _chunkCount(factory), 0);
      },
    );

    test('never returns a truncated legacy blob', () async {
      final factory = newIdbFactoryMemory();
      var cache = await IdbBlossomCache.open(factory: factory, chunkSize: 4);
      final sha = (await cache.put(_tenBytes)).sha256;
      await cache.close();

      final db = await factory.open('blossom_cache');
      final txn = db.transaction('blossom_meta', idbModeReadWrite);
      final store = txn.objectStore('blossom_meta');
      final raw = Map<String, Object?>.from(await store.getObject(sha) as Map)
        ..remove('chunkSize');
      await store.put(raw, sha);
      await txn.completed;
      db.close();

      cache = await IdbBlossomCache.open(factory: factory, chunkSize: 8);
      expect(await cache.get(sha), isNull);
      await cache.close();
    });
  });
}

final _tenBytes = Uint8List.fromList(List.generate(10, (i) => i + 1));

Future<int> _chunkCount(IdbFactory factory) async {
  final db = await factory.open('blossom_cache');
  final txn = db.transaction('blossom_blob', idbModeReadOnly);
  final count = await txn.objectStore('blossom_blob').count();
  await txn.completed;
  db.close();
  return count;
}
