import '../models/book.dart';

final _prodIdPattern = RegExp(r'^\d{11}$');

/// 依商品編號判斷是否為二手書或回頭書（第三碼 3 為二手、112 開頭為回頭書）。
/// 這類商品有自己的售價，商品頁要用自己的編號查詢。
String? copyKindFromId(String id, String? orgProdId) {
  final prodId = id.trim();
  if (!_prodIdPattern.hasMatch(prodId)) return null;
  if (prodId == orgProdId?.trim()) return null;
  if (prodId.startsWith('112')) return 'returned';
  if (prodId.startsWith('813')) return 'gift';
  if (prodId[2] == '3') return 'used';
  return null;
}

/// 依商品詳情 API 的欄位判斷。
String? copyKindFromDetail(Map<String, dynamic> data) {
  final prodId = data['prodId']?.toString().trim() ?? '';
  if (data['orgFlg']?.toString().trim() == 'C') {
    return prodId.startsWith('813') ? 'gift' : 'used';
  }
  if (prodId.startsWith('112')) return 'returned';
  return null;
}

/// 回傳 'used'、'gift'、'returned'；一般商品回傳 null。
String? copyKindOf(Book book) {
  switch (book.resolvedProductKind) {
    case BookProductKind.used:
      return 'used';
    case BookProductKind.gift:
      return 'gift';
    case BookProductKind.returned:
      return 'returned';
    default:
      break;
  }
  if ((book.productKind ?? '').isNotEmpty) return null;
  return copyKindFromId(book.id, book.orgProdId);
}

/// 商品詳情查詢用的編號。
String productDetailId(String id, String? orgProdId) {
  final org = orgProdId?.trim() ?? '';
  if (org.isEmpty || copyKindFromId(id, org) != null) return id.trim();
  return org;
}

/// 查不到這本二手書的資料時，只沿用原書的內容，不沿用新書售價與活動。
Map<String, dynamic> withoutSaleFields(Map<String, dynamic> data) {
  const saleFields = {
    'prodId',
    'orgFlg',
    'salePrice',
    'saleDisc',
    'mcName',
    'mcSDate',
    'mcEDate',
  };
  return {
    for (final entry in data.entries)
      if (!saleFields.contains(entry.key)) entry.key: entry.value,
  };
}
