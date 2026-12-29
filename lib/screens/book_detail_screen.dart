import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/book.dart';
import '../models/book_detail_extras.dart';
import '../providers/cart_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/ai_chat_provider.dart';
import '../providers/watchlist_provider.dart';
import 'ai_chat_screen.dart';
import 'login_screen.dart';
import '../widgets/custom_app_bar.dart';
import '../widgets/cached_image_widget.dart';
import '../widgets/book_card.dart';
import '../services/podcast_progress_service.dart';
import '../services/search_service.dart';
import '../services/book_detail_extras_service.dart';
import '../utils/book_text.dart';
import '../utils/product_copy.dart';

class BookDetailScreen extends StatefulWidget {
  final Book book;

  const BookDetailScreen({super.key, required this.book});

  @override
  State<BookDetailScreen> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends State<BookDetailScreen> {
  Book? _taazeBook;
  Map<String, dynamic>? _taazeRaw;
  /// 二手書、回頭書對應的原書資料，只用來判斷能否使用「與書對話」。
  Map<String, dynamic>? _originalRaw;
  late final String? _copyKind = copyKindOf(widget.book);
  bool _isLoadingTaaze = false;
  String? _taazeError;
  String? _podcastUrl;
  bool _isCheckingPodcast = false;
  String? _podcastError;
  bool _podcastNotFound = false;
  String? _currentPodcastLookupId;

  AudioPlayer? _audioPlayer;
  String? _loadedPodcastUrl;
  Duration? _audioDuration;
  Duration _audioPosition = Duration.zero;
  bool _isPlaying = false;
  bool _isPlayerLoading = false;
  String? _playerError;
  DateTime? _lastProgressSave;
  List<Book> _similarBooks = [];
  List<RankTag> _rankTags = [];
  List<BookComment> _comments = [];
  int _commentTotal = 0;
  int _commentPage = 1;
  bool _isLoadingComments = false;
  bool _isLoadingMoreComments = false;

  String get _progressBookId =>
      widget.book.orgProdId ?? widget.book.id;

  bool _isAiTalkAllowed() {
    final raw = _originalRaw ?? _taazeRaw;
    if (raw == null) return false;

    final saleDiscRaw = raw['saleDisc']?.toString() ?? '';
    if (saleDiscRaw.isEmpty) return false;

    final cleaned = saleDiscRaw.replaceAll(RegExp(r'[^0-9.]'), '');
    if (cleaned.isEmpty) return false;

    final parsed = double.tryParse(cleaned);
    if (parsed == null) return false;

    final saleDiscInt = parsed.round();
    const blockedPubIds = {'1000585', '1000802', '1000144', '1000051'};
    final pubId = raw['pubId']?.toString() ?? '';

    return saleDiscInt <= 85 && !blockedPubIds.contains(pubId);
  }

  late final Book _initialBook = _copyKind == null
      ? widget.book
      : widget.book.copyWith(productKind: _copyKind);

  Book get _displayBook => _taazeBook ?? _initialBook;

  bool _isUsedCopy(Book book) =>
      book.resolvedProductKind == BookProductKind.used ||
      book.resolvedProductKind == BookProductKind.gift;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await Future.wait([
        _fetchTaazeDetails(),
        _checkPodcastAvailability(),
        _loadSimilarBooks(),
        _loadRankTags(),
        _loadComments(),
      ]);
    });
  }

  @override
  void dispose() {
    _audioPlayer?.dispose();
    super.dispose();
  }

  Future<void> _onRefresh() async {
    await Future.wait([
      _fetchTaazeDetails(),
      _checkPodcastAvailability(),
      _loadSimilarBooks(),
      _loadRankTags(),
      _loadComments(),
    ]);
  }

  Future<void> _loadRankTags() async {
    final lookupId = _preferredLookupId();
    if (lookupId == null) return;
    try {
      final tags = await BookDetailExtrasService.fetchRankTags(lookupId);
      if (!mounted) return;
      setState(() => _rankTags = tags);
    } catch (_) {
      if (!mounted) return;
      setState(() => _rankTags = []);
    }
  }

  Future<void> _loadComments({int page = 1, bool append = false}) async {
    final lookupId = _preferredLookupId();
    if (lookupId == null) return;
    setState(() {
      if (append) {
        _isLoadingMoreComments = true;
      } else {
        _isLoadingComments = true;
      }
    });
    try {
      final result = await BookDetailExtrasService.fetchComments(
        lookupId,
        page: page,
      );
      if (!mounted) return;
      setState(() {
        _commentTotal = result.total;
        _commentPage = result.page;
        _comments = append ? [..._comments, ...result.items] : result.items;
      });
    } catch (_) {
      if (!mounted) return;
      if (!append) {
        setState(() {
          _comments = [];
          _commentTotal = 0;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingComments = false;
          _isLoadingMoreComments = false;
        });
      }
    }
  }

  Future<void> _loadSimilarBooks() async {
    final lookupId = _preferredLookupId();
    if (lookupId == null) return;
    try {
      final books = await SearchService.similarBooks(prodId: lookupId);
      if (!mounted) return;
      setState(() => _similarBooks = books);
    } catch (_) {
      if (!mounted) return;
      setState(() => _similarBooks = []);
    }
  }

  Future<Map<String, dynamic>> _requestTaazeProduct(String lookupId) async {
    final uri = Uri.parse('https://service.taaze.tw/product/$lookupId');
    final response = await http.get(uri).timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) {
      throw Exception('狀態碼 ${response.statusCode}');
    }
    final decoded = json.decode(utf8.decode(response.bodyBytes));

    // API 可能回傳 Map 或 List，統一萃取 book_data
    Map<String, dynamic>? bookData;
    if (decoded is Map<String, dynamic>) {
      bookData = decoded['book_data'] as Map<String, dynamic>? ?? decoded;
    } else if (decoded is List && decoded.isNotEmpty) {
      final firstMap = decoded.firstWhere(
        (e) => e is Map<String, dynamic>,
        orElse: () => null,
      );
      if (firstMap is Map<String, dynamic>) {
        bookData = firstMap['book_data'] as Map<String, dynamic>? ?? firstMap;
      }
    }
    return bookData ?? <String, dynamic>{};
  }

  Future<Map<String, dynamic>?> _requestOriginalProduct(String? orgId) async {
    if (orgId == null || orgId.isEmpty || orgId == widget.book.id.trim()) {
      return null;
    }
    try {
      final data = await _requestTaazeProduct(orgId);
      return data.isEmpty ? null : data;
    } catch (_) {
      return null;
    }
  }

  Future<void> _fetchTaazeDetails() async {
    final copyId = widget.book.id.trim();
    final isCopy = _copyKind != null && copyId.isNotEmpty;
    final lookupId = isCopy ? copyId : _preferredLookupId();
    if (lookupId == null) return;

    setState(() {
      _isLoadingTaaze = true;
      _taazeError = null;
    });

    try {
      final knownOrgId = widget.book.orgProdId?.trim();
      final pendingOriginal =
          isCopy ? _requestOriginalProduct(knownOrgId) : null;
      var bookData = await _requestTaazeProduct(lookupId);
      Map<String, dynamic>? originalData;
      if (pendingOriginal != null) {
        originalData = await pendingOriginal ??
            ((knownOrgId ?? '').isEmpty
                ? await _requestOriginalProduct(
                    _nonEmpty(bookData['orgProdId']))
                : null);
        if (bookData.isEmpty && originalData != null) {
          bookData = withoutSaleFields(originalData);
        }
      }
      final merged = _mergeBookWithTaazeData(_displayBook, bookData);

      if (!mounted) return;
      setState(() {
        _taazeBook = merged;
        _taazeRaw = bookData;
        _originalRaw = originalData;
        _taazeError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _taazeError = '書籍資訊同步失敗：$e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingTaaze = false;
        });
      }
    }
  }

  Future<void> _checkPodcastAvailability() async {
    final lookupId = _preferredLookupId();
    if (lookupId == null) {
      await _resetAudioPlaybackState();
      return;
    }

    if (_currentPodcastLookupId != lookupId) {
      _currentPodcastLookupId = lookupId;
      await _resetAudioPlaybackState();
    }

    if (mounted) {
      setState(() {
        _isCheckingPodcast = true;
        _podcastError = null;
        _podcastNotFound = false;
      });
    }

    final uri = Uri.parse('https://service.taaze.tw/podcast/$lookupId');
    final request = http.Request('HEAD', uri)..followRedirects = false;

    try {
      final response =
          await request.send().timeout(const Duration(seconds: 8));
      await response.stream.drain();

      if (!mounted) return;

      if (response.statusCode == 404) {
        setState(() {
          _podcastUrl = null;
          _podcastError = null;
          _podcastNotFound = true;
          _loadedPodcastUrl = null;
        });
        return;
      }

      if ((response.statusCode == 301 || response.statusCode == 302) &&
          response.headers['location'] != null &&
          response.headers['location']!.isNotEmpty) {
        setState(() {
          _podcastUrl = response.headers['location'];
          _podcastError = null;
          _podcastNotFound = false;
          _loadedPodcastUrl = null;
          _playerError = null;
        });
        return;
      }

      if (response.statusCode == 200) {
        setState(() {
          _podcastUrl = uri.toString();
          _podcastError = null;
          _podcastNotFound = false;
          _loadedPodcastUrl = null;
          _playerError = null;
        });
        return;
      }

      setState(() {
        _podcastError =
            '無法取得試聽檔（狀態碼 ${response.statusCode}）';
        _podcastUrl = null;
        _podcastNotFound = false;
        _loadedPodcastUrl = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _podcastError = '試聽檔檢查失敗：$e';
        _podcastUrl = null;
        _podcastNotFound = false;
        _loadedPodcastUrl = null;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isCheckingPodcast = false;
        });
      }
    }
  }

  String? _preferredLookupId() {
    final orgId = widget.book.orgProdId?.trim();
    if (orgId != null && orgId.isNotEmpty) {
      return orgId;
    }
    final id = widget.book.id.trim();
    if (id.isEmpty) return null;
    return id;
  }

  @override
  Widget build(BuildContext context) {
    final book = _displayBook;

    return Scaffold(
      appBar: CustomAppBar(title: '商品資訊', showBackButton: true),
      body: Column(
        children: [
          if (_isLoadingTaaze)
            const LinearProgressIndicator(minHeight: 2),
          if (_taazeError != null)
            _buildSyncErrorBanner(context, _taazeError!),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _onRefresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
                    _buildBookHeader(context, book),
                    _buildBookDetails(context, book),
                    _buildTaazeExtras(context),
                    if (_isAiTalkAllowed()) _buildAiAssistant(context, book),
                    _buildRankTagsSection(context),
                    _buildBookDescription(context, book),
                    _buildSimilarSection(context),
                    _buildCatalogueSection(context),
            _buildReviewsSection(context),
          ],
        ),
      ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: _buildBottomBar(context, book),
    );
  }

  Widget _buildSimilarSection(BuildContext context) {
    if (_similarBooks.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text('相似書籍', style: Theme.of(context).textTheme.titleLarge),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 280,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _similarBooks.length,
            itemBuilder: (context, index) {
              final book = _similarBooks[index];
              return Container(
                width: 160,
                margin: const EdgeInsets.only(right: 12),
                child: BookCard(
                  book: book,
                  showAddToCartButton: false,
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => BookDetailScreen(book: book),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildBookHeader(BuildContext context, Book book) {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 書籍封面
          BookCoverImage(
            imageUrl: book.imageUrl,
            width: 120,
            height: 160,
            fit: BoxFit.cover,
            borderRadius: BorderRadius.circular(12),
          ),

          const SizedBox(width: 16),

          // 書籍基本資訊
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (copyKindOf(book) != null) ...[
                  ProductKindBadge(
                    label: book.productKindLabel,
                    kind: book.resolvedProductKind,
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  copyKindOf(book) != null ? book.displayTitle : book.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),

                Text(
                  '作者：${book.author}',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
                const SizedBox(height: 4),

                Text(
                  '出版社：${book.publisher}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 4),

                Text(
                  '出版日期：${_formatDate(book.publishDate)}',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),

                // 評分
                Row(
                  children: [
                    const Icon(Icons.star, color: Colors.amber, size: 20),
                    const SizedBox(width: 4),
                    Text(
                      '${book.rating}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '(${_commentTotal > 0 ? _commentTotal : book.reviewCount} 評論)',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // 價格
                _buildPriceBreakdown(context, book),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPriceBreakdown(BuildContext context, Book book) {
    // 優先使用 Taaze 詳情的即時價格；抓不到時回退到 Book model
    final raw = _taazeRaw;
    final rawList = raw == null ? null : _tryParseOptionalDouble(raw['listPrice']);
    final rawSale = raw == null ? null : _tryParseOptionalDouble(raw['salePrice']);

    final double sale = rawSale ?? book.effectiveSalePrice;
    final double? list = rawList ?? book.effectiveListPrice;

    String? offLabel;
    if (list != null && list > 0 && sale > 0 && sale < list) {
      final off = (sale / list) * 10.0;
      final rounded = ((off.clamp(0.0, 10.0)) * 10).round() / 10.0;
      final text = (rounded % 1 == 0)
          ? rounded.toStringAsFixed(0)
          : rounded.toStringAsFixed(1);
      offLabel = '${text}折';
    }

    final showList = list != null && offLabel != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showList)
          Text(
            '定價 NT\$ ${list.toStringAsFixed(0)}',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Colors.grey[600],
                  decoration: TextDecoration.lineThrough,
                ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '${_isUsedCopy(book) ? '二手價' : '優惠價'} NT\$ ${sale.toStringAsFixed(0)}',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.bold,
                  ),
            ),
            if (offLabel != null)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.12),
                ),
                child: Text(
                  '折扣 $offLabel',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w600,
                    height: 1.0,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildBookDetails(BuildContext context, Book book) {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('書籍資訊', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),

          _buildDetailRow(context, 'ISBN', book.isbn),
          _buildDetailRow(context, '頁數', '${book.pages} 頁'),
          _buildDetailRow(context, '分類', book.category),
          _buildDetailRow(context, '庫存狀態', book.isAvailable ? '有庫存' : '缺貨'),
        ],
      ),
    );
  }

  Widget _buildTaazeExtras(BuildContext context) {
    final raw = _taazeRaw;
    if (raw == null) return const SizedBox.shrink();

    final promoName = raw['mcName']?.toString() ?? '';
    final promoRange = _formatTaazeDateRange(
      raw['mcSDate']?.toString(),
      raw['mcEDate']?.toString(),
    );
    final saleDisc = raw['saleDisc']?.toString() ?? '';
    final salePrice = raw['salePrice']?.toString() ?? '';
    final listPrice = raw['listPrice']?.toString() ?? '';

    final hasPromo = promoName.isNotEmpty ||
        saleDisc.isNotEmpty ||
        salePrice.isNotEmpty ||
        listPrice.isNotEmpty;
    if (!hasPromo) return const SizedBox.shrink();
    final isUsed = _isUsedCopy(_displayBook);
    // 二手書沒有活動時，價格已顯示在上方。
    if (isUsed && promoName.isEmpty) return const SizedBox.shrink();

    final parsedList = _tryParseOptionalDouble(raw['listPrice']);
    final parsedSale = _tryParseOptionalDouble(raw['salePrice']);
    String? offLabel;
    if (parsedList != null &&
        parsedSale != null &&
        parsedList > 0 &&
        parsedSale > 0 &&
        parsedSale < parsedList) {
      final off = (parsedSale / parsedList) * 10.0;
      final rounded = ((off.clamp(0.0, 10.0)) * 10).round() / 10.0;
      final text = (rounded % 1 == 0)
          ? rounded.toStringAsFixed(0)
          : rounded.toStringAsFixed(1);
      offLabel = '${text}折';
    }

    final priceInfo = [
      if (listPrice.isNotEmpty) '定價 NT\$ $listPrice',
      if (salePrice.isNotEmpty)
        '${isUsed ? '二手價' : '優惠價'} NT\$ $salePrice',
      if (offLabel != null) '折扣 $offLabel' else if (saleDisc.isNotEmpty) '折扣 $saleDisc%',
    ].where((text) => text.isNotEmpty).join(' ｜ ');

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.orange[50],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.orange[100]!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.local_offer, color: Colors.orange),
              const SizedBox(width: 8),
              Text(
                'Taaze 即時優惠',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (priceInfo.isNotEmpty)
            Text(
              priceInfo,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: Colors.orange[900]),
            ),
          if (promoName.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              promoName,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          if (promoRange.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              promoRange,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Colors.grey[700]),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCatalogueSection(BuildContext context) {
    final rawCatalogue = _taazeRaw?['catalogue']?.toString();
    if (rawCatalogue == null || rawCatalogue.trim().isEmpty) {
      return const SizedBox.shrink();
    }

    final entries = rawCatalogue
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    if (entries.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('目錄精選', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 12),
          ...entries.map(
            (line) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '• $line',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSyncErrorBanner(BuildContext context, String message) {
    return Material(
      color: Colors.red[50],
      child: ListTile(
        leading: const Icon(Icons.info, color: Colors.red),
        title: Text(
          message,
          style: TextStyle(color: Colors.red[900]),
        ),
        trailing: TextButton(
          onPressed: _fetchTaazeDetails,
          child: const Text('重新整理'),
        ),
      ),
    );
  }

  Widget _buildDetailRow(BuildContext context, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: Colors.grey[600]),
            ),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }

  Widget _buildBookDescription(BuildContext context, Book book) {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('內容簡介', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          Text(
            _normalizeDescription(book.description),
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(height: 1.55),
          ),
        ],
      ),
    );
  }

  Widget _buildAiAssistant(BuildContext context, Book book) {
    final presetQuestions = [
      "AI 幫我抓這本書的重點",
      "為什麼應該買這一本書？",
      "我是一個上班族，我該用什麼角度去理解書中內容？",
      "這本書怎麼幫助我變聰明有智慧？",
      "告訴我這個作者有什麼特殊背景？"
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.pink[50],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.pink[100]!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.smart_toy, color: Colors.pink),
              const SizedBox(width: 8),
              Text(
                '與書對話',
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'AI 閱讀精靈開啟全新的閱讀體驗，讓閱讀更智慧！',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Colors.grey[700],
                ),
          ),
          const SizedBox(height: 8),
          Text(
            '每次提問後，AI 會回傳可點選的下一步建議，不需要手動輸入。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.grey[600],
                ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: presetQuestions.map((q) {
              return ActionChip(
                label: Text(q),
                onPressed: () async {
                  final token = await _requireAuthToken(context);
                  if (token == null) return;

                  final aiProvider = context.read<AiChatProvider>();
                  aiProvider.setProductContext(book.id);
                  await aiProvider.sendMessage(
                    q,
                    productId: book.id,
                    token: token,
                  );
                  if (!context.mounted) return;
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const AiChatScreen(),
                    ),
                  );
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          _buildPodcastCard(context),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () async {
                final token = await _requireAuthToken(context);
                if (token == null) return;

                context.read<AiChatProvider>().setProductContext(book.id);
                if (!context.mounted) return;
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AiChatScreen(),
                  ),
                );
              },
              icon: const Icon(Icons.chat_bubble_outline),
              label: const Text('開啟問答'),
            ),
          ),
        ],
      ),
    );
  }

  Future<String?> _requireAuthToken(BuildContext context) async {
    final authProvider = context.read<AuthProvider>();
    final existingToken = await authProvider.tokenForApi();
    if (existingToken != null && existingToken.isNotEmpty) {
      return existingToken;
    }

    if (!context.mounted) return null;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('請先登入會員才能使用 AI 對話功能。')),
    );

    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );

    final refreshedToken = context.read<AuthProvider>().authToken;
    if (refreshedToken != null && refreshedToken.isNotEmpty) {
      return refreshedToken;
    }

    return null;
  }

  Widget _buildPodcastCard(BuildContext context) {
    if (_podcastNotFound && !_isCheckingPodcast) {
      return const SizedBox.shrink();
    }

    final hasSample = _podcastUrl != null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.pink[100]!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: Colors.pink[100],
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.headset, color: Colors.pink, size: 28),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Podcast',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                      hasSample
                          ? '播放 Taaze 提供的 Podcast'
                          : (_podcastError ??
                              (_isCheckingPodcast
                                  ? '正在檢查Podcast檔案…'
                                  : '暫無Podcast檔，可稍後再試')),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: hasSample
                                ? Colors.grey[700]
                                : Colors.grey[600],
                      ),
                      maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ElevatedButton.icon(
                onPressed: hasSample
                    ? (_isPlayerLoading ? null : _togglePlayback)
                    : (_isCheckingPodcast ? null : () => _checkPodcastAvailability()),
                icon: hasSample
                    ? (_isPlayerLoading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Icon(_isPlaying ? Icons.pause : Icons.play_arrow))
                    : (_isCheckingPodcast
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.refresh)),
                label: Text(
                  hasSample
                      ? (_isPlayerLoading
                          ? '載入中'
                          : (_isPlaying ? '暫停' : '播放'))
                      : (_isCheckingPodcast ? '檢查中' : '重新搜尋'),
                ),
            style: ElevatedButton.styleFrom(
                  backgroundColor:
                      hasSample ? Colors.pink : Colors.grey[500],
              foregroundColor: Colors.white,
            ),
          ),
            ],
          ),
          if (hasSample) ...[
            const SizedBox(height: 12),
            _buildAudioControls(context),
          ],
        ],
      ),
    );
  }

  Widget _buildAudioControls(BuildContext context) {
    final duration = _audioDuration ?? Duration.zero;
    final hasDuration = duration.inMilliseconds > 0;
    final progress = hasDuration
        ? (_audioPosition.inMilliseconds / duration.inMilliseconds)
            .clamp(0.0, 1.0)
        : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Slider(
          value: progress,
          onChanged: hasDuration ? _seekToFraction : null,
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _formatDuration(_audioPosition),
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: Colors.grey[600]),
            ),
            Text(
              hasDuration ? _formatDuration(duration) : '--:--',
              style: Theme.of(context)
                  .textTheme
                  .labelSmall
                  ?.copyWith(color: Colors.grey[600]),
            ),
          ],
        ),
        if (_playerError != null) ...[
          const SizedBox(height: 6),
          Text(
            _playerError!,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: Colors.red[700]),
          ),
        ],
      ],
    );
  }

  Widget _buildRankTagsSection(BuildContext context) {
    final tags = <RankTag>[
      if ((_taazeRaw?['outOfPrint']?.toString() ?? '').toUpperCase() == 'Y')
        const RankTag(pkNo: '', name: '絕版讀賣'),
      ..._rankTags,
    ];
    if (tags.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: tags.map((tag) {
          final canOpen = tag.pkNo.isNotEmpty;
          return ActionChip(
            label: Text(tag.name),
            onPressed: canOpen
                ? () async {
                    final orgProdId = _preferredLookupId() ?? '';
                    final uri = Uri.parse(tag.listUrl(orgProdId));
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                : null,
            backgroundColor: Colors.white,
            side: BorderSide(color: Colors.grey[300]!),
            labelStyle: TextStyle(
              color: tag.name == '絕版讀賣'
                  ? const Color(0xFFFF057D)
                  : Colors.grey[800],
              fontSize: 13,
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildReviewsSection(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('讀者評論', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
          if (_isLoadingComments)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_comments.isEmpty)
            Text(
              '目前還沒有讀者評論',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Colors.grey[600],
                  ),
            )
          else ...[
            ..._comments.map((comment) => _buildReviewItem(context, comment)),
            if (_comments.length < _commentTotal)
              Align(
                alignment: Alignment.center,
                child: TextButton(
                  onPressed: _isLoadingMoreComments
                      ? null
                      : () => _loadComments(page: _commentPage + 1, append: true),
                  child: Text(_isLoadingMoreComments ? '載入中…' : '看更多評論'),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildReviewItem(BuildContext context, BookComment comment) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  comment.nickName,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (comment.createdAt != null && comment.createdAt!.isNotEmpty)
                Text(
                  comment.createdAt!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Colors.grey[600],
                      ),
                ),
            ],
          ),
          if (comment.stars > 0) ...[
            const SizedBox(height: 6),
            Row(
              children: List.generate(5, (index) {
                return Icon(
                  index < comment.stars ? Icons.star : Icons.star_border,
                  color: Colors.amber,
                  size: 16,
                );
              }),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            normalizeBookDescription(comment.content),
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(BuildContext context, Book book) {
    // Scaffold 把 bottomNavigationBar 貼在螢幕最底。Android 三鍵導覽會蓋住按鈕，
    // 所以只在 Android 加上系統列高度。iOS 維持原本間距。
    final double bottomInset = Theme.of(context).platform == TargetPlatform.android
        ? MediaQuery.viewPaddingOf(context).bottom
        : 0;

    return Container(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Colors.grey.withValues(alpha: 0.2),
            spreadRadius: 1,
            blurRadius: 5,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        children: [
          // 暫存按鈕
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () async {
                final authProvider = context.read<AuthProvider>();
                final watchlistProvider = context.read<WatchlistProvider>();
                final messenger = ScaffoldMessenger.of(context);
                
                final bookId = book.id;
                if (bookId.isEmpty) {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('無效的書籍 ID')),
                  );
                  return;
                }

                // 使用 WatchlistProvider 處理加入邏輯（內建登入與否的判斷）
                final success = await watchlistProvider.addToWatchlist(
                  bookId,
                  authToken: authProvider.authToken,
                );

                if (success) {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('已加入暫存')),
                  );
                } else {
                  messenger.showSnackBar(
                    const SnackBar(content: Text('加入暫存失敗，請稍後再試')),
                  );
                }
              },
              icon: const Icon(FontAwesomeIcons.heart),
              label: const Text('暫存'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),

          const SizedBox(width: 16),

          // 加入購物車按鈕
          Expanded(
            flex: 2,
            child: ElevatedButton.icon(
              onPressed: book.isAvailable
                  ? () {
                      context.read<CartProvider>().addToCart(book);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('已將《${book.title}》加入購物車'),
                          backgroundColor: Theme.of(
                            context,
                          ).colorScheme.primary,
                        ),
                      );
                    }
                  : null,
              icon: const Icon(FontAwesomeIcons.cartPlus),
              label: Text(book.isAvailable ? '加入購物車' : '缺貨'),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
                backgroundColor: book.isAvailable
                    ? Theme.of(context).colorScheme.primary
                    : Colors.grey,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.year}年${date.month}月${date.day}日';
  }

  Book _mergeBookWithTaazeData(
    Book original,
    Map<String, dynamic> data,
  ) {
    final prodId = data['prodId']?.toString();
    final orgId = data['orgProdId']?.toString();
    final lookupId = orgId?.isNotEmpty == true
        ? orgId
        : (prodId?.isNotEmpty == true ? prodId : null);

    final imageUrl = lookupId != null && lookupId.isNotEmpty
        ? 'https://media.taaze.tw/showThumbnail.html?sc=$lookupId&height=400&width=310'
        : original.imageUrl;

    final description =
        _cleanTaazeText(data['prodPf']?.toString()) ?? original.description;
    final publishDate =
        _tryParseTaazeDate(data['publishDate']) ?? original.publishDate;

    final copyKind = copyKindOf(original) ?? copyKindFromDetail(data);
    final salePrice = _tryParseOptionalDouble(data['salePrice']);
    final listPrice = _tryParseOptionalDouble(data['listPrice']);

    return original.copyWith(
      title: _nonEmpty(data['titleMain']) ?? original.title,
      author: _nonEmpty(data['author']) ?? original.author,
      description: description,
      productKind: copyKind,
      price: copyKind != null
          ? salePrice ?? original.effectiveSalePrice
          : salePrice ?? listPrice ?? original.price,
      salePrice: copyKind != null ? salePrice : null,
      listPrice: copyKind != null ? listPrice : null,
      imageUrl: imageUrl,
      category: _nonEmpty(data['catName']) ??
          _nonEmpty(data['prodCatNm']) ??
          original.category,
      rating:
          _tryParseOptionalDouble(data['starLevel']) ?? original.rating,
      reviewCount:
          _tryParseOptionalInt(data['seekNum']) ?? original.reviewCount,
      // 絕版只代表新書不再印製，二手書與回頭書仍可購買。
      isAvailable: copyKind != null
          ? original.isAvailable
          : ((_nonEmpty(data['outOfPrint']) ?? 'N').toUpperCase() != 'Y'),
      publishDate: publishDate,
      isbn: _nonEmpty(data['isbn']) ?? original.isbn,
      pages: _tryParseOptionalInt(data['pages']) ?? original.pages,
      publisher: _nonEmpty(data['pubNmMain']) ?? original.publisher,
      orgProdId: orgId ?? original.orgProdId ?? prodId ?? original.id,
    );
  }

  String? _cleanTaazeText(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    return normalizeBookDescription(value);
  }

  DateTime? _tryParseTaazeDate(dynamic value) {
    if (value == null) return null;
    final text = value.toString();
    if (text.length == 8 && RegExp(r'^\d{8}$').hasMatch(text)) {
      final year = int.tryParse(text.substring(0, 4));
      final month = int.tryParse(text.substring(4, 6));
      final day = int.tryParse(text.substring(6, 8));
      if (year != null && month != null && day != null) {
        return DateTime(year, month, day);
      }
    }
    return DateTime.tryParse(text);
  }

  String? _nonEmpty(dynamic value) {
    final text = value?.toString().trim();
    if (text == null || text.isEmpty) return null;
    return text;
  }

  String _formatTaazeDateRange(String? start, String? end) {
    final startDate = _tryParseTaazeDate(start);
    final endDate = _tryParseTaazeDate(end);
    if (startDate == null && endDate == null) return '';
    if (startDate != null && endDate != null) {
      return '${_formatDate(startDate)} - ${_formatDate(endDate)}';
    }
    if (startDate != null) return '自 ${_formatDate(startDate)} 起';
    return '至 ${_formatDate(endDate!)} 止';
  }

  int? _tryParseOptionalInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  double? _tryParseOptionalDouble(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  String _normalizeDescription(String description) {
    return normalizeBookDescription(description);
  }

  Future<void> _resetAudioPlaybackState() async {
    try {
      await _audioPlayer?.stop();
    } catch (_) {}

    if (!mounted) {
      _podcastUrl = null;
      _loadedPodcastUrl = null;
      _audioDuration = null;
      _audioPosition = Duration.zero;
      _isPlaying = false;
      _isPlayerLoading = false;
      _playerError = null;
      _podcastError = null;
      _podcastNotFound = false;
      return;
    }

    setState(() {
      _podcastUrl = null;
      _loadedPodcastUrl = null;
      _audioDuration = null;
      _audioPosition = Duration.zero;
      _isPlaying = false;
      _isPlayerLoading = false;
      _playerError = null;
      _podcastError = null;
      _podcastNotFound = false;
    });
  }

  Future<void> _ensureAudioPlayer() async {
    if (_audioPlayer != null) return;

    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.speech());

    final player = AudioPlayer();

    player.playerStateStream.listen((state) {
      if (!mounted) return;
      final buffering = state.processingState == ProcessingState.loading ||
          state.processingState == ProcessingState.buffering;
      setState(() {
        _isPlayerLoading = buffering;
        if (state.processingState == ProcessingState.completed) {
          _isPlaying = false;
          _audioPosition = _audioDuration ?? Duration.zero;
        } else {
          _isPlaying = state.playing && !buffering;
        }
      });
    });

    player.positionStream.listen((position) {
      if (!mounted) return;
      setState(() {
        _audioPosition = position;
      });
      final now = DateTime.now();
      if (_lastProgressSave == null ||
          now.difference(_lastProgressSave!) > const Duration(seconds: 3)) {
        _lastProgressSave = now;
        PodcastProgressService.savePosition(_progressBookId, position);
      }
    });

    player.durationStream.listen((duration) {
      if (!mounted) return;
      setState(() {
        _audioDuration = duration;
      });
    });

    _audioPlayer = player;
  }

  Future<void> _startPlayback() async {
    final url = _podcastUrl;
    if (url == null) return;
    await _ensureAudioPlayer();

    try {
      if (mounted) {
        setState(() {
          _isPlayerLoading = true;
          _playerError = null;
        });
      }

      if (_loadedPodcastUrl != url) {
        final duration = await _audioPlayer!.setUrl(url);
        final saved = await PodcastProgressService.loadPosition(_progressBookId);
        if (mounted) {
          setState(() {
            _audioDuration = duration;
            _audioPosition = saved ?? Duration.zero;
          });
        }
        if (saved != null && saved > Duration.zero) {
          await _audioPlayer!.seek(saved);
        }
        _loadedPodcastUrl = url;
      }

      await _audioPlayer!.play();
    } catch (e) {
      if (mounted) {
        setState(() {
          _playerError = '播放失敗：$e';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isPlayerLoading = false;
        });
      }
    }
  }

  Future<void> _togglePlayback() async {
    if (_podcastUrl == null || _isPlayerLoading) return;
    await _ensureAudioPlayer();

    if (_isPlaying) {
      await _audioPlayer?.pause();
      if (mounted) {
        setState(() {
          _isPlaying = false;
        });
      }
    } else {
      await _startPlayback();
    }
  }

  void _seekToFraction(double value) {
    final duration = _audioDuration;
    if (duration == null || _audioPlayer == null) return;
    final clamped = value.clamp(0.0, 1.0);
    final targetMillis = (duration.inMilliseconds * clamped).round();
    final position = Duration(milliseconds: targetMillis);
    _audioPlayer!.seek(position);
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hours = duration.inHours;
    if (hours > 0) {
      final h = hours.toString().padLeft(2, '0');
      return '$h:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }
}
