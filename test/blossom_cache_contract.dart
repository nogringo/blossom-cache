import 'dart:typed_data';

import 'package:blossom_cache/blossom_cache.dart';
import 'package:test/test.dart';

const _sha1 =
    '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';
const _sha2 =
    '486ea46224d1bb4fb680f34f7c9ad96a8f24ec88be73ea8e5a6c65260e9cb8a7';

Uint8List _bytes(List<int> v) => Uint8List.fromList(v);

Future<List<int>> _collect(Stream<List<int>>? stream) async => [
  for (final chunk in await stream!.toList()) ...chunk,
];

/// Behavior every [BlossomCache] must share. [open] returns a fresh, empty
/// cache and registers its own teardown.
void testBlossomCacheContract(Future<BlossomCache> Function() open) {
  test('put then get returns the bytes', () async {
    final cache = await open();
    await cache.put(
      _bytes([1, 2, 3]),
      sha256: _sha1,
      type: 'application/octet-stream',
    );
    expect(await cache.get(_sha1), equals(_bytes([1, 2, 3])));
  });

  test('get on missing key returns null', () async {
    final cache = await open();
    expect(await cache.get(_sha1), isNull);
  });

  test('head returns descriptor without loading bytes', () async {
    final cache = await open();
    await cache.put(_bytes([1, 2, 3]), sha256: _sha1, type: 'image/png');
    final d = await cache.head(_sha1);
    expect(d, isNotNull);
    expect(d!.sha256, _sha1);
    expect(d.size, 3);
    expect(d.type, 'image/png');
    expect(d.pinned, isFalse);
  });

  test('head on missing key returns null', () async {
    final cache = await open();
    expect(await cache.head(_sha1), isNull);
  });

  test('delete returns true the first time, false after', () async {
    final cache = await open();
    await cache.put(_bytes([9]), sha256: _sha1);
    expect(await cache.delete(_sha1), isTrue);
    expect(await cache.delete(_sha1), isFalse);
    expect(await cache.get(_sha1), isNull);
    expect(await cache.head(_sha1), isNull);
  });

  test('list returns every descriptor', () async {
    final cache = await open();
    await cache.put(_bytes([1]), sha256: _sha1);
    await cache.put(_bytes([2, 2]), sha256: _sha2);
    final all = await cache.list();
    expect(all.map((d) => d.sha256).toSet(), {_sha1, _sha2});
  });

  test('get updates lastAccessedAt; head does not', () async {
    final cache = await open();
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
  });

  test('pin/unpin toggle the flag and report state changes', () async {
    final cache = await open();
    await cache.put(_bytes([1]), sha256: _sha1);

    expect(await cache.pin(_sha1), isTrue);
    expect((await cache.head(_sha1))!.pinned, isTrue);
    expect(await cache.pin(_sha1), isFalse, reason: 'no-op repin');

    expect(await cache.unpin(_sha1), isTrue);
    expect((await cache.head(_sha1))!.pinned, isFalse);
    expect(await cache.unpin(_sha1), isFalse, reason: 'no-op reunpin');
  });

  test('pin/unpin on missing key returns false', () async {
    final cache = await open();
    expect(await cache.pin(_sha1), isFalse);
    expect(await cache.unpin(_sha1), isFalse);
  });

  test('blob stays pinned until every holder releases it', () async {
    final cache = await open();
    await cache.put(_bytes([1]), sha256: _sha1, pinBy: 'chat');

    expect(await cache.pin(_sha1, by: 'profile'), isTrue);
    expect(await cache.pin(_sha1, by: 'chat'), isFalse, reason: 'held');
    expect((await cache.head(_sha1))!.pinnedBy, {'chat', 'profile'});

    expect(await cache.unpin(_sha1, by: 'chat'), isTrue);
    expect((await cache.head(_sha1))!.pinned, isTrue);
    expect(await cache.unpin(_sha1, by: 'chat'), isFalse, reason: 'gone');

    expect(await cache.unpin(_sha1, by: 'profile'), isTrue);
    expect((await cache.head(_sha1))!.pinned, isFalse);
  });

  test('unpinAll releases only that holder and counts blobs', () async {
    final cache = await open();
    await cache.put(_bytes([1]), sha256: _sha1, pinBy: 'alice');
    await cache.pin(_sha1, by: 'bob');
    await cache.put(_bytes([2]), sha256: _sha2, pinBy: 'alice');

    expect(await cache.unpinAll('alice'), 2);
    expect((await cache.head(_sha1))!.pinnedBy, {'bob'});
    expect((await cache.head(_sha2))!.pinned, isFalse);
    expect(await cache.unpinAll('alice'), 0);
  });

  test('put keeps existing holders and adds pinBy', () async {
    final cache = await open();
    await cache.put(_bytes([1]), sha256: _sha1, pinBy: 'chat');
    await cache.put(_bytes([1, 2]), sha256: _sha1);
    expect((await cache.head(_sha1))!.pinnedBy, {'chat'});

    await cache.put(_bytes([1, 2]), sha256: _sha1, pinBy: 'profile');
    expect((await cache.head(_sha1))!.pinnedBy, {'chat', 'profile'});
  });

  test('delete ignores pinned flag (manual delete works)', () async {
    final cache = await open();
    await cache.put(
      _bytes([1]),
      sha256: _sha1,
      pinBy: BlossomCache.defaultHolder,
    );
    expect(await cache.delete(_sha1), isTrue);
    expect(await cache.head(_sha1), isNull);
  });

  test('put overwrites and refreshes uploadedAt', () async {
    final cache = await open();
    await cache.put(_bytes([1]), sha256: _sha1);
    final first = (await cache.head(_sha1))!.uploadedAt;
    await Future.delayed(const Duration(milliseconds: 5));
    await cache.put(_bytes([1, 2]), sha256: _sha1);
    final second = (await cache.head(_sha1))!;
    expect(second.size, 2);
    expect(second.uploadedAt.isAfter(first), isTrue);
    expect(await cache.get(_sha1), equals(_bytes([1, 2])));
  });

  test('put without sha256 computes the hash from the bytes', () async {
    final cache = await open();
    // sha256('hello') == _sha1.
    final bytes = Uint8List.fromList('hello'.codeUnits);

    final descriptor = await cache.put(bytes);

    expect(descriptor.sha256, _sha1);
    expect(await cache.get(_sha1), equals(bytes));
  });

  test('getStream reads the whole blob or a range', () async {
    final cache = await open();
    await cache.put(_bytes([1, 2, 3, 4, 5]), sha256: _sha1);

    expect(await _collect(await cache.getStream(_sha1)), [1, 2, 3, 4, 5]);
    expect(await _collect(await cache.getStream(_sha1, start: 1, end: 4)), [
      2,
      3,
      4,
    ]);
    expect(await _collect(await cache.getStream(_sha1, start: 3)), [4, 5]);
    expect(await _collect(await cache.getStream(_sha1, start: 5)), isEmpty);
  });

  test('getStream on missing key returns null', () async {
    final cache = await open();
    expect(await cache.getStream(_sha1), isNull);
  });

  test('getStream rejects a range outside the blob', () async {
    final cache = await open();
    await cache.put(_bytes([1, 2, 3]), sha256: _sha1);

    await expectLater(cache.getStream(_sha1, start: -1), throwsRangeError);
    await expectLater(cache.getStream(_sha1, start: 4), throwsRangeError);
    await expectLater(cache.getStream(_sha1, end: 4), throwsRangeError);
    await expectLater(
      cache.getStream(_sha1, start: 2, end: 1),
      throwsRangeError,
    );
  });

  test('getStream updates lastAccessedAt', () async {
    final cache = await open();
    await cache.put(_bytes([1, 2, 3]), sha256: _sha1);
    final before = (await cache.head(_sha1))!.lastAccessedAt;

    await Future.delayed(const Duration(milliseconds: 5));
    await _collect(await cache.getStream(_sha1));

    final after = (await cache.head(_sha1))!.lastAccessedAt;
    expect(after.isAfter(before), isTrue);
  });

  test('putStream stores every chunk and computes the hash', () async {
    final cache = await open();
    // 'hello', split across chunks.
    final chunks = Stream.fromIterable([
      [104, 101],
      [108, 108, 111],
    ]);

    final d = await cache.putStream(chunks, type: 'text/plain');

    expect(d.sha256, _sha1);
    expect(d.size, 5);
    expect(d.type, 'text/plain');
    expect(await cache.get(_sha1), 'hello'.codeUnits);
  });

  test('putStream uses the given sha256 and keeps holders', () async {
    final cache = await open();
    await cache.put(_bytes([1]), sha256: _sha2, pinBy: 'chat');

    final d = await cache.putStream(
      Stream.fromIterable([
        [1],
        [2],
      ]),
      sha256: _sha2,
      pinBy: 'profile',
    );

    expect(d.pinnedBy, {'chat', 'profile'});
    expect(await cache.get(_sha2), [1, 2]);
  });

  test('clearAllLocalData removes everything, pinned included', () async {
    final cache = await open();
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
  });
}
