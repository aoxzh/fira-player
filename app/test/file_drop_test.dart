import 'package:flutter_test/flutter_test.dart';

import 'package:fira_player/src/platform/file_drop.dart';

void main() {
  test('classifyDroppedPaths splits videos and directories while deduping', () {
    final payload = classifyDroppedPaths(
      [
        '/media/Movie.4K.HDR.mkv',
        '/media/Movie.4K.HDR.mkv',
        '/media/Anime',
        '/media/notes.txt',
        '/media/clip.MP4',
      ],
      isDirectory: (p) => p == '/media/Anime',
    );

    expect(payload.videoFiles, ['/media/Movie.4K.HDR.mkv', '/media/clip.MP4']);
    expect(payload.directories, ['/media/Anime']);
    expect(payload.isNotEmpty, isTrue);
  });

  test('isSupportedVideoPath validates common video extensions', () {
    expect(isSupportedVideoPath('episode.01.mkv'), isTrue);
    expect(isSupportedVideoPath('movie.m2ts'), isTrue);
    expect(isSupportedVideoPath('poster.webp'), isFalse);
    expect(isSupportedVideoPath('no_extension'), isFalse);
  });
}
