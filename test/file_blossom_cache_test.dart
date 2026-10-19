import 'dart:io';
import 'dart:typed_data';

import 'package:blossom_cache/blossom_cache_io.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'blossom_cache_contract.dart';

const _shaA =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _shaB =
    'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const _shaC =
    'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';

Uint8List _bytes(int size, [int fill = 0]) =>
    Uint8List(size)..fillRange(0, size, fill);

Future<Directory> _tempDir() async {
  final dir = await Directory.systemTemp.createTemp('blossom_cache_test_');
  addTearDown(() => dir.delete(recursive: true));
  return dir;
}

Future<FileBlossomCache> _open(Directory dir) async {
  final cache = await FileBlossomCache.open(path: dir.path);
  addTearDown(cache.close);
  return cache;
}

File _blobFile(Directory dir, String sha256) =>
    File(p.join(dir.path, 'blobs', sha256));

void main() {
  group('FileBlossomCache', () {
    testBlossomCacheContract(() async => _open(await _tempDir()));

    test('blobs and their metadata survive a reopen', () async {
      final dir = await _tempDir();
      var cache = await _open(dir);
      await cache.put(_bytes(3, 7), sha256: _shaA, type: 'image/png');
      await cache.pin(_shaA, by: 'chat');
      final before = await cache.head(_shaA);
      await cache.close();

      cache = await _open(dir);
      expect(await cache.head(_shaA), before);
      expect(await cache.get(_shaA), _bytes(3, 7));
    });

    test('stores each blob as a file named by its hash', () async {
      final dir = await _tempDir();
      final cache = await _open(dir);
      await cache.put(_bytes(4, 1), sha256: _shaA);
      await cache.put(_bytes(4, 2), sha256: _shaB);
      expect(await _blobFile(dir, _shaA).readAsBytes(), _bytes(4, 1));

      await cache.delete(_shaA);
      expect(_blobFile(dir, _shaA).existsSync(), isFalse);

      await cache.clearAllLocalData();
      expect(Directory(p.join(dir.path, 'blobs')).listSync(), isEmpty);
    });

    test('put rejects a sha256 that cannot be a file name', () async {
      final cache = await _open(await _tempDir());
      for (final bad in ['../meta.db', _shaA.toUpperCase(), 'abc']) {
        expect(
          () => cache.put(_bytes(1), sha256: bad),
          throwsArgumentError,
          reason: bad,
        );
      }
      expect(await cache.list(), isEmpty);
    });

    test('get and delete never reach outside the blobs folder', () async {
      final dir = await _tempDir();
      final cache = await _open(dir);
      final outside = File(p.join(dir.path, 'secret'))..writeAsStringSync('x');

      expect(await cache.get('../secret'), isNull);
      expect(await cache.delete('../secret'), isFalse);
      expect(outside.existsSync(), isTrue);
    });

    test(
      'open drops files without metadata and metadata without a file',
      () async {
        final dir = await _tempDir();
        var cache = await _open(dir);
        await cache.put(_bytes(1), sha256: _shaA);
        await cache.put(_bytes(1), sha256: _shaB);
        await cache.close();

        await _blobFile(dir, _shaB).delete();
        await _blobFile(dir, _shaC).writeAsBytes(_bytes(1));
        final leftover = File(p.join(dir.path, 'blobs', '$_shaC.0.tmp'))
          ..writeAsBytesSync(_bytes(1));

        cache = await _open(dir);
        expect((await cache.list()).map((d) => d.sha256), [_shaA]);
        expect(_blobFile(dir, _shaC).existsSync(), isFalse);
        expect(leftover.existsSync(), isFalse);
      },
    );

    test('get returns null when the file vanished while open', () async {
      final dir = await _tempDir();
      final cache = await _open(dir);
      await cache.put(_bytes(1), sha256: _shaA);
      await _blobFile(dir, _shaA).delete();

      expect(await cache.get(_shaA), isNull);
    });

    test('concurrent writes keep files and metadata in step', () async {
      final dir = await _tempDir();
      final cache = await _open(dir);
      final blobs = [for (var i = 0; i < 20; i++) _bytes(10, i)];

      final descriptors = await Future.wait([
        for (final b in blobs) cache.put(b),
      ]);
      await Future.wait([
        cache.delete(descriptors[0].sha256),
        cache.put(blobs[0]),
        cache.delete(descriptors[1].sha256),
        cache.clearAllLocalData(),
        cache.put(blobs[2]),
      ]);

      final listed = (await cache.list()).map((d) => d.sha256).toSet();
      final onDisk = Directory(
        p.join(dir.path, 'blobs'),
      ).listSync().map((e) => p.basename(e.path)).toSet();
      expect(listed, isNotEmpty);
      expect(onDisk, listed);
      for (final d in descriptors.where((d) => listed.contains(d.sha256))) {
        expect(await cache.get(d.sha256), blobs[descriptors.indexOf(d)]);
      }
    });

    test('BoundedBlossomCache eviction removes the files', () async {
      final dir = await _tempDir();
      final cache = BoundedBlossomCache(inner: await _open(dir), maxSize: 100);
      await cache.put(_bytes(60), sha256: _shaA);
      await Future.delayed(const Duration(milliseconds: 5));
      await cache.put(_bytes(60), sha256: _shaB);

      expect(_blobFile(dir, _shaA).existsSync(), isFalse);
      expect(_blobFile(dir, _shaB).existsSync(), isTrue);
    });
  });
}
