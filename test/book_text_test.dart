import 'package:flutter_test/flutter_test.dart';
import 'package:my_app/utils/book_text.dart';

void main() {
  test('keeps paragraph breaks from br tags and escaped newlines', () {
    const raw = '第一段<br/>第二段\\r\\n\\r\\n第三段';
    expect(
      normalizeBookDescription(raw),
      '第一段\n第二段\n\n第三段',
    );
  });

  test('empty description uses placeholder', () {
    expect(normalizeBookDescription('   '), '暫無內容簡介');
  });
}
