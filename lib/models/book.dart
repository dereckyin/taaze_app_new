enum BookProductKind {
  newBook,
  used,
  gift,
  returned,
  ebook,
  audiobook,
  emag,
  emagSubscription,
}

class BookPriceLine {
  final String label;
  final String value;

  const BookPriceLine(this.label, this.value);
}

class Book {
  final String id;
  final String? orgProdId;
  final String title;
  final String author;
  final String description;
  final double price;
  /// 定價（原價）
  final double? listPrice;
  /// 優惠價（特價）
  final double? salePrice;
  /// 搜尋 API 的商品類型。沒有時改從書名後綴判斷。
  final String? productKind;
  final String imageUrl;
  final String category;
  final double rating;
  final int reviewCount;
  final bool isAvailable;
  final DateTime publishDate;
  final String isbn;
  final int pages;
  final String publisher;

  /// Placeholder for deep links / social feed before detail loads full data.
  factory Book.minimal({
    required String id,
    required String title,
    String? orgProdId,
  }) {
    return Book(
      id: id,
      orgProdId: orgProdId,
      title: title,
      author: '',
      description: '',
      price: 0,
      imageUrl: '',
      category: '',
      rating: 0,
      reviewCount: 0,
      isAvailable: true,
      publishDate: DateTime.now(),
      isbn: '',
      pages: 0,
      publisher: '',
    );
  }

  Book({
    required this.id,
    this.orgProdId,
    required this.title,
    required this.author,
    required this.description,
    required this.price,
    this.listPrice,
    this.salePrice,
    this.productKind,
    required this.imageUrl,
    required this.category,
    required this.rating,
    required this.reviewCount,
    required this.isAvailable,
    required this.publishDate,
    required this.isbn,
    required this.pages,
    required this.publisher,
  });

  /// 實際顯示用的優惠價：優先 `salePrice`，否則回退 `price`
  double get effectiveSalePrice => salePrice ?? price;

  /// 實際顯示用的定價：只有在有提供且 > 0 時才回傳
  double? get effectiveListPrice {
    final lp = listPrice;
    if (lp == null || lp <= 0) return null;
    return lp;
  }

  /// 折扣（幾折）label，例如：`7.9折`
  /// 僅在 `listPrice > salePrice` 時顯示，否則回傳 null。
  String? get discountOffLabel {
    final lp = effectiveListPrice;
    final sp = effectiveSalePrice;
    if (lp == null || lp <= 0) return null;
    if (sp <= 0) return null;
    if (sp >= lp) return null;

    final off = (sp / lp) * 10.0; // 幾折
    if (off.isNaN || off.isInfinite) return null;

    final clamped = off.clamp(0.0, 10.0);
    final rounded = (clamped * 10).round() / 10.0; // 取到 0.1 折
    final text = (rounded % 1 == 0)
        ? rounded.toStringAsFixed(0)
        : rounded.toStringAsFixed(1);
    return '${text}折';
  }

  static const List<String> _kindSuffixes = [
    ' (二手書贈品)',
    ' (電子有聲書)',
    ' (電子雜誌訂閱)',
    ' (電子雜誌)',
    ' (二手書)',
    ' (回頭書)',
    ' (電子書)',
  ];

  /// 搜尋列表用的書名：拿掉後端接在後面的類型後綴，改由標籤表示。
  String get displayTitle {
    var text = title.trim();
    var changed = true;
    while (changed) {
      changed = false;
      for (final suffix in _kindSuffixes) {
        if (text.endsWith(suffix)) {
          text = text.substring(0, text.length - suffix.length).trimRight();
          changed = true;
        }
      }
    }
    return text.isEmpty ? title : text;
  }

  BookProductKind get resolvedProductKind {
    switch (productKind) {
      case 'used':
        return BookProductKind.used;
      case 'gift':
        return BookProductKind.gift;
      case 'returned':
        return BookProductKind.returned;
      case 'ebook':
        return BookProductKind.ebook;
      case 'audiobook':
        return BookProductKind.audiobook;
      case 'emag':
        return BookProductKind.emag;
      case 'emag_subscription':
        return BookProductKind.emagSubscription;
      case 'new':
        return BookProductKind.newBook;
    }
    if (title.contains('(二手書贈品)')) return BookProductKind.gift;
    if (title.contains('(二手書)')) return BookProductKind.used;
    if (title.contains('(回頭書)')) return BookProductKind.returned;
    if (title.contains('(電子有聲書)')) return BookProductKind.audiobook;
    if (title.contains('(電子雜誌訂閱)')) return BookProductKind.emagSubscription;
    if (title.contains('(電子雜誌)')) return BookProductKind.emag;
    if (title.contains('(電子書)')) return BookProductKind.ebook;
    return BookProductKind.newBook;
  }

  String get productKindLabel {
    switch (resolvedProductKind) {
      case BookProductKind.newBook:
        return '新書';
      case BookProductKind.used:
        return '二手書';
      case BookProductKind.gift:
        return '贈品';
      case BookProductKind.returned:
        return '回頭書';
      case BookProductKind.ebook:
        return '電子書';
      case BookProductKind.audiobook:
        return '有聲書';
      case BookProductKind.emag:
        return '電子雜誌';
      case BookProductKind.emagSubscription:
        return '雜誌訂閱';
    }
  }

  /// 搜尋列表價格。沒有的行不出現。
  /// 新書、回頭書：定價、優惠價。二手、贈品：二手價。數位商品：電子書。
  List<BookPriceLine> get searchPriceLines {
    final list = effectiveListPrice;
    switch (resolvedProductKind) {
      case BookProductKind.used:
      case BookProductKind.gift:
        final sale = _sellingPrice(allowSameAsList: true);
        if (sale == null) return const [];
        return [BookPriceLine('二手價', _formatOffer(list, sale))];
      case BookProductKind.ebook:
      case BookProductKind.audiobook:
      case BookProductKind.emag:
      case BookProductKind.emagSubscription:
        final sale = _sellingPrice(allowSameAsList: true);
        if (sale == null) return const [];
        return [BookPriceLine('電子書', _formatOffer(list, sale))];
      case BookProductKind.newBook:
      case BookProductKind.returned:
        final sale = _sellingPrice(allowSameAsList: false);
        final lines = <BookPriceLine>[];
        if (list != null) {
          lines.add(BookPriceLine('定價', list.toStringAsFixed(0)));
        }
        if (sale != null) {
          lines.add(BookPriceLine('優惠價', _formatOffer(list, sale)));
        }
        return lines;
    }
  }

  /// 售價。新書若 `price` 只是定價的複本，就不另外顯示成優惠價。
  double? _sellingPrice({required bool allowSameAsList}) {
    final sale = salePrice;
    if (sale != null && sale > 0) return sale;
    if (price <= 0) return null;
    final list = effectiveListPrice;
    if (!allowSameAsList && list != null && price == list) return null;
    return price;
  }

  String _formatOffer(double? list, double sale) {
    final amount = sale.toStringAsFixed(0);
    if (list == null || sale >= list) return amount;
    final fold = (sale / list * 100).round();
    if (fold <= 0 || fold >= 100) return amount;
    return '$fold折 $amount';
  }

  factory Book.fromJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? json['prodId'] ?? json['prod_id'] ?? '')
        .toString();
    final orgProdId =
        (json['orgProdId'] ?? json['org_prod_id'])?.toString();
    final imageFromJson =
        json['imageUrl'] ?? json['image_url'] ?? json['coverImage'];
    final imageUrl = (imageFromJson != null &&
            imageFromJson.toString().trim().isNotEmpty)
        ? imageFromJson.toString()
        : _taazeThumbnailUrl(id, orgProdId);

    return Book(
      id: id,
      orgProdId: orgProdId,
      title: json['title'] ?? json['titleMain'] ?? json['title_main'] ?? '',
      author: json['author'] ?? json['author_name'] ?? '',
      description: json['description'] ?? json['content_text'] ?? '',
      price: _tryParseDouble(json['price'] ?? json['sale_price']) ?? 0.0,
      listPrice: _tryParseDouble(json['listPrice'] ?? json['list_price']),
      salePrice: _tryParseDouble(json['salePrice'] ?? json['sale_price']),
      productKind: json['productKind']?.toString(),
      imageUrl: imageUrl,
      category: json['category'] ?? json['category_id'] ?? json['prodCatNm'] ?? '',
      rating: (json['rating'] ?? json['starLevel'] ?? 0.0).toDouble(),
      reviewCount: json['reviewCount'] ?? json['review_count'] ?? json['seekNum'] ?? 0,
      isAvailable: json['isAvailable'] ?? true,
      publishDate: DateTime.tryParse(
            json['publishDate']?.toString() ?? '',
          ) ??
          DateTime.now(),
      isbn: json['isbn']?.toString() ?? '',
      pages: json['pages'] ?? 0,
      publisher: json['publisher'] ?? json['pubNmMain'] ?? '',
    );
  }

  static String _taazeThumbnailUrl(String id, String? orgProdId) {
    final imageId = (orgProdId != null && orgProdId.isNotEmpty)
        ? orgProdId
        : id;
    if (imageId.isEmpty) return '';
    return 'https://media.taaze.tw/showThumbnail.html?sc=$imageId&height=400&width=310';
  }

  static double? _tryParseDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    if (value is String) {
      final cleaned = value.replaceAll(RegExp(r'[^0-9.]'), '');
      if (cleaned.isEmpty) return null;
      return double.tryParse(cleaned);
    }
    return null;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'orgProdId': orgProdId,
      'title': title,
      'author': author,
      'description': description,
      'price': price,
      'listPrice': listPrice,
      'salePrice': salePrice,
      'productKind': productKind,
      'imageUrl': imageUrl,
      'category': category,
      'rating': rating,
      'reviewCount': reviewCount,
      'isAvailable': isAvailable,
      'publishDate': publishDate.toIso8601String(),
      'isbn': isbn,
      'pages': pages,
      'publisher': publisher,
    };
  }

  Book copyWith({
    String? id,
    String? orgProdId,
    String? title,
    String? author,
    String? description,
    double? price,
    double? listPrice,
    double? salePrice,
    String? productKind,
    String? imageUrl,
    String? category,
    double? rating,
    int? reviewCount,
    bool? isAvailable,
    DateTime? publishDate,
    String? isbn,
    int? pages,
    String? publisher,
  }) {
    return Book(
      id: id ?? this.id,
      orgProdId: orgProdId ?? this.orgProdId,
      title: title ?? this.title,
      author: author ?? this.author,
      description: description ?? this.description,
      price: price ?? this.price,
      listPrice: listPrice ?? this.listPrice,
      salePrice: salePrice ?? this.salePrice,
      productKind: productKind ?? this.productKind,
      imageUrl: imageUrl ?? this.imageUrl,
      category: category ?? this.category,
      rating: rating ?? this.rating,
      reviewCount: reviewCount ?? this.reviewCount,
      isAvailable: isAvailable ?? this.isAvailable,
      publishDate: publishDate ?? this.publishDate,
      isbn: isbn ?? this.isbn,
      pages: pages ?? this.pages,
      publisher: publisher ?? this.publisher,
    );
  }
}
