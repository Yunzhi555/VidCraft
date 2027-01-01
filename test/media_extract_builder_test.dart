import 'package:flutter_test/flutter_test.dart';
import 'package:simple_video_converter/models/audio_track.dart';
import 'package:simple_video_converter/models/video_metadata.dart';
import 'package:simple_video_converter/services/media_extract_builder.dart';
import 'package:simple_video_converter/services/preferences_service.dart';

void main() {
  const meta = VideoMetadata(
    durationMs: 60000,
    width: 1920,
    height: 1080,
    videoCodec: 'hevc',
    audioCodec: 'aac',
    audioTracks: [
      AudioTrack(codec: 'aac', channels: 2, isDefault: true),
      AudioTrack(codec: 'ac3', channels: 6, language: 'en'),
    ],
  );

  group('MediaExtractBuilder.buildAudio', () {
    test('MP3 default encodes selected track with bitrate and strip metadata', () {
      final plan = MediaExtractBuilder.buildAudio(
        inputPath: '/in/video.mp4',
        outputPath: '/out/audio.mp3',
        options: const AudioExtractOptions(format: ExtractAudioFormat.mp3),
        startSec: 2.5,
        endSec: 12.25,
        trackIndex: 1,
        trackCodec: 'ac3',
      );
      expect(plan.extension, 'mp3');
      final a = plan.arguments;
      expect(a.last, '/out/audio.mp3');
      expect(a[a.length - 2], '-y');
      expect(a, containsAllInOrder(['-ss', '2.500', '-t', '9.750', '-i', '/in/video.mp4']));
      expect(a, containsAllInOrder(['-map', '0:a:1', '-vn']));
      expect(a, containsAllInOrder(['-c:a', 'libmp3lame', '-b:a', '192k']));
      expect(a, containsAllInOrder(['-map_metadata', '-1', '-map_chapters', '-1']));
    });

    test('special characters and quotes in paths stay one exact argv element', () {
      const weirdIn = 'saf:path with space "quoted" \\ 中文.mp4';
      const weirdOut = '/tmp/out file "x" \\ 音轨.mp3';
      final plan = MediaExtractBuilder.buildAudio(
        inputPath: weirdIn,
        outputPath: weirdOut,
        options: const AudioExtractOptions(),
        startSec: 0,
        endSec: 10,
      );
      expect(plan.arguments, contains(weirdIn));
      expect(plan.arguments.last, weirdOut);
      expect(plan.arguments[plan.arguments.indexOf('-i') + 1], weirdIn);
    });

    test('stream copy uses codec-specific extension and avoids negative ts', () {
      final plan = MediaExtractBuilder.buildAudio(
        inputPath: 'in.mkv',
        outputPath: 'out.m4a',
        options: const AudioExtractOptions(format: ExtractAudioFormat.copy, stripMetadata: false),
        startSec: 0,
        endSec: 60,
        trackCodec: 'aac',
      );
      expect(plan.extension, 'm4a');
      expect(plan.arguments, containsAllInOrder(['-c:a', 'copy', '-avoid_negative_ts', 'make_zero']));
      expect(plan.arguments, isNot(contains('-b:a')));
      expect(plan.arguments, isNot(contains('-map_metadata')));
      expect(MediaExtractBuilder.losslessAudioExtension('ac3'), 'ac3');
      expect(MediaExtractBuilder.losslessAudioExtension('pcm_s16le'), 'wav');
      expect(MediaExtractBuilder.losslessAudioExtension('dts'), 'dts');
      expect(MediaExtractBuilder.losslessAudioExtension('unknown_x'), 'mka');
    });

    test('channels and sample rate flags applied when specified', () {
      final plan = MediaExtractBuilder.buildAudio(
        inputPath: 'in.mp4',
        outputPath: 'out.wav',
        options: const AudioExtractOptions(format: ExtractAudioFormat.wav, channels: 1, sampleRate: 44100),
        startSec: 0,
        endSec: 5,
      );
      expect(plan.arguments, containsAllInOrder(['-ac', '1']));
      expect(plan.arguments, containsAllInOrder(['-ar', '44100']));
      expect(plan.arguments, isNot(contains('-b:a')));
    });
  });

  group('MediaExtractBuilder.buildVideo', () {
    test('pure video lossless stream copy drops audio and adds hvc1 tag', () {
      final plan = MediaExtractBuilder.buildVideo(
        inputPath: 'in.mp4',
        outputPath: 'out.mp4',
        metadata: meta,
        options: const VideoExtractOptions(streamCopy: true, keepAudio: false),
        startSec: 0,
        endSec: 60,
      );
      expect(plan.extension, 'mp4');
      expect(plan.arguments, containsAllInOrder(['-map', '0:V:0', '-c:v', 'copy', '-tag:v', 'hvc1', '-an']));
      expect(plan.fallbackArguments, isNull);
    });

    test('keepAudio picks mkv when source audio is ac3 or mp4 when aac', () {
      final mkvPlan = MediaExtractBuilder.buildVideo(
        inputPath: 'in.mkv',
        outputPath: 'out.mkv',
        metadata: meta.copyWithAudioCodecForTest('ac3'),
        options: const VideoExtractOptions(streamCopy: true, keepAudio: true),
        startSec: 0,
        endSec: 60,
      );
      expect(mkvPlan.extension, 'mkv');
      expect(mkvPlan.arguments, containsAllInOrder(['-map', '0:a?', '-c:a', 'copy']));

      expect(
        MediaExtractBuilder.videoCopyContainer(sourceVideoCodec: 'h264', keepAudio: true, sourceAudioCodec: 'aac'),
        'mp4',
      );
      expect(
        MediaExtractBuilder.videoCopyContainer(sourceVideoCodec: 'vp9', keepAudio: false, sourceAudioCodec: 'opus'),
        'mkv',
      );
    });

    test('hardware reencode has bitrate and software fallback builder works', () {
      const opts = VideoExtractOptions(streamCopy: false, videoCodec: 'h265', crf: 28, hardwareEncoder: true);
      final hw = MediaExtractBuilder.buildVideo(
        inputPath: 'in.mp4',
        outputPath: 'out.mp4',
        metadata: const VideoMetadata(durationMs: 10000, width: 1280, height: 720, videoCodec: 'h264'),
        options: opts,
        startSec: 0,
        endSec: 10,
      );
      expect(hw.arguments, contains('hevc_mediacodec'));
      expect(hw.arguments, contains('-b:v'));
      expect(hw.fallbackArguments, isNotNull);
      expect(hw.fallbackArguments, contains('libx265'));
      expect(hw.fallbackArguments, containsAllInOrder(['-crf', '28']));

      final sw = MediaExtractBuilder.buildVideo(
        inputPath: 'in "q".mp4',
        outputPath: 'out.mp4',
        metadata: const VideoMetadata(durationMs: 10000, width: 1280, height: 720, videoCodec: 'h264'),
        options: opts.copyWith(hardwareEncoder: false),
        startSec: 0,
        endSec: 10,
      );
      expect(sw.fallbackArguments, isNull);
      expect(sw.arguments, contains('libx265'));
      expect(sw.arguments, isNot(contains('hevc_mediacodec')));
      expect(MediaExtractBuilder.replaceInputPath(sw.arguments, 'saf:99')[MediaExtractBuilder.replaceInputPath(sw.arguments, 'saf:99').lastIndexOf('-i') + 1], 'saf:99');
    });
  });

  test('PreferencesService.applyNamingStrategy covers all options', () {
    expect(PreferencesService.applyNamingStrategy('clip', 'original'), 'clip');
    expect(PreferencesService.applyNamingStrategy('clip', 'compressed'), 'clip_compressed');
    expect(PreferencesService.applyNamingStrategy('clip', 'converted'), 'clip_converted');
    expect(PreferencesService.applyNamingStrategy('clip', 'timestamp'), startsWith('clip_'));
  });
}

extension on VideoMetadata {
  VideoMetadata copyWithAudioCodecForTest(String codec) => VideoMetadata(
        durationMs: durationMs,
        width: width,
        height: height,
        videoCodec: videoCodec,
        audioCodec: codec,
      );
}
