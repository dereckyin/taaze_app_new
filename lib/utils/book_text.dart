/// 把商品簡介裡的 HTML 換行與跳脫字元收成真正的段落。
String normalizeBookDescription(String description) {
  if (description.trim().isEmpty) {
    return '暫無內容簡介';
  }

  var text = description
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(r'\r\n', '\n')
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\r', '\n')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  text = text.replaceAll(RegExp(r'<[^>]+>'), '');
  text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  text = text.trim();
  return text.isEmpty ? '暫無內容簡介' : text;
}
