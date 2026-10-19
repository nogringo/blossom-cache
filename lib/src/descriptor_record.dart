import 'blob_descriptor.dart';
import 'blossom_cache.dart';

/// Storage shape of a [BlobDescriptor], shared by the built-in backends.
Map<String, Object?> descriptorToRecord(BlobDescriptor d) => {
  'sha256': d.sha256,
  'size': d.size,
  'type': d.type,
  'uploadedAt': d.uploadedAt.millisecondsSinceEpoch,
  'lastAccessedAt': d.lastAccessedAt.millisecondsSinceEpoch,
  'pinnedBy': d.pinnedBy.toList(),
};

BlobDescriptor descriptorFromRecord(Map record) => BlobDescriptor(
  sha256: record['sha256'] as String,
  size: record['size'] as int,
  type: record['type'] as String?,
  uploadedAt: DateTime.fromMillisecondsSinceEpoch(
    record['uploadedAt'] as int,
    isUtc: true,
  ),
  lastAccessedAt: record['lastAccessedAt'] is int
      ? DateTime.fromMillisecondsSinceEpoch(
          record['lastAccessedAt'] as int,
          isUtc: true,
        )
      : null,
  pinnedBy: holdersOf(record),
);

// Records written before 0.5.0 carry a `pinned` bool instead of holders.
Set<String> holdersOf(Map record) {
  final holders = record['pinnedBy'];
  if (holders is List) return holders.cast<String>().toSet();
  return {if (record['pinned'] == true) BlossomCache.defaultHolder};
}

Map<String, Object?> withHolders(Map record, Set<String> holders) =>
    Map<String, Object?>.from(record)
      ..remove('pinned')
      ..['pinnedBy'] = holders.toList();
