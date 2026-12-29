import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '../models/book.dart';
import 'cached_image_widget.dart';

/// 價格顯示元件：定價 / 折扣(幾折) / 優惠價
/// 若缺少定價/折扣資料，依需求只顯示「優惠價」。
class PriceDisplay extends StatelessWidget {
  final Book book;
  final double saleFontSize;
  final double listFontSize;
  final double badgeFontSize;
  final FontWeight saleWeight;

  const PriceDisplay({
    super.key,
    required this.book,
    this.saleFontSize = 11,
    this.listFontSize = 8,
    this.badgeFontSize = 8,
    this.saleWeight = FontWeight.bold,
  });

  @override
  Widget build(BuildContext context) {
    final sale = book.effectiveSalePrice;
    final list = book.effectiveListPrice;
    final offLabel = book.discountOffLabel;

    final showList = list != null && offLabel != null;

    final saleText = '優惠價 NT\$ ${sale.toStringAsFixed(0)}';
    final listText = showList ? '定價 NT\$ ${list.toStringAsFixed(0)}' : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (listText != null)
          Text(
            listText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: listFontSize,
              height: 1.0,
              color: Colors.grey[600],
              decoration: TextDecoration.lineThrough,
            ),
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                saleText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: saleWeight,
                  fontSize: saleFontSize,
                  height: 1.1,
                ),
              ),
            ),
            if (offLabel != null) ...[
              const SizedBox(width: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: 0.12),
                ),
                child: Text(
                  '折扣 $offLabel',
                  style: TextStyle(
                    fontSize: badgeFontSize,
                    height: 1.0,
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class ProductKindBadge extends StatelessWidget {
  final String label;
  final BookProductKind kind;

  const ProductKindBadge({super.key, required this.label, required this.kind});

  @override
  Widget build(BuildContext context) {
    final color = _kindColor(kind);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            height: 1.1,
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class SearchResultPrices extends StatelessWidget {
  final Book book;

  const SearchResultPrices({super.key, required this.book});

  @override
  Widget build(BuildContext context) {
    final lines = book.searchPriceLines;
    if (lines.isEmpty) return const SizedBox.shrink();
    final primary = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Row(
            children: [
              SizedBox(
                width: 58,
                child: Text(
                  '${line.label}:',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    color: Colors.grey[600],
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  line.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: line.label == '定價' ? 13 : 15,
                    height: 1.35,
                    fontWeight: line.label == '定價'
                        ? FontWeight.w400
                        : FontWeight.w700,
                    color: line.label == '定價'
                        ? Colors.grey[700]
                        : _priceColor(line.label, primary),
                  ),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

Color _kindColor(BookProductKind kind) {
  switch (kind) {
    case BookProductKind.newBook:
      return const Color(0xFF1565C0);
    case BookProductKind.used:
      return const Color(0xFFE65100);
    case BookProductKind.gift:
      return const Color(0xFF2E7D32);
    case BookProductKind.returned:
      return const Color(0xFF6D4C41);
    case BookProductKind.ebook:
      return const Color(0xFF00695C);
    case BookProductKind.audiobook:
      return const Color(0xFF4527A0);
    case BookProductKind.emag:
    case BookProductKind.emagSubscription:
      return const Color(0xFF283593);
  }
}

Color _priceColor(String label, Color primary) {
  switch (label) {
    case '二手價':
      return const Color(0xFFE65100);
    case '電子書':
      return const Color(0xFF00695C);
    default:
      return primary;
  }
}

class BookCard extends StatelessWidget {
  final Book book;
  final VoidCallback? onTap;
  final VoidCallback? onAddToCart;
  final bool showAddToCartButton;

  const BookCard({
    super.key,
    required this.book,
    this.onTap,
    this.onAddToCart,
    this.showAddToCartButton = true,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0, // 平坦化設計 - 移除陰影
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
      ), // 平坦化設計 - 減少圓角
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4), // 平坦化設計 - 減少圓角
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 書籍封面
            AspectRatio(
              aspectRatio: 0.8, // 增加高度比例，讓圖片更寬一些
              child: BookCoverImage(
                imageUrl: book.imageUrl,
                fit: BoxFit.cover,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(4), // 平坦化設計 - 減少圓角
                ),
              ),
            ),

            // 書籍資訊
            Flexible(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 書名
                    Flexible(
                      child: Text(
                        book.title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                          height: 1.2,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),

                    const SizedBox(height: 1),
                    // 作者
                    Text(
                      book.author,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(fontSize: 8, height: 1.1),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),

                    const SizedBox(height: 1),
                    // 評分
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star, size: 6, color: Colors.amber),
                        const SizedBox(width: 1),
                        Flexible(
                          child: Text(
                            '${book.rating} (${book.reviewCount})',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(fontSize: 7, height: 1.1),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 1),
                    // 價格和按鈕
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Flexible(child: PriceDisplay(book: book)),
                        if (showAddToCartButton)
                          Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.primary,
                              borderRadius: BorderRadius.circular(2),
                            ),
                            child: IconButton(
                              onPressed: onAddToCart,
                              icon: const Icon(
                                FontAwesomeIcons.cartPlus,
                                size: 6,
                              ),
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(16, 16),
                                padding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BookListTile extends StatelessWidget {
  final Book book;
  final VoidCallback? onTap;
  final VoidCallback? onAddToCart;
  final bool showAddToCartButton;
  /// 搜尋結果：類型標籤，以及只顯示這個商品自己的價格行。
  final bool showProductKind;

  const BookListTile({
    super.key,
    required this.book,
    this.onTap,
    this.onAddToCart,
    this.showAddToCartButton = true,
    this.showProductKind = false,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0, // 平坦化設計 - 移除陰影
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 書籍封面 - 放大圖片
              BookCoverImage(
                imageUrl: book.imageUrl,
                width: 80,
                height: 110,
                fit: BoxFit.cover,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(width: 12),
              // 書籍資訊
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showProductKind) ...[
                      ProductKindBadge(
                        label: book.productKindLabel,
                        kind: book.resolvedProductKind,
                      ),
                      const SizedBox(height: 4),
                    ],
                    // 書名 - 更顯眼
                    Text(
                      showProductKind ? book.displayTitle : book.title,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: Colors.black87,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    // 作者
                    Text(
                      book.author,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Colors.grey[600],
                        fontSize: 14,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (!showProductKind) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(Icons.star, size: 14, color: Colors.amber),
                          const SizedBox(width: 4),
                          Text(
                            '${book.rating} (${book.reviewCount})',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Colors.grey[600],
                                  fontSize: 12,
                                ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),
                    // 價格 - 更顯眼
                    if (showProductKind)
                      SearchResultPrices(book: book)
                    else
                      PriceDisplay(
                        book: book,
                        saleFontSize: 16,
                        listFontSize: 12,
                        badgeFontSize: 10,
                      ),
                  ],
                ),
              ),
              // 購物車按鈕（如果需要的話）
              if (showAddToCartButton)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: IconButton(
                    onPressed: onAddToCart,
                    icon: const Icon(FontAwesomeIcons.cartPlus, size: 20),
                    style: IconButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 帶排行數字的書籍卡片，專用於暢銷排行榜
class RankedBookCard extends StatelessWidget {
  final Book book;
  final VoidCallback? onTap;
  final VoidCallback? onAddToCart;
  final bool showAddToCartButton;
  final int? rank; // 排行數字，如果為null則使用book.rank

  const RankedBookCard({
    super.key,
    required this.book,
    this.onTap,
    this.onAddToCart,
    this.showAddToCartButton = true,
    this.rank,
  });

  @override
  Widget build(BuildContext context) {
    final displayRank = rank; // 直接使用傳入的rank參數

    return Card(
      elevation: 0, // 平坦化設計 - 移除陰影
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
      ), // 平坦化設計 - 減少圓角
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(4), // 平坦化設計 - 減少圓角
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 書籍封面（帶排行數字）
            Stack(
              children: [
                AspectRatio(
                  aspectRatio: 0.8,
                  child: BookCoverImage(
                    imageUrl: book.imageUrl,
                    fit: BoxFit.cover,
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(4), // 平坦化設計 - 減少圓角
                    ),
                  ),
                ),
                // 排行數字標籤
                if (displayRank != null)
                  Positioned(
                    bottom: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: _getRankColor(displayRank),
                        borderRadius: BorderRadius.circular(2), // 平坦化設計 - 減少圓角
                        // 平坦化設計 - 移除陰影
                      ),
                      child: Text(
                        '$displayRank',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
              ],
            ),

            // 書籍資訊
            Flexible(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 書名
                    Flexible(
                      child: Text(
                        book.title,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                          height: 1.2,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),

                    const SizedBox(height: 1),
                    // 作者
                    Text(
                      book.author,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(fontSize: 7, height: 1.1),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),

                    const SizedBox(height: 1),
                    // 評分
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star, size: 6, color: Colors.amber),
                        const SizedBox(width: 1),
                        Flexible(
                          child: Text(
                            '${book.rating} (${book.reviewCount})',
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(fontSize: 6, height: 1.1),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 1),
                    // 價格
                    PriceDisplay(
                      book: book,
                      saleFontSize: 10,
                      listFontSize: 7,
                      badgeFontSize: 7,
                    ),

                    if (showAddToCartButton) ...[
                      const SizedBox(height: 2),
                      SizedBox(
                        width: double.infinity,
                        height: 18,
                        child: IconButton(
                          onPressed: onAddToCart,
                          icon: const Icon(FontAwesomeIcons.cartPlus, size: 7),
                          style: IconButton.styleFrom(
                            backgroundColor: Theme.of(
                              context,
                            ).colorScheme.primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.all(1),
                            minimumSize: const Size(0, 0),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 根據排行獲取對應的顏色
  Color _getRankColor(int rank) {
    switch (rank) {
      case 1:
        return Colors.amber[700]!; // 金色
      case 2:
        return Colors.grey[600]!; // 銀色
      case 3:
        return Colors.brown[600]!; // 銅色
      default:
        return Colors.blue[600]!; // 藍色
    }
  }
}
