import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/cached_image_widget.dart';
import '../config/api_config.dart';
import '../providers/book_provider.dart';
import '../models/product_category.dart';
import '../providers/banner_provider.dart';
import '../providers/today_deals_provider.dart';
import '../providers/bestsellers_provider.dart';
import '../providers/new_arrivals_provider.dart';
import '../providers/ebook_new_arrivals_provider.dart';
import '../providers/used_books_latest_provider.dart';
import '../providers/theme_content_provider.dart';
import '../models/banner.dart' as banner_model;
import '../widgets/book_card.dart';
import '../widgets/custom_app_bar.dart';
import '../utils/debug_helper.dart';
import 'book_detail_screen.dart';
import 'search_screen.dart';
import 'category_browse_screen.dart';
import '../widgets/site_nav_drawer.dart';
import 'book_list_screen.dart';
import 'barcode_scanner_screen.dart';
import 'bookstore/bookstore_entry_screen.dart';
import 'ai_chat_screen.dart';
import 'ai_listing_wizard_screen.dart';
import 'podcast_hub_screen.dart';
import '../providers/auth_provider.dart';
import '../widgets/theme_activity_section.dart';
import '../widgets/social_feed_section.dart';
import '../widgets/for_you_section.dart';
import '../widgets/stable_section_slot.dart';
import 'login_screen.dart';
import 'main_screen.dart';
import 'messages_hub_screen.dart';
import '../providers/support_provider.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _searchController = TextEditingController();
  final PageController _bannerPageController = PageController();
  final ScrollController _feedController = ScrollController();
  Timer? _bannerTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      context.read<BookProvider>().clearError();
      context.read<BannerProvider>().clearError();
      // Load podcast books
      context.read<BookProvider>().loadPodcastBooks();
      _startBannerTimer();
      final auth = context.read<AuthProvider>();
      if (auth.isAuthenticated) {
        final token = await auth.tokenForApi();
        if (token != null && mounted) {
          await context.read<SupportProvider>().refreshUnreadCount(token);
        }
      }
    });
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    _searchController.dispose();
    _bannerPageController.dispose();
    _feedController.dispose();
    super.dispose();
  }

  void _startBannerTimer() {
    _bannerTimer?.cancel();
    _bannerTimer = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (!mounted) return;

        final bannerProvider = context.read<BannerProvider>();
        final banners = bannerProvider.banners;
      if (banners.isEmpty) return;
      if (!_bannerPageController.hasClients) return;

      final currentPage = _bannerPageController.page?.round() ?? 0;
      final nextIndex = (currentPage + 1) % banners.length;

      // PageController 會在還沒 attach 時丟出 assertion，需要防護。
      try {
          _bannerPageController.animateToPage(
            nextIndex,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
          );
      } catch (e) {
        DebugHelper.log(
          'HomeScreen banner auto-scroll skipped: $e',
          tag: 'HomeScreen',
        );
      }
    });
  }

  void _stopBannerTimer() {
    _bannerTimer?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      drawer: const SiteNavDrawer(),
      appBar: SearchAppBar(
        controller: _searchController,
        onMenuPressed: () => _scaffoldKey.currentState?.openDrawer(),
        onSearchPressed: () {
          if (_searchController.text.isNotEmpty) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) =>
                    SearchScreen(query: _searchController.text),
              ),
            );
          }
        },
      ),
      // 不要用 BookProvider 包住整頁。下拉更新會 notifyListeners，
      // 若因此重建 RefreshIndicator 裡的捲動區，內容會被拆掉變成空白。
      body: RefreshIndicator(
        onRefresh: () async {
          await Future.wait([
            context.read<BookProvider>().loadPodcastBooks(),
            context.read<BannerProvider>().refreshBanners(),
            context.read<TodayDealsProvider>().refreshTodayDeals(),
            context.read<BestsellersProvider>().refreshBestsellers(),
            context.read<NewArrivalsProvider>().refreshNewArrivals(),
            context.read<EbookNewArrivalsProvider>().refreshEbooks(),
            context.read<UsedBooksLatestProvider>().refreshUsedBooks(),
            context.read<ThemeContentProvider>().load(),
          ]);
        },
        child: SingleChildScrollView(
          controller: _feedController,
          primary: false,
          physics: const AlwaysScrollableScrollPhysics(
            parent: ClampingScrollPhysics(),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 橫幅廣告區域 - 增強視覺突出度
              _buildBannerSection(),

              // 快速功能區域
              _buildQuickActionsSection(),

              // 客服入口（溝通主幹道，置於首頁顯眼位置）
              _buildSupportEntryBanner(),

              // 分類導航
              Consumer<BookProvider>(
                builder: (context, bookProvider, _) {
                  return _buildCategorySection(bookProvider.categories);
                },
              ),

              // 依購買興趣推薦（未登入或沒有購買紀錄時不顯示）
              const ForYouSection(),

              // 今日特惠
              _buildTodayDealsSection(),

              // 折價券區域 - 移到更下方，降低視覺權重
              _buildCouponSection(),

              // 暢銷排行榜
              _buildBestsellersSection(),

              // 注目新品
              _buildNewReleasesSection(),

              // 電子書注目新品
              _buildEbookNewArrivalsSection(),

              // 最新上架二手書
              _buildUsedBooksSection(),

              // 書友動態
              const SocialFeedSection(),

              // Podcast
              _buildPodcastSection(),

              // 主題活動 / 百貨熱門（置於首頁最下方）
              const ThemeActivitySection(),

              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBannerSection() {
    return Consumer<BannerProvider>(
      builder: (context, bannerProvider, child) {
        final banners = bannerProvider.activeBanners;
        final showError = bannerProvider.error != null &&
            banners.isEmpty &&
            !bannerProvider.isLoading;
        // 載入中先佔住跟正式橫幅一樣的高度，避免滑動中高度從 0 跳到 200。
        return StableSectionSlot(
          loading: bannerProvider.isLoading && banners.isEmpty,
          hasItems: banners.isNotEmpty || showError,
          placeholder: const _BannerPlaceholder(),
          child: showError
              ? Container(
                  height: 200,
                  margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: Colors.grey[100],
                  ),
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 48,
                          color: Colors.grey[400],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '橫幅載入失敗',
                          style: TextStyle(color: Colors.grey[600]),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () => bannerProvider.refreshBanners(),
                          child: const Text('重試'),
                        ),
                      ],
                    ),
                  ),
                )
              : banners.isEmpty
              ? const _BannerPlaceholder()
              : Container(
                  height: 200,
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        GestureDetector(
                          onPanStart: (_) => _stopBannerTimer(),
                          onPanEnd: (_) => _startBannerTimer(),
                          child: PageView.builder(
                            controller: _bannerPageController,
                            itemCount: banners.length,
                            itemBuilder: (context, index) {
                              return _buildBannerCard(banners[index]);
                            },
                          ),
                        ),
                        if (banners.length > 1)
                          Positioned(
                            bottom: 16,
                            left: 0,
                            right: 0,
                            child: AnimatedBuilder(
                              animation: _bannerPageController,
                              builder: (context, _) {
                                final page = _bannerPageController.hasClients
                                    ? (_bannerPageController.page ?? 0)
                                    : 0.0;
                                final current = page
                                    .round()
                                    .clamp(0, banners.length - 1);
                                return Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: List.generate(
                                    banners.length,
                                    (index) => Container(
                                      width: 8,
                                      height: 8,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: current == index
                                            ? Colors.white
                                            : Colors.white.withValues(
                                                alpha: 0.5,
                                              ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
        );
      },
    );
  }

  Widget _buildBannerCard(banner_model.Banner banner) {
    return GestureDetector(
      onTap: () => _handleBannerAction(banner),
      child: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (banner.imageUrl.isNotEmpty)
              BannerImage(
                imageUrl: banner.imageUrl,
                fit: BoxFit.cover,
              )
            else
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: _getBannerGradientColors(banner.type),
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),

            // 遮罩層
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.black.withValues(alpha: 0.35),
                    Colors.black.withValues(alpha: 0.08),
                  ],
                  begin: Alignment.centerLeft,
                  end: Alignment.centerRight,
                ),
              ),
            ),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // 類型標籤
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      banner.type.displayName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),

                  // 標題
                  Text(
                    banner.title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),

                  // 副標題
                  if (banner.subtitle.isNotEmpty)
                    Text(
                      banner.subtitle,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Color> _getBannerGradientColors(banner_model.BannerType type) {
    switch (type) {
      case banner_model.BannerType.promotion:
        return [Colors.red, Colors.orange];
      case banner_model.BannerType.announcement:
        return [Colors.blue, Colors.indigo];
      case banner_model.BannerType.featured:
        return [Colors.purple, Colors.deepPurple];
      case banner_model.BannerType.newRelease:
        return [Colors.green, Colors.teal];
      case banner_model.BannerType.event:
        return [Colors.amber, Colors.orange];
    }
  }

  Future<void> _handleBannerAction(banner_model.Banner banner) async {
    if (banner.actionUrl == null) return;

    final actionUrl = banner.actionUrl!;

    // 檢查是否為外部 URL（http/https）
    if (actionUrl.startsWith('http://') || actionUrl.startsWith('https://')) {
      await _launchExternalUrl(actionUrl);
      return;
    }

    // 處理內部路由
    switch (actionUrl) {
      case '/search':
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const SearchScreen(query: ''),
          ),
        );
        break;
      case '/register':
        // 跳轉到註冊頁面
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('跳轉到註冊頁面')));
        break;
      case '/cart':
        // 跳轉到購物車
        Navigator.pushNamed(context, '/cart');
        break;
      case '/books/sale':
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const BookListScreen(
              title: '特價書籍',
              endpoint: '/api/books/today-deals',
              startNum: 0,
              endNum: 19,
            ),
          ),
        );
        break;
      case '/books/new':
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => const BookListScreen(
              title: '新書上架',
              endpoint: '/api/books/new-releases',
              startNum: 0,
              endNum: 19,
            ),
          ),
        );
        break;
      default:
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('跳轉到: $actionUrl')));
    }
  }

  Future<void> _launchExternalUrl(String url) async {
    try {
      final Uri uri = Uri.parse(url);

      // 嘗試多種啟動模式
      bool launched = false;

      // 首先嘗試在外部瀏覽器中開啟
      if (await canLaunchUrl(uri)) {
        try {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          launched = true;
          DebugHelper.log('成功在外部瀏覽器開啟連結: $url', tag: 'HomeScreen');
        } catch (e) {
          DebugHelper.log(
            '外部瀏覽器開啟失敗，嘗試其他方式: ${e.toString()}',
            tag: 'HomeScreen',
          );
        }
      }

      // 如果外部瀏覽器失敗，嘗試預設模式
      if (!launched) {
        try {
          await launchUrl(uri);
          launched = true;
          DebugHelper.log('成功開啟連結: $url', tag: 'HomeScreen');
        } catch (e) {
          DebugHelper.log('預設模式開啟失敗: ${e.toString()}', tag: 'HomeScreen');
        }
      }

      if (!launched) {
        throw Exception('無法開啟連結，請檢查網路連線或瀏覽器設定');
      }
    } catch (e) {
      DebugHelper.log('開啟外部連結失敗: ${e.toString()}', tag: 'HomeScreen');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('無法開啟連結，請檢查網路連線或瀏覽器設定'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  void _openTodayDealsPage() {
    _launchExternalUrl('https://www.taaze.tw/act66.html');
  }

  Future<void> _openSupport({bool requireLogin = true}) async {
    final auth = context.read<AuthProvider>();
    if (requireLogin && !auth.isAuthenticated) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('請先登入後再聯絡客服')),
      );
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
      if (!mounted) return;
      if (!context.read<AuthProvider>().isAuthenticated) return;
    }
    if (!mounted) return;
    final support = context.read<SupportProvider>();
    final token = await context.read<AuthProvider>().tokenForApi();
    if (!mounted) return;
    if (token != null) {
      await support.refreshUnreadCount(token);
    }
    if (!mounted) return;
    // Prefer bottom「訊息」tab (客服); fall back to pushed hub if MainScreen
    // is not the current root host (e.g. unexpected navigation stack).
    if (MainScreen.navKey.currentState != null) {
      MainScreen.openMessages(tab: 0);
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => const MessagesHubScreen(initialTab: 0),
        ),
      );
    }
  }

  Widget _buildSupportEntryBanner() {
    return Consumer2<AuthProvider, SupportProvider>(
      builder: (context, auth, support, _) {
        final unread = support.unreadCount;
        final primary = Theme.of(context).colorScheme.primary;
        return Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Material(
            color: primary.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _openSupport(),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                child: Row(
                  children: [
                    Icon(Icons.support_agent, color: primary, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '聯絡客服',
                                style: TextStyle(
                                  color: primary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              if (unread > 0) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE53935),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    '$unread',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '訂單、書籍、會員問題',
                            style: TextStyle(
                              color: Colors.grey[700],
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: primary.withValues(alpha: 0.7),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildQuickActionsSection() {
    final actions = [
      _QuickActionItem(
        icon: Icons.smart_toy_outlined,
        label: 'AI 智能助手',
        color: const Color(0xFF4F6BED),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const AiChatScreen()),
          );
        },
      ),
      _QuickActionItem(
        icon: Icons.support_agent,
        label: '聯絡客服',
        color: const Color(0xFFE91E63),
        onTap: () => _openSupport(),
      ),
      _QuickActionItem(
        icon: Icons.camera_alt_outlined,
        label: 'AI上架精靈',
        color: const Color(0xFFEE6E99),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const AiListingWizardScreen(),
            ),
          );
        },
      ),
      _QuickActionItem(
        icon: Icons.podcasts_outlined,
        label: 'podcast',
        color: const Color(0xFF00A7A0),
        onTap: _navigateToPodcast,
      ),
      _QuickActionItem(
        icon: Icons.storefront_outlined,
        label: '實體書店',
        color: const Color(0xFFF08A24),
        badge: 'NEW',
        onTap: () async {
          final auth = context.read<AuthProvider>();
          if (!auth.isAuthenticated) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('請先登入後再使用門市自助結帳')),
            );
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LoginScreen()),
            );
            return;
          }
          if (!mounted) return;
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BookstoreEntryScreen()),
          );
        },
      ),
      _QuickActionItem(
        icon: FontAwesomeIcons.qrcode,
        label: '掃描條碼',
        color: const Color(0xFF9B6EF3),
        onTap: () async {
          final auth = context.read<AuthProvider>();
          if (!auth.isAuthenticated) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('請先登入後再掃描條碼')),
            );
            await Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const LoginScreen()),
            );
            return;
          }
          if (!mounted) return;
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => const BarcodeScannerScreen(),
            ),
          );
        },
      ),
    ];

    // 兩列快捷入口，避免單列過擠
    final firstRow = actions.take(3).toList();
    final secondRow = actions.skip(3).toList();

    Widget buildRow(List<_QuickActionItem> row) {
      return Row(
        children: [
          for (int index = 0; index < row.length; index++) ...[
            Expanded(child: _buildQuickActionTile(row[index], compact: true)),
            if (index != row.length - 1) const SizedBox(width: 10),
          ],
        ],
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        children: [
          buildRow(firstRow),
          const SizedBox(height: 10),
          buildRow(secondRow),
        ],
      ),
    );
  }

  Widget _buildQuickActionTile(_QuickActionItem item, {bool compact = false}) {
    final iconSize = compact ? 20.0 : 22.0;
    final containerSize = compact ? 40.0 : 44.0;
    final padding = compact
        ? const EdgeInsets.symmetric(horizontal: 8, vertical: 10)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 14);
    final labelStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: Colors.black87,
          fontSize: compact ? 11 : null,
        );

    final tile = Material(
      color: Colors.white,
      elevation: 1.2,
      borderRadius: BorderRadius.circular(16),
      shadowColor: Colors.black.withValues(alpha: 0.12),
      child: InkWell(
        onTap: item.onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: padding,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: containerSize,
                    height: containerSize,
                    decoration: BoxDecoration(
                      color: item.color.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      item.icon,
                      color: item.color,
                      size: iconSize,
                    ),
                  ),
                  if (item.badge != null)
                    Positioned(
                      top: -6,
                      right: -10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE53935),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: Text(
                          item.badge!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            height: 1.1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: compact ? 8 : 10),
              Text(
                item.label,
                textAlign: TextAlign.center,
                style: labelStyle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );

    return tile;
  }

  Widget _buildCategorySection(List<String> categories) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('分類', style: Theme.of(context).textTheme.headlineSmall),
              TextButton(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => const CategoryBrowseScreen(),
                    ),
                  );
                },
                child: const Text('查看全部'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 100,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: categories.length,
            itemBuilder: (context, index) {
              final category = categories[index];
              return GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => CategoryBrowseScreen(
                        initialCategoryName: category,
                      ),
                    ),
                  );
                },
                child: Container(
                  width: 80,
                  margin: const EdgeInsets.only(right: 12),
                  child: Column(
                    children: [
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          color: Theme.of(
                            context,
                          ).colorScheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(30),
                        ),
                        child: Icon(
                          ProductCategory.getIcon(category),
                          color: Theme.of(context).colorScheme.primary,
                          size: 30,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        category,
                        style: Theme.of(context).textTheme.bodySmall,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  // 今日特惠板塊
  Widget _buildTodayDealsSection() {
    return Consumer<TodayDealsProvider>(
      builder: (context, todayDealsProvider, child) {
        return StableSectionSlot(
          loading: todayDealsProvider.isLoading,
          hasItems: todayDealsProvider.todayDeals.isNotEmpty,
          placeholder: _buildSectionSkeleton('今日特惠'),
          child: _buildBookSection(
            title: '今日特惠',
            books: todayDealsProvider.todayDeals,
            onViewAll: _openTodayDealsPage,
          ),
        );
      },
    );
  }

  // 暢銷排行榜板塊（使用 BestsellersProvider）
  Widget _buildBestsellersSection() {
    return Consumer<BestsellersProvider>(
      builder: (context, bestsellersProvider, child) {
        final bestsellers = bestsellersProvider.bestsellers;
        return StableSectionSlot(
          loading: bestsellersProvider.isLoading,
          hasItems: bestsellers.isNotEmpty,
          placeholder: _buildSectionSkeleton('暢銷排行榜'),
          child: _buildRankedBookSection(
            title: '暢銷排行榜',
            books: bestsellers,
            onViewAll: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const BookListScreen(
                    title: '暢銷排行榜',
                    endpoint: '/content/bestsellers',
                    startNum: 0,
                    endNum: 19,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  // 注目新品板塊
  Widget _buildNewReleasesSection() {
    return Consumer<NewArrivalsProvider>(
      builder: (context, newArrivalsProvider, child) {
        final newArrivals = newArrivalsProvider.newArrivals;
        return StableSectionSlot(
          loading: newArrivalsProvider.isLoading,
          hasItems: newArrivals.isNotEmpty,
          placeholder: _buildSectionSkeleton('注目新品'),
          child: _buildBookSection(
            title: '注目新品',
            books: newArrivals,
            onViewAll: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => BookListScreen(
                    title: '注目新品',
                    endpoint: ApiConfig.newArrivalsEndpoint,
                    startNum: 0,
                    endNum: 19,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildEbookNewArrivalsSection() {
    return Consumer<EbookNewArrivalsProvider>(
      builder: (context, ebookProvider, child) {
        final ebooks = ebookProvider.ebooks;
        return StableSectionSlot(
          loading: ebookProvider.isLoading,
          hasItems: ebooks.isNotEmpty,
          placeholder: _buildSectionSkeleton('電子書注目新品'),
          child: _buildBookSection(
            title: '電子書注目新品',
            books: ebooks,
            onViewAll: _navigateToEbookNewArrivals,
          ),
        );
      },
    );
  }

  void _navigateToEbookNewArrivals() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => BookListScreen(
          title: '電子書注目新品',
          endpoint: ApiConfig.ebookNewArrivalsEndpoint,
          startNum: 0,
          endNum: 19,
        ),
      ),
    );
  }

  // 最新上架二手書板塊
  Widget _buildUsedBooksSection() {
    return Consumer<UsedBooksLatestProvider>(
      builder: (context, usedProvider, child) {
        final usedBooks = usedProvider.usedBooks;
        return StableSectionSlot(
          loading: usedProvider.isLoading,
          hasItems: usedBooks.isNotEmpty,
          placeholder: _buildSectionSkeleton('最新上架二手書'),
          child: _buildBookSection(
            title: '最新上架二手書',
            books: usedBooks,
            onViewAll: _navigateToUsedBooksLatest,
          ),
        );
      },
    );
  }

  void _navigateToUsedBooksLatest() {
        Navigator.push(
          context,
          MaterialPageRoute(
        builder: (context) => BookListScreen(
              title: '最新上架二手書',
          endpoint: ApiConfig.usedBooksLatestEndpoint,
              startNum: 0,
              endNum: 19,
            ),
          ),
    );
  }

  // Podcast板塊
  Widget _buildPodcastSection() {
    return Consumer<BookProvider>(
      builder: (context, bookProvider, child) {
        final podcastBooks = bookProvider.podcastBooks;
        return StableSectionSlot(
          loading:
              !bookProvider.podcastSettled || bookProvider.isLoadingPodcast,
          hasItems: podcastBooks.isNotEmpty,
          placeholder: _buildSectionSkeleton('Podcast'),
          child: _buildBookSection(
            title: 'Podcast',
            books: podcastBooks,
            onViewAll: _navigateToPodcast,
          ),
        );
      },
    );
  }

  void _navigateToPodcast() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const PodcastHubScreen()),
    );
  }

  // 通用的書籍板塊構建方法
  Widget _buildBookSection({
    required String title,
    required List<dynamic> books,
    required VoidCallback onViewAll,
  }) {
    if (books.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              TextButton(
                onPressed: onViewAll,
                child: const Text('查看更多'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 280,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: books.length,
            itemBuilder: (context, index) {
              final book = books[index];
              return Container(
                key: ValueKey('home-book-${book.id}'),
                width: 160,
                margin: const EdgeInsets.only(right: 12),
                child: BookCard(
                  book: book,
                  showAddToCartButton: false, // 移除購物車按鈕
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => BookDetailScreen(book: book),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  // 帶排行數字的書籍板塊構建方法（專用於暢銷排行榜）
  Widget _buildRankedBookSection({
    required String title,
    required List<dynamic> books,
    required VoidCallback onViewAll,
  }) {
    if (books.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              TextButton(onPressed: onViewAll, child: const Text('查看更多')),
            ],
          ),
        ),
        SizedBox(
          height: 280,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            primary: false,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: books.length,
            itemBuilder: (context, index) {
              final book = books[index];
              return Container(
                key: ValueKey('home-rank-${book.id}'),
                width: 160,
                margin: const EdgeInsets.only(right: 12),
                child: RankedBookCard(
                  book: book,
                  rank: index + 1, // 使用索引+1作為排行數字
                  showAddToCartButton: false, // 移除購物車按鈕
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => BookDetailScreen(book: book),
                      ),
                    );
                  },
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  /// 跟真正的書列同一套標題與 280 高度，資料到了才換內容，捲動範圍不會突然變短。
  Widget _buildSectionSkeleton(String title) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              TextButton(onPressed: () {}, child: const Text('查看更多')),
            ],
          ),
        ),
        const SizedBox(
          height: 280,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: NeverScrollableScrollPhysics(),
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                _SkeletonCard(),
                SizedBox(width: 12),
                _SkeletonCard(),
                SizedBox(width: 12),
                _SkeletonCard(),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  // 折價券區域 - 暫時隱藏
  Widget _buildCouponSection() {
    // 暫時不顯示折價券，保留方法方便日後恢復
    return const SizedBox.shrink();
  }

}

class _BannerPlaceholder extends StatelessWidget {
  const _BannerPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 200,
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      decoration: BoxDecoration(
        color: const Color(0xFFF3EFEC),
        borderRadius: BorderRadius.circular(12),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 160,
      height: 280,
      decoration: BoxDecoration(
        color: const Color(0xFFF3F3F3),
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}

class _QuickActionItem {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final String? badge;

  const _QuickActionItem({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.badge,
  });
}
