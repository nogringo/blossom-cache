import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Returns the lowercase hex sha256 of [bytes], the key `put` uses when the
/// caller does not supply one.
String sha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();
