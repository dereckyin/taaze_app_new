import 'package:flutter/material.dart';
import 'config/api_config.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'theme/app_theme.dart';
import 'services/local_notification_service.dart';
import 'services/notification_service.dart';
import 'services/navigation_service.dart';
import 'providers/auth_provider.dart';
import 'providers/book_provider.dart';
import 'providers/cart_provider.dart';
import 'providers/notification_provider.dart';
import 'providers/banner_provider.dart';
import 'providers/today_deals_provider.dart';
import 'providers/bestsellers_provider.dart';
import 'providers/new_arrivals_provider.dart';
import 'providers/ebook_new_arrivals_provider.dart';
import 'providers/used_books_latest_provider.dart';
import 'providers/second_hand_application_provider.dart';
import 'providers/ai_chat_provider.dart';
import 'providers/ai_listing_wizard_provider.dart';
import 'providers/coupon_provider.dart';
import 'providers/orders_provider.dart';
import 'providers/watchlist_provider.dart';
import 'providers/theme_content_provider.dart';
import 'providers/social_feed_provider.dart';
import 'providers/bookstore_provider.dart';
import 'providers/support_provider.dart';
import 'services/onboarding_prefs.dart';
import 'screens/main_screen.dart';
import 'screens/onboarding_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 上線前測試：使用正式 API。本機開發時可改為 ApiConfig.useAndroidEmulatorLocal()
  ApiConfig.useProduction();

  // Avoid duplicate initialization if some plugin auto-started Firebase.
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp();
  }
  
  // 在 runApp() 之前初始化通知服務
  await LocalNotificationService.instance.initialize();
  
  runApp(const BookStoreApp());
}

/// 應用主頁面，根據登入狀態決定顯示哪個畫面
class AppHome extends StatefulWidget {
  const AppHome({super.key});

  @override
  State<AppHome> createState() => _AppHomeState();
}

class _AppHomeState extends State<AppHome> {
  bool _isInitialized = false;
  bool _showOnboarding = false;
  late final DateTime _splashStartAt;
  static const Duration _minSplash = Duration(milliseconds: 900);

  @override
  void initState() {
    super.initState();
    _splashStartAt = DateTime.now();
    _initializeAuth();
  }

  Future<void> _initializeAuth() async {
    final authProvider = context.read<AuthProvider>();
    final notifProvider = context.read<NotificationProvider>();
    final watchlistProvider = context.read<WatchlistProvider>();
    await authProvider.initializeAuth();
    
    // 如果已登入，同步本機暫存到後端並獲取最新清單
    if (authProvider.authToken != null) {
      await watchlistProvider.syncLocalToBackend(authProvider.authToken!);
      await watchlistProvider.fetchRemoteWatchlist(authProvider.authToken!);
    }

    notifProvider.setAuthToken(authProvider.authToken);
    await NotificationService.instance.initialize(
      provider: notifProvider,
      authToken: authProvider.authToken,
    );
    await notifProvider.refresh(authToken: authProvider.authToken);

    // 確保啟動畫面至少顯示一小段時間，避免瞬間跳轉
    final elapsed = DateTime.now().difference(_splashStartAt);
    if (elapsed < _minSplash) {
      await Future.delayed(_minSplash - elapsed);
    }

    final onboardingDone = await OnboardingPrefs.isCompleted();

    if (mounted) {
      setState(() {
        _isInitialized = true;
        _showOnboarding = !onboardingDone;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isInitialized) {
      // 顯示載入畫面
      return const SplashScreen();
    }

    if (_showOnboarding) {
      return OnboardingScreen(
        onComplete: () {
          if (mounted) {
            setState(() => _showOnboarding = false);
          }
        },
      );
    }

    return MainScreen(key: MainScreen.navKey);
  }
}

/// 啟動載入畫面。底色跟 logo 圖檔的畫布同一色，避免白底上浮出一塊灰。
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  /// temp_icons/taaze_icon.png 四角取樣約為 #F3EFEC。
  static const Color _canvas = Color(0xFFF3EFEC);

  late final AnimationController _controller;
  late final Animation<double> _fade;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    final curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _fade = curve;
    _scale = Tween<double>(begin: 0.86, end: 1).animate(curve);
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _canvas,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FadeTransition(
              opacity: _fade,
              child: ScaleTransition(
                scale: _scale,
                child: Image.asset(
                  'temp_icons/taaze_icon.png',
                  width: 132,
                  height: 132,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            ),
            const SizedBox(height: 28),
            FadeTransition(
              opacity: _fade,
              child: const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppTheme.primaryColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BookStoreApp extends StatelessWidget {
  const BookStoreApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => BookProvider()),
        ChangeNotifierProvider(create: (_) => CartProvider()),
        ChangeNotifierProvider(create: (_) => NotificationProvider()),
        ChangeNotifierProvider(create: (_) => BannerProvider()),
        ChangeNotifierProvider(create: (_) => TodayDealsProvider()),
        ChangeNotifierProvider(create: (_) => BestsellersProvider()),
        ChangeNotifierProvider(create: (_) => NewArrivalsProvider()),
        ChangeNotifierProvider(create: (_) => EbookNewArrivalsProvider()),
        ChangeNotifierProvider(create: (_) => UsedBooksLatestProvider()),
        ChangeNotifierProvider(create: (_) => SecondHandApplicationProvider()),
        ChangeNotifierProvider(create: (_) => OrdersProvider()),
        ChangeNotifierProvider(create: (_) => AiChatProvider()),
        ChangeNotifierProvider(create: (_) => AiListingWizardProvider()),
        ChangeNotifierProvider(create: (_) => CouponProvider()),
        ChangeNotifierProvider(create: (_) => WatchlistProvider()),
        ChangeNotifierProvider(create: (_) => ThemeContentProvider()),
        ChangeNotifierProvider(create: (_) => SocialFeedProvider()),
        ChangeNotifierProvider(create: (_) => BookstoreProvider()),
        ChangeNotifierProvider(create: (_) => SupportProvider()),
      ],
      child: MaterialApp(
        title: '讀冊生活網路書店',
        theme: AppTheme.lightTheme,
        debugShowCheckedModeBanner: false,
        navigatorKey: NavigationService.navigatorKey,
        home: const AppHome(),
      ),
    );
  }
}
