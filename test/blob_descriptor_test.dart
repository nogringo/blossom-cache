import 'dart:convert';

import 'package:blossom_cache/blossom_cache.dart';
import 'package:test/test.dart';

const _sha = '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';

BlobDescriptor _roundTrip(BlobDescriptor d) =>
    BlobDescriptor.fromMap(jsonDecode(jsonEncode(d.toMap())));

void main() {
  group('BlobDescriptor.toMap/fromMap', () {
    test('round-trips through JSON with holders and microseconds', () {
      final d = BlobDescriptor(
        sha256: _sha,
        size: 42,
        type: 'image/png',
        uploadedAt: DateTime.utc(2026, 12, 13, 10, 0, 0, 0, 123),
        lastAccessedAt: DateTime.utc(2026, 12, 13, 11, 30, 0, 456, 789),
        pinnedBy: {'chat', 'alice'},
      );

      expect(_roundTrip(d), d);
    });

    test('round-trips a descriptor without type or holders', () {
      final d = BlobDescriptor(
        sha256: _sha,
        size: 0,
        uploadedAt: DateTime.utc(2026, 12, 13),
      );

      final back = _roundTrip(d);

      expect(back, d);
      expect(back.type, isNull);
      expect(back.pinned, isFalse);
    });

    test('missing lastAccessedAt and pinnedBy fall back to defaults', () {
      final uploaded = DateTime.utc(2026, 12, 13);
      final d = BlobDescriptor.fromMap({
        'sha256': _sha,
        'size': 3,
        'uploadedAt': uploaded.microsecondsSinceEpoch,
      });

      expect(d.lastAccessedAt, uploaded);
      expect(d.pinnedBy, isEmpty);
    });
  });
}
