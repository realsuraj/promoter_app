import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

const apkPatchMagic = [0x50, 0x41, 0x50, 0x01];
const _bufferSize = 128 * 1024;

Future<void> applyApkPatch({
  required File base,
  required File patch,
  required File output,
  required int outputSize,
}) async {
  final source = await base.open();
  try {
    final input = _PatchReader(patch);
    try {
      final magic = await _readExactly(input.read, apkPatchMagic.length);
      for (var index = 0; index < magic.length; index++) {
        if (magic[index] != apkPatchMagic[index]) {
          throw const FormatException('Unsupported APK patch');
        }
      }
      final baseSize = await source.length();
      final target = await output.open(mode: FileMode.write);
      try {
        var remaining = outputSize;
        while (remaining > 0) {
          final command = ByteData.sublistView(
            await _readExactly(input.read, 4),
          );
          final length = command.getInt32(0);
          final count = length.abs();
          if (count == 0 || count > remaining) {
            throw const FormatException('Invalid APK patch length');
          }
          if (length < 0) {
            final offset = ByteData.sublistView(
              await _readExactly(input.read, 4),
            ).getUint32(0);
            if (offset + count > baseSize) {
              throw const FormatException(
                'APK patch reads outside the installed APK',
              );
            }
            await source.setPosition(offset);
            await _copy(source.read, target, count);
          } else {
            await _copy(input.read, target, count);
          }
          remaining -= count;
        }
        if ((await input.read(1)).isNotEmpty) {
          throw const FormatException('Unexpected trailing APK patch data');
        }
      } finally {
        await target.close();
      }
    } finally {
      await input.cancel();
    }
  } finally {
    await source.close();
  }
}

Future<Uint8List> _readExactly(
  Future<Uint8List> Function(int) read,
  int count,
) async {
  final bytes = await read(count);
  if (bytes.length != count) throw const FormatException('Truncated APK patch');
  return bytes;
}

Future<void> _copy(
  Future<Uint8List> Function(int) read,
  RandomAccessFile to,
  int count,
) async {
  var remaining = count;
  while (remaining > 0) {
    final size = remaining > _bufferSize ? _bufferSize : remaining;
    await to.writeFrom(await _readExactly(read, size));
    remaining -= size;
  }
}

class _PatchReader {
  _PatchReader(File patch)
    : _stream = StreamIterator(patch.openRead().transform(gzip.decoder));

  final StreamIterator<List<int>> _stream;
  List<int> _chunk = const [];
  int _offset = 0;

  Future<Uint8List> read(int count) async {
    final bytes = Uint8List(count);
    var written = 0;
    while (written < count) {
      if (_offset == _chunk.length) {
        if (!await _stream.moveNext())
          return Uint8List.sublistView(bytes, 0, written);
        _chunk = _stream.current;
        _offset = 0;
      }
      final available = _chunk.length - _offset;
      final remaining = count - written;
      final length = available < remaining ? available : remaining;
      bytes.setRange(written, written + length, _chunk, _offset);
      written += length;
      _offset += length;
    }
    return bytes;
  }

  Future<void> cancel() => _stream.cancel();
}
