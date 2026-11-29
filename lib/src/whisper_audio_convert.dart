import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_io/io.dart';

/// Class used to convert any audio file to wav
class WhisperAudioConvert {
  ///
  const WhisperAudioConvert({
    required this.audioInput,
    required this.audioOutput,
  });

  /// Input audio file
  final File audioInput;

  /// Output audio file
  /// Overwriten if already exist
  final File audioOutput;

  /// convert [audioInput] to wav file
  ///
  /// Mobile platforms have no bundled transcoder, so the input must already
  /// be a 16 kHz, 16-bit, mono/stereo PCM WAV — the format the native `dr_wav`
  /// reader accepts. Such a file is passed through unchanged. Anything else
  /// returns null, and the caller transcribes the original file, which the
  /// native layer rejects unless it is already conformant.
  Future<File?> convert() async {
    if (Platform.isWindows || Platform.isLinux) {
      return _convertWithFfmpegCli();
    }

    if (_isWhisperCompatibleWav(audioInput)) {
      return audioInput;
    }

    debugPrint(
      'Input is not a 16 kHz 16-bit mono/stereo PCM WAV and no bundled '
      'converter is available; passing audio through unconverted.',
    );
    return null;
  }

  /// Whether [file] is a PCM WAV the native reader can consume: 16 kHz,
  /// 16-bit, mono or stereo.
  bool _isWhisperCompatibleWav(File file) {
    if (!file.existsSync()) {
      return false;
    }
    RandomAccessFile? handle;
    try {
      handle = file.openSync();
      final Uint8List riff = handle.readSync(12);
      if (riff.length < 12 ||
          !_asciiAt(riff, 0, 'RIFF') ||
          !_asciiAt(riff, 8, 'WAVE')) {
        return false;
      }

      final int length = handle.lengthSync();
      int offset = 12;
      while (offset + 8 <= length) {
        handle.setPositionSync(offset);
        final Uint8List chunkHeader = handle.readSync(8);
        if (chunkHeader.length < 8) {
          return false;
        }
        final String id = String.fromCharCodes(chunkHeader, 0, 4);
        final int size = ByteData.sublistView(
          chunkHeader,
          4,
          8,
        ).getUint32(0, Endian.little);
        if (id == 'fmt ') {
          final Uint8List fmt = handle.readSync(size);
          if (fmt.length < 16) {
            return false;
          }
          final ByteData data = ByteData.sublistView(fmt);
          final int audioFormat = data.getUint16(0, Endian.little);
          final int channels = data.getUint16(2, Endian.little);
          final int sampleRate = data.getUint32(4, Endian.little);
          final int bitsPerSample = data.getUint16(14, Endian.little);
          return audioFormat == 1 &&
              (channels == 1 || channels == 2) &&
              sampleRate == 16000 &&
              bitsPerSample == 16;
        }
        // Chunks are word-aligned: an odd size is padded with one byte.
        offset += 8 + size + (size.isOdd ? 1 : 0);
      }
    } on FileSystemException {
      return false;
    } finally {
      handle?.closeSync();
    }
    return false;
  }

  bool _asciiAt(Uint8List bytes, int offset, String text) {
    for (int i = 0; i < text.length; i++) {
      if (bytes[offset + i] != text.codeUnitAt(i)) {
        return false;
      }
    }
    return true;
  }

  /// No bundled transcoder exists for the desktop platforms either, so those
  /// use an `ffmpeg` executable from PATH instead. Returns null when ffmpeg
  /// is missing or fails; callers then transcribe the original file, which
  /// works as long as it is already a 16 kHz mono WAV.
  Future<File?> _convertWithFfmpegCli() async {
    try {
      final ProcessResult result = await Process.run('ffmpeg', [
        '-y',
        '-i',
        audioInput.path,
        '-ar',
        '16000',
        '-ac',
        '1',
        '-c:a',
        'pcm_s16le',
        audioOutput.path,
      ]);
      if (result.exitCode == 0) {
        return audioOutput;
      }
      debugPrint(
        'File convertion error with exitCode ${result.exitCode}: '
        '${result.stderr}',
      );
    } on ProcessException {
      debugPrint(
        'ffmpeg not found on PATH; passing audio through unconverted. '
        'Input must be a 16 kHz mono WAV.',
      );
    }
    return null;
  }
}
