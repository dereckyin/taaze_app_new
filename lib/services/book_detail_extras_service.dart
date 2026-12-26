import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/book_detail_extras.dart';
import '../utils/book_text.dart';

class BookDetailExtrasService {
  static const Duration _timeout = Duration(seconds: 12);

  static Future<List<RankTag>> fetchRankTags(String orgProdId) async {
    final id = orgProdId.trim();
    if (id.isEmpty) return const [];

    try {
      final uri = Uri.parse('${ApiConfig.baseUrl}/book/rank-tags').replace(
        queryParameters: {'orgProdId': id},
      );
      final response = await http.get(uri).timeout(_timeout);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is List) {
          return decoded
              .whereType<Map<String, dynamic>>()
              .map(RankTag.fromJson)
              .where((tag) => tag.name.isNotEmpty)
              .toList();
        }
      }
    } catch (_) {}

    return _fetchRankTagsFromOfficialPage(id);
  }

  static Future<BookCommentPage> fetchComments(
    String orgProdId, {
    int page = 1,
  }) async {
    final id = orgProdId.trim();
    if (id.isEmpty) {
      return const BookCommentPage(total: 0, page: 1, items: []);
    }

    try {
      final uri = Uri.parse('${ApiConfig.baseUrl}/book/comments').replace(
        queryParameters: {
          'orgProdId': id,
          'page': page.toString(),
        },
      );
      final response = await http.get(uri).timeout(_timeout);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic>) {
          final items = (decoded['items'] as List<dynamic>? ?? [])
              .whereType<Map<String, dynamic>>()
              .map(BookComment.fromApi)
              .where((item) => item.content.trim().isNotEmpty)
              .toList();
          return BookCommentPage(
            total: int.tryParse('${decoded['total'] ?? items.length}') ?? items.length,
            page: int.tryParse('${decoded['page'] ?? page}') ?? page,
            items: items,
          );
        }
      }
    } catch (_) {}

    return _fetchCommentsFromOfficial(id, page);
  }

  static Future<List<RankTag>> _fetchRankTagsFromOfficialPage(String orgProdId) async {
    final uri = Uri.parse('https://www.taaze.tw/products/$orgProdId.html');
    final response = await http.get(uri).timeout(_timeout);
    if (response.statusCode != 200) return const [];

    final html = utf8.decode(response.bodyBytes, allowMalformed: true);
    final matches = RegExp(
      r"rwd_listViewC\.html\?[^']*p=(\d+)[^']*';[^>]*>([^<]+)</div>",
    ).allMatches(html);

    final tags = <RankTag>[];
    final seen = <String>{};
    for (final match in matches) {
      final pkNo = match.group(1) ?? '';
      final name = (match.group(2) ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (pkNo.isEmpty || name.isEmpty || !seen.add('$pkNo|$name')) continue;
      tags.add(RankTag(pkNo: pkNo, name: name));
    }
    return tags;
  }

  static Future<BookCommentPage> _fetchCommentsFromOfficial(
    String orgProdId,
    int page,
  ) async {
    final uri = Uri.parse('https://www.taaze.tw/single_getProdComments.html')
        .replace(queryParameters: {
      'orid': orgProdId,
      'p': page.toString(),
    });
    final response = await http.get(uri).timeout(_timeout);
    if (response.statusCode != 200) {
      return BookCommentPage(total: 0, page: page, items: const []);
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      return BookCommentPage(total: 0, page: page, items: const []);
    }

    final items = (decoded['data'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(BookComment.fromApi)
        .where((item) => item.content.trim().isNotEmpty)
        .map(
          (item) => BookComment(
            id: item.id,
            nickName: item.nickName,
            content: normalizeBookDescription(item.content),
            createdAt: item.createdAt,
            stars: item.stars,
          ),
        )
        .toList();

    return BookCommentPage(
      total: int.tryParse('${decoded['total_size'] ?? items.length}') ?? items.length,
      page: page,
      items: items,
    );
  }
}
