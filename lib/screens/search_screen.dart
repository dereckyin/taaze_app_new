import 'dart:async';
import 'package:flutter/material.dart';
import '../utils/bottom_load_guard.dart';
import '../widgets/book_card.dart';
import '../widgets/loading_widget.dart';
import '../services/search_service.dart';
import '../models/book.dart';
import 'book_detail_screen.dart';

class SearchScreen extends StatefulWidget {
  final String query;

  const SearchScreen({super.key, required this.query});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final BottomLoadGuard _bottomLoad = BottomLoadGuard();
  List<Book> _searchResults = [];
  bool _isSearching = false;
  bool _isLoadingMore = false;
  bool _hasMoreData = true;
  int _currentPage = 1;
  int _totalCount = 0;
  String _currentQuery = '';
  String? _error;
  String? _searchIntentHint;

  static const List<String> _exploreQueries = [
    '適合國中生的科幻小說',
    '村上春樹類似風格',
    '心理學入門書推薦',
    '親子共讀繪本',
    '程式設計 Python 入門',
  ];

  @override
  void initState() {
    super.initState();
    _searchController.text = widget.query;
    if (widget.query.isNotEmpty) {
      _performSearch(widget.query);
    } else {
      // 空白進入才打開鍵盤；已帶關鍵字進來時直接看結果。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFocusNode.requestFocus();
      });
    }

    // 設置滾動監聽器以實現無限滾動
    _scrollController.addListener(_onScroll);
  }

  void _dismissKeyboard() {
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    _bottomLoad.onScroll(_scrollController.position, _loadMoreResults);
  }

  void _loadMoreResults() async {
    if (!mounted || _isLoadingMore || !_hasMoreData || _currentQuery.isEmpty) {
      return;
    }

    setState(() {
      _isLoadingMore = true;
    });

    try {
      final moreResults = await SearchService.searchBooks(
        keyword: _currentQuery,
        page: _currentPage + 1,
      );

      if (mounted) {
        setState(() {
          if (moreResults.books.isEmpty) {
            _hasMoreData = false;
          } else {
            _searchResults.addAll(moreResults.books);
            _currentPage++;
            _hasMoreData = moreResults.hasMore;
            if (moreResults.totalCount > 0) {
              _totalCount = moreResults.totalCount;
            }
          }
          _isLoadingMore = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingMore = false;
          // 載入更多失敗時不顯示錯誤，只是停止載入
        });
      }
    }
  }

  Future<void> _performSearch(String query) async {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isNotEmpty) {
      _dismissKeyboard();
    }

    if (trimmedQuery.isEmpty) {
      setState(() {
        _searchResults = [];
        _currentQuery = '';
        _isSearching = false;
        _error = null;
        _currentPage = 1;
        _hasMoreData = true;
        _totalCount = 0;
      });
      return;
    }

    _bottomLoad.reset();
    if (mounted) {
      setState(() {
        _isSearching = true;
        _currentQuery = trimmedQuery;
        _error = null;
        _searchIntentHint = null;
        _currentPage = 1;
        _hasMoreData = true;
      });
    }

    try {
      final results = await SearchService.searchBooks(
        keyword: trimmedQuery,
        page: 1,
      );
      if (mounted) {
        setState(() {
          _searchResults = results.books;
          _searchIntentHint = results.intentHint;
          _isSearching = false;
          _currentPage = 1;
          _hasMoreData = results.hasMore;
          _totalCount = results.totalCount > 0
              ? results.totalCount
              : results.books.length;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '搜尋失敗：${e.toString()}';
          _isSearching = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Container(
          height: 40,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.2),
            borderRadius: BorderRadius.circular(20),
          ),
          child: TextField(
            controller: _searchController,
            focusNode: _searchFocusNode,
            autofocus: widget.query.isEmpty,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: '搜尋書籍...',
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              prefixIcon: Icon(
                Icons.search,
                color: Colors.white.withValues(alpha: 0.7),
              ),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: Icon(
                        Icons.clear,
                        color: Colors.white.withValues(alpha: 0.7),
                        size: 20,
                      ),
                      onPressed: () {
                        _searchController.clear();
                        _performSearch('');
                      },
                    )
                  : null,
            ),
            onChanged: (_) {
              setState(() {}); // 重新構建以顯示/隱藏清除按鈕
            },
            onSubmitted: _performSearch,
            textInputAction: TextInputAction.search,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search, color: Colors.white),
            onPressed: () => _performSearch(_searchController.text),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isSearching) {
      return const Center(child: LoadingWidget());
    }

    if (_error != null) {
      return _buildErrorState();
    }

    if (_currentQuery.isEmpty) {
      return _buildEmptyState();
    }

    if (_searchResults.isEmpty) {
      return _buildNoResultsState();
    }

    return _buildSearchResults();
  }

  Widget _buildErrorState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.error_outline, size: 80, color: Colors.red[400]),
          const SizedBox(height: 16),
          Text(
            '搜尋出錯',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(color: Colors.red[600]),
          ),
          const SizedBox(height: 8),
          Text(
            _error ?? '未知錯誤',
            style: Theme.of(
              context,
            ).textTheme.bodyLarge?.copyWith(color: Colors.grey[500]),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () {
              setState(() {
                _error = null;
              });
              _performSearch(_currentQuery);
            },
            child: const Text('重試'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Icon(Icons.search, size: 64, color: Colors.grey[400]),
          const SizedBox(height: 12),
          Text(
            '搜尋書籍',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: Colors.grey[700],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '支援 ISBN、關鍵字與自然語句（語意搜尋）',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Colors.grey[600],
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '試試這些探索句',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _exploreQueries.map((q) {
              return ActionChip(
                label: Text(q),
                onPressed: () {
                  _searchController.text = q;
                  _performSearch(q);
                },
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildNoResultsState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.search_off, size: 80, color: Colors.grey[400]),
          const SizedBox(height: 16),
          Text(
            '找不到相關書籍',
            style: Theme.of(
              context,
            ).textTheme.headlineSmall?.copyWith(color: Colors.grey[600]),
          ),
          const SizedBox(height: 8),
          Text(
            '請嘗試其他關鍵字',
            style: Theme.of(
              context,
            ).textTheme.bodyLarge?.copyWith(color: Colors.grey[500]),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchResults() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('搜尋結果', style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(width: 8),
                  Text(
                    '(${_totalCount > 0 ? _totalCount : _searchResults.length} 本書)',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Colors.grey[600],
                    ),
                  ),
                ],
              ),
              if (_searchIntentHint != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.auto_awesome,
                        size: 18,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _searchIntentHint!,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        // 搜尋結果列表
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _searchResults.length + (_hasMoreData ? 1 : 0),
            itemBuilder: (context, index) {
              // 如果是最後一個項目且還有更多資料，顯示載入指示器
              if (index == _searchResults.length) {
                return _buildLoadingMoreIndicator();
              }

              final book = _searchResults[index];
              return BookListTile(
                book: book,
                showProductKind: true,
                showAddToCartButton: false, // 移除購物車按鈕
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => BookDetailScreen(book: book),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildLoadingMoreIndicator() {
    return SizedBox(
      height: 56,
      child: Center(
        child: _isLoadingMore
            ? const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Text('載入更多...'),
                ],
              )
            : _hasMoreData
            ? const Text('滑動到底部載入更多', style: TextStyle(color: Colors.grey))
            : const Text('沒有更多資料了', style: TextStyle(color: Colors.grey)),
      ),
    );
  }
}
