import 'dart:typed_data';

import 'package:blossom_cache/blossom_cache.dart';
import 'package:idb_shim/idb_client_memory.dart';
import 'package:test/test.dart';

Future<IdbBlossomCache> _open() =>
    IdbBlossomCache.open(factory: newIdbFactoryMemory());

const _sha1 =
    '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';
const _sha2 =
    '486ea46224d1bb4fb680f34f7c9ad96a8f24ec88be73ea8e5a6c65260e9cb8a7';

Uint8List _bytes(List<int> v) => Uint8List.fromList(v);

void main() {
  group('IdbBlossomCache', () {
    test('put then get returns the bytes', () async {
      final cache = await _open();
      await cache.put(
        _bytes([1, 2, 3]),
        sha256: _sha1,
        type: 'application/octet-stream',
      );
      expect(await cache.get(_sha1), equals(_bytes([1, 2, 3])));
      await cache.close();
    });

    test('get on missing key returns null', () async {
      final cache = await _open();
      expect(await cache.get(_sha1), isNull);
      await cache.close();
    });

    test('head returns descriptor without loading bytes', () async {
      final cache = await _open();
      await cache.put(_bytes([1, 2, 3]), sha256: _sha1, type: 'image/png');
      final d = await cache.head(_sha1);
      expect(d, isNotNull);
      expect(d!.sha256, _sha1);
      expect(d.size, 3);
      expect(d.type, 'image/png');
      expect(d.pinned, isFalse);
      await cache.close();
    });

    test('head on missing key returns null', () async {
      final cache = await _open();
      expect(await cache.head(_sha1), isNull);
      await cache.close();
    });

    test('delete returns true the first time, false after', () async {
      final cache = await _open();
      await cache.put(_bytes([9]), sha256: _sha1);
      expect(await cache.delete(_sha1), isTrue);
      expect(await cache.delete(_sha1), isFalse);
      expect(await cache.get(_sha1), isNull);
      expect(await cache.head(_sha1), isNull);
      await cache.close();
    });

    test('list returns every descriptor', () async {
      final cache = await _open();
      await cache.put(_bytes([1]), sha256: _sha1);
      await cache.put(_bytes([2, 2]), sha256: _sha2);
      final all = await cache.list();
      expect(all.map((d) => d.sha256).toSet(), {_sha1, _sha2});
      await cache.close();
    });

    test('get updates lastAccessedAt; head does not', () async {
      final cache = await _open();
      await cache.put(_bytes([1, 2, 3]), sha256: _sha1);
      final before = (await cache.head(_sha1))!.lastAccessedAt;

      await Future.delayed(const Duration(milliseconds: 5));
      await cache.head(_sha1);
      final afterHead = (await cache.head(_sha1))!.lastAccessedAt;
      expect(
        afterHead,
        equals(before),
        reason: 'head must not update lastAccessedAt',
      );

      await Future.delayed(const Duration(milliseconds: 5));
      await cache.get(_sha1);
      final afterGet = (await cache.head(_sha1))!.lastAccessedAt;
      expect(
        afterGet.isAfter(before),
        isTrue,
        reason: 'get must update lastAccessedAt',
      );

      await cache.close();
    });

    test('pin/unpin toggle the flag and report state changes', () async {
      final cache = await _open();
      await cache.put(_bytes([1]), sha256: _sha1);

      expect(await cache.pin(_sha1), isTrue);
      expect((await cache.head(_sha1))!.pinned, isTrue);
      expect(await cache.pin(_sha1), isFalse, reason: 'no-op repin');

      expect(await cache.unpin(_sha1), isTrue);
      expect((await cache.head(_sha1))!.pinned, isFalse);
      expect(await cache.unpin(_sha1), isFalse, reason: 'no-op reunpin');

      await cache.close();
    });

    test('pin/unpin on missing key returns false', () async {
      final cache = await _open();
      expect(await cache.pin(_sha1), isFalse);
      expect(await cache.unpin(_sha1), isFalse);
      await cache.close();
    });

    test('blob stays pinned until every holder releases it', () async {
      final cache = await _open();
      await cache.put(_bytes([1]), sha256: _sha1, pinBy: 'chat');

      expect(await cache.pin(_sha1, by: 'profile'), isTrue);
      expect(await cache.pin(_sha1, by: 'chat'), isFalse, reason: 'held');
      expect((await cache.head(_sha1))!.pinnedBy, {'chat', 'profile'});

      expect(await cache.unpin(_sha1, by: 'chat'), isTrue);
      expect((await cache.head(_sha1))!.pinned, isTrue);
      expect(await cache.unpin(_sha1, by: 'chat'), isFalse, reason: 'gone');

      expect(await cache.unpin(_sha1, by: 'profile'), isTrue);
      expect((await cache.head(_sha1))!.pinned, isFalse);
      await cache.close();
    });

    test('unpinAll releases only that holder and counts blobs', () async {
      final cache = await _open();
      await cache.put(_bytes([1]), sha256: _sha1, pinBy: 'alice');
      await cache.pin(_sha1, by: 'bob');
      await cache.put(_bytes([2]), sha256: _sha2, pinBy: 'alice');

      expect(await cache.unpinAll('alice'), 2);
      expect((await cache.head(_sha1))!.pinnedBy, {'bob'});
      expect((await cache.head(_sha2))!.pinned, isFalse);
      expect(await cache.unpinAll('alice'), 0);
      await cache.close();
    });

    test('put keeps existing holders and adds pinBy', () async {
      final cache = await _open();
      await cache.put(_bytes([1]), sha256: _sha1, pinBy: 'chat');
      await cache.put(_bytes([1, 2]), sha256: _sha1);
      expect((await cache.head(_sha1))!.pinnedBy, {'chat'});

      await cache.put(_bytes([1, 2]), sha256: _sha1, pinBy: 'profile');
      expect((await cache.head(_sha1))!.pinnedBy, {'chat', 'profile'});
      await cache.close();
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

    test('delete ignores pinned flag (manual delete works)', () async {
      final cache = await _open();
      await cache.put(
        _bytes([1]),
        sha256: _sha1,
        pinBy: BlossomCache.defaultHolder,
      );
      expect(await cache.delete(_sha1), isTrue);
      expect(await cache.head(_sha1), isNull);
      await cache.close();
    });

    test('put overwrites and refreshes uploadedAt', () async {
      final cache = await _open();
      await cache.put(_bytes([1]), sha256: _sha1);
      final first = (await cache.head(_sha1))!.uploadedAt;
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes([1, 2]), sha256: _sha1);
      final second = (await cache.head(_sha1))!;
      expect(second.size, 2);
      expect(second.uploadedAt.isAfter(first), isTrue);
      await cache.close();
    });

    test('put without sha256 computes the hash from the bytes', () async {
      final cache = await _open();
      // sha256('hello') == _sha1.
      final bytes = Uint8List.fromList('hello'.codeUnits);

      final descriptor = await cache.put(bytes);

      expect(descriptor.sha256, _sha1);
      expect(await cache.get(_sha1), equals(bytes));
      await cache.close();
    });

    test('clearAllLocalData removes everything, pinned included', () async {
      final cache = await _open();
      await cache.put(
        _bytes([1, 2, 3]),
        sha256: _sha1,
        pinBy: BlossomCache.defaultHolder,
      );
      await cache.put(_bytes([4, 5]), sha256: _sha2);

      await cache.clearAllLocalData();

      expect(await cache.list(), isEmpty);
      expect(await cache.get(_sha1), isNull);
      expect(await cache.head(_sha2), isNull);

      await cache.clearAllLocalData();
      expect(await cache.list(), isEmpty);

      await cache.put(_bytes([7]), sha256: _sha1);
      expect(await cache.get(_sha1), equals(_bytes([7])));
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
  });
}
