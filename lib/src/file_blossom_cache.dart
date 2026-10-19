import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sembast/sembast_io.dart';

import 'blob_descriptor.dart';
import 'blossom_cache.dart';
import 'descriptor_record.dart';
import 'sha256_hex.dart';

/// A [BlossomCache] that stores each blob as its own file and keeps only the
/// metadata in a small sembast database. Memory use does not grow with the
/// size of the blobs, so it fits caches of tens of gigabytes. Native and
/// server only.
///
/// [open] takes a directory dedicated to the cache. It holds `meta.db` and a
/// `blobs/` folder with one file per blob, named by its sha256:
///
/// ```dart
/// // Flutter, with package:path_provider
/// final support = await getApplicationSupportDirectory();
/// final cache = await FileBlossomCache.open(
///   path: p.join(support.path, 'blossom_cache'),
/// );
/// ```
///
/// Keys become file names, so they must be lowercase hex sha256 strings.
class FileBlossomCache implements BlossomCache {
  static final _meta = stringMapStoreFactory.store('blossom_meta');
  static final _keyPattern = RegExp(r'^[0-9a-f]{64}$');

  /// The directory holding the cache.
  final String path;
  final Directory _blobs;
  Database? _db;
  Future<void> _lastWrite = Future.value();
  var _tempCount = 0;

  FileBlossomCache._(this.path, this._blobs, this._db);

  /// Opens (or creates) the cache in the directory at [path].
  ///
  /// Files without metadata and metadata without a file, left behind by a
  /// crash or by the system clearing the directory, are dropped on open.
  static Future<FileBlossomCache> open({required String path}) async {
    final blobs = Directory(p.join(path, 'blobs'));
    await blobs.create(recursive: true);
    final db = await databaseFactoryIo.openDatabase(p.join(path, 'meta.db'));
    final cache = FileBlossomCache._(path, blobs, db);
    await cache._reconcile();
    return cache;
  }

  /// Closes the metadata database. Subsequent operations will throw.
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  Database get _required {
    final db = _db;
    if (db == null) {
      throw StateError('FileBlossomCache is closed. Re-open it with open().');
    }
    return db;
  }

  File _blobFile(String sha256) => File(p.join(_blobs.path, sha256));

  // Files and metadata cannot share a transaction, so every operation that
  // touches both runs alone to keep them in step.
  Future<T> _serialized<T>(Future<T> Function() action) {
    final result = _lastWrite.then((_) => action());
    _lastWrite = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<void> _reconcile() async {
    final db = _required;
    final keys = (await _meta.findKeys(db)).toSet();
    final onDisk = <String>{};
    for (final entity in await _blobs.list(followLinks: false).toList()) {
      final name = p.basename(entity.path);
      if (entity is File && keys.contains(name)) {
        onDisk.add(name);
      } else {
        await entity.delete(recursive: true);
      }
    }
    final missing = keys.difference(onDisk);
    if (missing.isNotEmpty) await _meta.records(missing).delete(db);
  }

  @override
  Future<BlobDescriptor> put(
    Uint8List bytes, {
    String? sha256,
    String? type,
    String? pinBy,
  }) async {
    final key = sha256 ?? sha256Hex(bytes);
    if (!_keyPattern.hasMatch(key)) {
      throw ArgumentError.value(key, 'sha256', 'must be 64 lowercase hex');
    }
    final db = _required;

    // Written aside then renamed, so a reader never sees a partial file.
    final temp = File(p.join(_blobs.path, '$key.${_tempCount++}.tmp'));
    try {
      await temp.writeAsBytes(bytes, flush: true);
      return await _serialized(() async {
        await temp.rename(_blobFile(key).path);
        return db.transaction((txn) async {
          final record = _meta.record(key);
          final previous = await record.get(txn);
          final now = DateTime.now().toUtc();
          final descriptor = BlobDescriptor(
            sha256: key,
            size: bytes.length,
            type: type,
            uploadedAt: now,
            lastAccessedAt: now,
            pinnedBy: {if (previous != null) ...holdersOf(previous), ?pinBy},
          );
          await record.put(txn, descriptorToRecord(descriptor));
          return descriptor;
        });
      });
    } finally {
      await _deleteIfExists(temp);
    }
  }

  @override
  Future<Uint8List?> get(String sha256) async {
    if (!_keyPattern.hasMatch(sha256)) return null;
    final db = _required;
    final Uint8List bytes;
    try {
      bytes = await _blobFile(sha256).readAsBytes();
    } on PathNotFoundException {
      return null;
    }
    final updated = await _meta.record(sha256).update(db, {
      'lastAccessedAt': DateTime.now().toUtc().millisecondsSinceEpoch,
    });
    return updated == null ? null : bytes;
  }

  @override
  Future<BlobDescriptor?> head(String sha256) async {
    final record = await _meta.record(sha256).get(_required);
    return record == null ? null : descriptorFromRecord(record);
  }

  @override
  Future<bool> delete(String sha256) async {
    if (!_keyPattern.hasMatch(sha256)) return false;
    final db = _required;
    return _serialized(() async {
      final deleted = await _meta.record(sha256).delete(db);
      await _deleteIfExists(_blobFile(sha256));
      return deleted != null;
    });
  }

  @override
  Future<bool> pin(String sha256, {String by = BlossomCache.defaultHolder}) =>
      _updateHolders(sha256, (holders) => holders.add(by));

  @override
  Future<bool> unpin(String sha256, {String by = BlossomCache.defaultHolder}) =>
      _updateHolders(sha256, (holders) => holders.remove(by));

  Future<bool> _updateHolders(
    String sha256,
    bool Function(Set<String> holders) change,
  ) => _required.transaction((txn) async {
    final record = _meta.record(sha256);
    final value = await record.get(txn);
    if (value == null) return false;
    final holders = holdersOf(value);
    if (!change(holders)) return false;
    await record.put(txn, withHolders(value, holders));
    return true;
  });

  @override
  Future<int> unpinAll(String by) => _required.transaction((txn) async {
    var released = 0;
    for (final snapshot in await _meta.find(txn)) {
      final holders = holdersOf(snapshot.value);
      if (!holders.remove(by)) continue;
      await snapshot.ref.put(txn, withHolders(snapshot.value, holders));
      released++;
    }
    return released;
  });

  @override
  Future<List<BlobDescriptor>> list() async => [
    for (final snapshot in await _meta.find(_required))
      descriptorFromRecord(snapshot.value),
  ];

  @override
  Future<void> clearAllLocalData() async {
    final db = _required;
    await _serialized(() async {
      await _meta.delete(db);
      // Temp files of puts still waiting their turn are kept.
      for (final entity in await _blobs.list(followLinks: false).toList()) {
        if (_keyPattern.hasMatch(p.basename(entity.path))) {
          await entity.delete(recursive: true);
        }
      }
    });
  }

  static Future<void> _deleteIfExists(File file) async {
    try {
      await file.delete();
    } on PathNotFoundException catch (_) {}
  }
}
