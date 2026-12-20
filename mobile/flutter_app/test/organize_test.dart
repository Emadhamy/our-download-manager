import 'package:flutter_test/flutter_test.dart';
import 'package:odm_app/utils/organize.dart';

void main() {
  test('detects categories from file extensions', () {
    expect(detectCategoryForFile('app-release.apk'), 'programs');
    expect(detectCategoryForFile('movie.1080p.MKV'), 'video');
    expect(detectCategoryForFile('song.mp3'), 'music');
    expect(detectCategoryForFile('backup.tar.gz'), 'compressed');
    expect(detectCategoryForFile('report.pdf'), 'documents');
    expect(detectCategoryForFile('archive.unknown'), 'general');
  });

  test('maps categories and images to tidy folder names', () {
    expect(folderForCategory('programs', 'x.apk'), 'Programs');
    expect(folderForCategory('video', 'x.mp4'), 'Video');
    expect(folderForCategory('music', 'x.mp3'), 'Audio');
    expect(folderForCategory('compressed', 'x.zip'), 'Archives');
    expect(folderForCategory('documents', 'x.pdf'), 'Documents');
    expect(folderForCategory('torrents', 'x.torrent'), 'Torrents');
    // Images keep the engine's `general` category but get an Images folder.
    expect(folderForCategory('general', 'photo.jpg'), 'Images');
    expect(folderForCategory('general', 'data.bin'), 'Other');
  });
}
