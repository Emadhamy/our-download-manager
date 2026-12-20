import 'package:flutter_test/flutter_test.dart';
import 'package:odm_app/utils/search.dart';

void main() {
  test('search is case-insensitive and tokenized', () {
    const name = 'MisterDownloadManager-0.6.0-android-x86_64.apk';
    expect(matchesSearch(<String>[name], 'mister'), isTrue);
    expect(matchesSearch(<String>[name], 'MISTER'), isTrue);
    expect(matchesSearch(<String>[name], 'MiStEr'), isTrue);
    expect(matchesSearch(<String>[name], 'misterdo'), isTrue);
    expect(matchesSearch(<String>[name], 'mister do'), isTrue);
    expect(matchesSearch(<String>[name], 'MISTER   DO'), isTrue);
    expect(matchesSearch(<String>[name], 'download manager'), isTrue);
    expect(matchesSearch(<String>[name], 'misterdo x86'), isTrue);
    expect(matchesSearch(<String>[name], 'nope'), isFalse);
    expect(matchesSearch(<String>[name], '   '), isTrue);
  });

  test('Arabic search ignores diacritics and letter variants', () {
    const name = 'أَحْمَد_التقرير.pdf';
    expect(matchesSearch(<String>[name], 'احمد'), isTrue);
    expect(matchesSearch(<String>[name], 'أحمد'), isTrue);
    expect(matchesSearch(<String>[name], 'التقرير'), isTrue);
    expect(matchesSearch(<String>[name], 'تقرير'), isTrue);
    expect(matchesSearch(<String>[name], 'محمود'), isFalse);
    // teh marbuta / heh and alef maksura / yeh
    expect(matchesSearch(<String>['مكتبة_files.zip'], 'مكتبه'), isTrue);
    expect(matchesSearch(<String>['مستشفى.pdf'], 'مستشفي'), isTrue);
  });

  test('stripCopySuffix removes the engine duplicate marker', () {
    expect(stripCopySuffix('file (1).zip'), 'file.zip');
    expect(stripCopySuffix('file (12).tar.gz'), 'file.tar.gz');
    expect(stripCopySuffix('file.zip'), 'file.zip');
  });
}
