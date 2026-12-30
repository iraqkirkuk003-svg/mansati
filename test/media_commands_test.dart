import 'package:flutter_test/flutter_test.dart';
import 'package:nexa/core/media/media_commands.dart';
import 'package:nexa/core/media/media_runner.dart' show streamRotation;

/// أوامر FFmpeg تنبني صح (التشغيل الحقيقي بالاختبار على الأجهزة: integration_test/device_test.dart).
void main() {
  test('الترميز حسب الصيغة', () {
    expect(videoCodecs(VideoFormat.mp4), containsAllInOrder(['-c:v', 'libx264', '-c:a', 'aac', '-movflags', '+faststart']));
    expect(videoCodecs(VideoFormat.mkv), isNot(contains('-movflags')));
    expect(videoCodecs(VideoFormat.webm), containsAllInOrder(['-c:v', 'libvpx-vp9', '-c:a', 'libopus']));
    expect(videoCodecs(VideoFormat.avi), containsAllInOrder(['-c:v', 'mpeg4', '-c:a', 'libmp3lame']));
    expect(videoCodecs(VideoFormat.mp4, audio: false), contains('-an'));
    expect(audioCodec(AudioFormat.mp3), ['-c:a', 'libmp3lame', '-b:a', '192k']);
    expect(audioCodec(AudioFormat.wav), ['-c:a', 'pcm_s16le']);
    expect(audioCodec(AudioFormat.flac), ['-c:a', 'flac']);
  });

  test('القص والتقسيم والدمج', () {
    final t = trimVideo('a.mp4', 'b.mp4', 1.5, 3, VideoFormat.mp4);
    expect(t.sublist(0, 8), ['-y', '-hide_banner', '-ss', '1.500', '-to', '3.000', '-i', 'a.mp4']);
    expect(t.last, 'b.mp4');
    expect(() => trimVideo('a', 'b', 3, 3, VideoFormat.mp4), throwsArgumentError);
    final sp = splitVideo('a.mp4', 'p %03d.mp4', 60, VideoFormat.mp4);
    expect(sp, containsAllInOrder(['-f', 'segment', '-segment_time', '60.000', '-reset_timestamps', '1']));
    expect(sp.last, 'p %03d.mp4');
    final m = mergeVideos(['1.mp4', '2.mp4'], [true, false], [4, 2], 'o.mp4', 320, 240, VideoFormat.mp4);
    final fc = m[m.indexOf('-filter_complex') + 1];
    expect(fc, contains('[0:a]aresample'));
    expect(fc, contains('aevalsrc=0:c=stereo:s=44100:d=2.000'), reason: 'المقطع بلا صوت يأخذ صمتاً بطوله');
    expect(fc, endsWith('[v0][a0][v1][a1]concat=n=2:v=1:a=1[v][a]'));
    expect(fc, contains('scale=320:240:force_original_aspect_ratio=decrease,pad=320:240'));
    expect(() => mergeVideos(['1'], [true], [1], 'o', 2, 2, VideoFormat.mp4), throwsArgumentError);
  });

  test('الضغط والدقة والصوت والكتم والسرعة والتدوير', () {
    expect(compressVideo('a', 'b', 1), containsAllInOrder(['-crf', '26']));
    expect(compressVideo('a', 'b', 3, maxHeight: 720), containsAllInOrder(['-vf', "scale=-2:'trunc(min(720,ih)/2)*2'", '-crf', '34']));
    expect(resizeVideo('a', 'b', 480), containsAllInOrder(['-vf', 'scale=-2:480']));
    expect(extractAudio('a', 'b.mp3', AudioFormat.mp3), containsAllInOrder(['-vn', '-c:a', 'libmp3lame']));
    expect(muteVideo('a', 'b'), containsAllInOrder(['-an', '-c:v', 'copy']));
    expect(replaceAudio('v', 'a', 'o'), containsAllInOrder(['-map', '0:v:0', '-map', '1:a:0', '-shortest']));
    expect(atempo(2), 'atempo=2.0000');
    expect(atempo(4), 'atempo=2.0,atempo=2.0000');
    expect(atempo(0.25), 'atempo=0.5,atempo=0.5000');
    final sp = speedVideo('a', 'b', 2);
    expect(sp, containsAllInOrder(['-filter:v', 'setpts=0.5000*PTS,$evenSize', '-filter:a', 'atempo=2.0000']));
    expect(speedVideo('a', 'b', 2, hasAudio: false), isNot(contains('-filter:a')));
    expect(() => speedVideo('a', 'b', 5), throwsArgumentError);
    expect(rotateVideo('a', 'b', 1), containsAllInOrder(['-vf', 'transpose=1,$evenSize']));
    expect(rotateVideo('a', 'b', 2, flipH: true), containsAllInOrder(['-vf', 'transpose=1,transpose=1,hflip,$evenSize']));
    expect(rotateVideo('a', 'b', 3, flipV: true), containsAllInOrder(['-vf', 'transpose=2,vflip,$evenSize']));
    expect(() => rotateVideo('a', 'b', 0), throwsArgumentError);
  });

  test('الصور والعلامة والترجمة وGIF والألوان', () {
    expect(extractFrames('a', 'p%03d.jpg', 2), containsAllInOrder(['-vf', 'fps=1/2.000']));
    expect(frameAt('a', 'o.jpg', 5), containsAllInOrder(['-ss', '5.000', '-i', 'a', '-frames:v', '1']));
    expect(overlayVideo('a', 'o.png', 'b'), containsAllInOrder(['-i', 'a', '-i', 'o.png', '-filter_complex', '[0:v][1:v]overlay=0:0:format=auto,$evenSize']));
    expect(addSubtitles('a.mp4', 's.srt', 'o.mp4'), containsAllInOrder(['-c:s', 'mov_text']));
    expect(addSubtitles('a.mkv', 's.srt', 'o.mkv'), containsAllInOrder(['-c:s', 'srt']));
    final g = videoToGif('a', 'o.gif', start: 1, duration: 3, width: 320, fps: 10);
    expect(g, containsAllInOrder(['-ss', '1.000', '-t', '3.000', '-i', 'a']));
    expect(g[g.indexOf('-vf') + 1], startsWith('fps=10,scale=320:-1:flags=lanczos,split'));
    expect(colorVideo('a', 'b', brightness: 0.1, contrast: 1.2, saturation: 0.5),
        containsAllInOrder(['-vf', 'eq=brightness=0.100:contrast=1.200:saturation=0.500,$evenSize']));
  });

  test('الأبعاد الفردية وتدوير مقاطع الهاتف', () {
    for (final a in [
      convertVideo('a', 'b', VideoFormat.mp4),
      trimVideo('a', 'b', 0, 1, VideoFormat.mp4),
      splitVideo('a', 'p%03d', 2, VideoFormat.mp4),
      compressVideo('a', 'b', 2),
    ]) {
      expect(a, containsAllInOrder(['-vf', evenSize]), reason: 'H.264 يرفض الأبعاد الفردية');
    }
    expect(streamRotation({'side_data_list': [{'side_data_type': 'Display Matrix', 'rotation': -90}]}), 90);
    expect(streamRotation({'tags': {'rotate': '270'}}), 270);
    expect(streamRotation({'tags': {'language': 'und'}}), 0);
    expect(streamRotation(null), 0);
  });

  test('قراءة الأوقات', () {
    expect(parseClock('90'), 90);
    expect(parseClock('1:30'), 90);
    expect(parseClock('1:02:03'), 3723);
    expect(parseClock('2:05.5'), 125.5);
    expect(parseClock('١:٣٠'), 90);
    expect(parseClock(''), isNull);
    expect(parseClock('أ'), isNull);
    expect(parseClock('1:2:3:4'), isNull);
    expect(clock(90), '1:30');
    expect(clock(3723), '1:02:03');
    expect(parseFfmpegTime('frame= 10 time=00:01:02.50 bitrate='), 62.5);
    expect(parseFfmpegTime('nothing'), isNull);
  });
}
