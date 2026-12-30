import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// The sha git (and so GitHub's Contents API) assigns to a file with these
/// exact bytes. Comparing it with the remote file's `sha` tells whether an
/// upload would change anything, without downloading the remote file.
String gitBlobSha(List<int> bytes) {
  // Piece by piece: a list of header and file together would take many
  // times the memory of the file itself.
  late final Digest digest;
  final input = sha1.startChunkedConversion(
    ChunkedConversionSink.withCallback((digests) => digest = digests.single),
  );
  input.add(utf8.encode('blob ${bytes.length}\u0000'));
  for (var start = 0; start < bytes.length; start += _piece) {
    final end = min(start + _piece, bytes.length);
    input.addSlice(bytes, start, end, false);
  }
  input.close();
  return digest.toString();
}

const _piece = 64 * 1024;
