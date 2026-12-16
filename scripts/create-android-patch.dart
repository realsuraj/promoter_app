import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../lib/core/updates/apk_patch.dart';

const _minChunkSize = 2048;
const _maxChunkSize = 16384;
final _random = Random(240513);
final _gear = List.generate(256, (_) => _random.nextInt(1 << 32));

Iterable<({int offset, int length, int key})> _chunks(Uint8List bytes) sync* {
  var start = 0;
  var rolling = 0;
  for (var index = 0; index < bytes.length; index++) {
    rolling = ((rolling << 1) + _gear[bytes[index]]) & 0xffffffff;
    final length = index + 1 - start;
    final boundary = (rolling & 0xfff) == 0 || length == _maxChunkSize;
    if (index + 1 < bytes.length && (length < _minChunkSize || !boundary)) {
      continue;
    }
    final key = Object.hash(rolling, length, bytes[start], bytes[index]);
    yield (offset: start, length: length, key: key);
    start = index + 1;
    rolling = 0;
  }
}

bool _equalRange(
  Uint8List left,
  int offset,
  Uint8List right,
  int start,
  int size,
) {
  for (var index = 0; index < size; index++) {
    if (left[offset + index] != right[start + index]) return false;
  }
  return true;
}

void _writePatch(Uint8List oldApk, Uint8List newApk, RandomAccessFile output) {
  final positions = {for (final chunk in _chunks(oldApk)) chunk.key: chunk};
  output.writeFromSync(apkPatchMagic);
  var start = 0;
  var length = 0;
  int? copyOffset;

  void flush() {
    if (length == 0) return;
    final offset = copyOffset;
    final header = ByteData(offset == null ? 4 : 8);
    header.setInt32(0, offset == null ? length : -length);
    if (offset != null) header.setUint32(4, offset);
    output.writeFromSync(header.buffer.asUint8List());
    if (offset == null) output.writeFromSync(newApk, start, start + length);
  }

  for (final chunk in _chunks(newApk)) {
    final old = positions[chunk.key];
    final offset =
        old != null &&
                old.length == chunk.length &&
                _equalRange(
                  oldApk,
                  old.offset,
                  newApk,
                  chunk.offset,
                  chunk.length,
                )
            ? old.offset
            : null;
    final nextOffset = copyOffset == null ? null : copyOffset! + length;
    if (offset != nextOffset) {
      flush();
      start = chunk.offset;
      length = 0;
      copyOffset = offset;
    }
    length += chunk.length;
  }
  flush();
}

Future<void> main(List<String> args) async {
  if (args.length != 3) {
    stderr.writeln(
      'Usage: dart scripts/create-android-patch.dart BASE.apk NEW.apk OUTPUT.patch',
    );
    exitCode = 64;
    return;
  }
  final base = File(args[0]);
  final target = File(args[1]);
  final patch = File(args[2]);
  final oldApk = await base.readAsBytes();
  final newApk = await target.readAsBytes();
  final scratch = await Directory.systemTemp.createTemp('promoter-apk-patch-');
  final rebuilt = File('${scratch.path}/rebuilt.apk');
  final raw = File('${scratch.path}/instructions');
  try {
    final output = raw.openSync(mode: FileMode.write);
    try {
      _writePatch(oldApk, newApk, output);
    } finally {
      output.closeSync();
    }
    await raw.openRead().transform(gzip.encoder).pipe(patch.openWrite());
    await applyApkPatch(
      base: base,
      patch: patch,
      output: rebuilt,
      outputSize: newApk.length,
    );
    if (!_equalRange(
      newApk,
      0,
      await rebuilt.readAsBytes(),
      0,
      newApk.length,
    )) {
      throw StateError('The patch did not reproduce the signed APK');
    }
    stdout.writeln(
      'Verified ${await patch.length()} patch bytes for ${newApk.length} APK bytes.',
    );
  } finally {
    if (await rebuilt.exists()) await rebuilt.delete();
    if (await raw.exists()) await raw.delete();
    await scratch.delete();
  }
}
