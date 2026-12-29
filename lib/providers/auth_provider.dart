import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import '../models/user.dart';
import '../models/captcha_response.dart';
import '../models/oauth_user.dart';
import '../services/auth_api_service.dart';
import '../services/auth_session.dart';
import '../services/oauth_service.dart';
import '../services/notification_service.dart';
import '../config/api_config.dart';
import '../config/test_config.dart';

const _authApiBaseUrlKey = 'auth_api_base_url';
const _authRenewedAtKey = 'auth_renewed_at';

class AuthProvider with ChangeNotifier implements AuthSessionHandler {
  AuthProvider() {
    AuthSession.handler = this;
  }

  User? _user;
  bool _isLoading = false;
  String? _error;

  // 安全相關屬性
  int _loginAttempts = 0;
  DateTime? _lastFailedAttempt;
  bool _isAccountLocked = false;
  DateTime? _lockoutUntil;
  String? _lockedEmail;
  final List<String> _blockedIPs = [];

  // API相關屬性
  CaptchaResponse? _currentCaptcha;
  String? _authToken;
  String? _refreshToken;
  DateTime? _renewedAt;
  DateTime? _lastRenewFailure;
  Future<TokenRefreshStatus>? _refreshInFlight;
  bool _sessionExpired = false;
  bool _expiryNoticePending = false;

  /// 使用中的會員每天最多背景續期一次，讓登入期限持續往後延。
  static const Duration renewInterval = Duration(hours: 24);
  static const Duration _renewRetryDelay = Duration(minutes: 5);

  // OAuth相關屬性
  OAuthUser? _oauthUser;
  String? _oauthProvider;

  // 安全設定
  static const int maxLoginAttempts = 5;
  static const int lockoutDurationMinutes = 15;
  static const int maxAttemptsPerMinute = 3;
  static const int attemptResetHours = 24; // 登入嘗試次數重置時間（小時）

  User? get user => _user;
  bool get isLoading => _isLoading;
  String? get error => _error;
  bool get isAuthenticated => _user != null;
  bool get isAccountLocked => _isAccountLocked;
  int get remainingAttempts {
    return maxLoginAttempts - _loginAttempts;
  }

  CaptchaResponse? get currentCaptcha => _currentCaptcha;
  String? get authToken => _authToken;

  /// 上一次登入因過期而自動登出，且尚未重新登入。
  bool get sessionExpired => _sessionExpired;

  /// 每次登入過期只提示一次。
  bool takeExpiryNotice() {
    final pending = _expiryNoticePending;
    _expiryNoticePending = false;
    return pending;
  }
  OAuthUser? get oauthUser => _oauthUser;
  String? get oauthProvider => _oauthProvider;

  /// 是否可在 App 內刪除帳號（僅 Apple 登入且 JWT cust_id 為 AP 開頭）
  bool get canDeleteAccount {
    if (_oauthProvider != 'apple') return false;
    final custId = _custIdFromAuthToken;
    return custId != null && custId.toUpperCase().startsWith('AP');
  }

  Future<bool> login(
    String email,
    String password, {
    String? captchaCode,
  }) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      // 測試模式檢查
      if (TestConfig.enableTestMode) {
        print('🔧 [AuthProvider] ${TestConfig.testModeInfo}');
        print(
          '🔧 [AuthProvider] 跳過的檢查: ${TestConfig.skippedChecks.join(', ')}',
        );
      }

      // 1. 檢查帳戶是否被鎖定
      if (!TestConfig.skipAccountLockCheck &&
          await _isAccountLockedForEmail(email)) {
        _error = '帳戶已被鎖定，請稍後再試';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // 2. 檢查登入嘗試次數
      if (!TestConfig.skipLoginAttemptLimit &&
          _loginAttempts >= maxLoginAttempts) {
        await _lockAccount(email);
        _error = '登入嘗試次數過多，帳戶已被鎖定15分鐘';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // 3. 檢查速率限制
      if (!TestConfig.skipRateLimitCheck && !_checkRateLimit()) {
        _error = '嘗試次數過於頻繁，請稍後再試';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // 4. 驗證輸入
      if (!_validateLoginInput(email, password)) {
        _error = '請輸入有效的電子郵件和密碼';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // 5. 檢查驗證碼（強制要求）
      if (captchaCode == null || captchaCode.isEmpty) {
        _error = '請輸入驗證碼';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      if (_currentCaptcha?.captchaId == null) {
        _error = '驗證碼已過期，請刷新後重試';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // 6. 調用真實的API進行登入驗證
      print('🔧 [AuthProvider] 準備登入請求:');
      print('🔧 [AuthProvider] Email: $email');
      print('🔧 [AuthProvider] CaptchaId: ${_currentCaptcha!.captchaId}');
      print('🔧 [AuthProvider] CaptchaCode: $captchaCode');

      final loginRequest = LoginRequest(
        email: email,
        password: password,
        captchaId: _currentCaptcha!.captchaId,
        captchaCode: captchaCode,
      );

      final loginResponse = await AuthApiService.login(loginRequest);

      print('🔧 [AuthProvider] 登入響應處理:');
      print('🔧 [AuthProvider] Success: ${loginResponse.success}');
      print('🔧 [AuthProvider] Token: ${loginResponse.token}');
      print('🔧 [AuthProvider] Error: ${loginResponse.error}');
      print('🔧 [AuthProvider] User: ${loginResponse.user}');

      if (loginResponse.success) {
        // 登入成功，重置嘗試次數和驗證碼
        await _resetLoginAttempts();
        _currentCaptcha = null;
        _authToken = loginResponse.token;
        _refreshToken = loginResponse.refreshToken;
        _startSession();
        if (_authToken != null) {
          await NotificationService.instance.updateAuthToken(_authToken!);
        }

        if (loginResponse.user != null) {
          _user = User(
            id: loginResponse.user!.id,
            email: loginResponse.user!.email,
            name: loginResponse.user!.name,
            avatar: loginResponse.user!.avatar,
            createdAt: loginResponse.user!.createdAt,
            lastLoginAt: loginResponse.user!.lastLoginAt,
          );
        }

        // 保存token和用戶信息到本地存儲
        await _saveTokens();
        await _saveUserData();

        // Register FCM token with backend when login success
        try {
          // Lazy import to avoid circular dep in analyzer
          // ignore: avoid_dynamic_calls
          // We'll call NotificationService via a dynamic lookup at app init
        } catch (_) {}

        _isLoading = false;
        notifyListeners();
        return true;
      } else {
        // 登入失敗處理
        if (!TestConfig.skipIncrementFailedAttempts) {
          await _incrementLoginAttempts();
        } else {
          print('🔧 [AuthProvider] 測試模式：跳過登入失敗嘗試次數增加');
        }

        if (loginResponse.captcha != null) {
          // 獲取新的驗證碼
          _currentCaptcha = loginResponse.captcha;
        } else {
          // 如果沒有提供新驗證碼，獲取一個新的
          await fetchCaptcha();
        }

        _error = loginResponse.error ?? '登入失敗，請檢查帳號密碼和驗證碼';

        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _error = '登入失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> register(String email, String password, String name) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      // 模擬註冊API調用
      await Future.delayed(const Duration(seconds: 2));

      // 模擬註冊成功
      if (email.isNotEmpty && password.isNotEmpty && name.isNotEmpty) {
        _user = User(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          email: email,
          name: name,
          createdAt: DateTime.now(),
          lastLoginAt: DateTime.now(),
        );
        _isLoading = false;
        notifyListeners();
        return true;
      } else {
        _error = '請填寫所有必要欄位';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _error = '註冊失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> logout() async {
    await logoutWithApi();
  }

  void clearError() {
    _error = null;
    notifyListeners();
  }

  // ========== OAuth 登入方法 ==========

  /// Sign in with Apple 登入
  Future<bool> signInWithApple() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final response = await OAuthService.signInWithApple();

      if (response.success) {
        await _handleOAuthSuccess(response);
        return true;
      } else {
        _error = response.error ?? 'Apple 登入失敗';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _error = 'Apple 登入失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Google 登入
  Future<bool> signInWithGoogle() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final response = await OAuthService.signInWithGoogle();

      if (response.success) {
        await _handleOAuthSuccess(response);
        return true;
      } else {
        _error = response.error ?? 'Google 登入失敗';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _error = 'Google 登入失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// Facebook 登入
  Future<bool> signInWithFacebook() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final response = await OAuthService.signInWithFacebook();

      if (response.success) {
        await _handleOAuthSuccess(response);
        return true;
      } else {
        _error = response.error ?? 'Facebook 登入失敗';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _error = 'Facebook 登入失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// LINE 登入
  Future<bool> signInWithLine() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final response = await OAuthService.signInWithLine();

      if (response.success) {
        await _handleOAuthSuccess(response);
        return true;
      } else {
        _error = response.error ?? 'LINE 登入失敗';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _error = 'LINE 登入失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// 處理 OAuth 登入成功
  Future<void> _handleOAuthSuccess(OAuthLoginResponse response) async {
    if (response.user != null) {
      _oauthUser = response.user;
      _oauthProvider = response.user!.provider;
      _user = response.user!.toUser();
    }

    if (response.token != null) {
      _authToken = response.token;
      _refreshToken = response.refreshToken;
      _startSession();
    }

    // 重置登入嘗試次數（OAuth 登入成功）
    await _resetLoginAttempts();

    // 保存數據到本地存儲
    await _saveTokens();
    await _saveUserData();
    await _saveOAuthData();

    if (_authToken != null) {
      await NotificationService.instance.updateAuthToken(_authToken!);
    }

    _isLoading = false;
    notifyListeners();
  }

  // ========== 安全相關私有方法 ==========

  /// 檢查帳戶是否被鎖定
  Future<bool> _isAccountLockedForEmail(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final lockoutData = prefs.getString('lockout_$email');

    if (lockoutData != null) {
      final data = jsonDecode(lockoutData);
      final lockoutUntil = DateTime.parse(data['lockoutUntil']);

      if (DateTime.now().isBefore(lockoutUntil)) {
        return true;
      } else {
        // 鎖定時間已過，清除鎖定狀態
        await prefs.remove('lockout_$email');
      }
    }
    return false;
  }

  /// 鎖定帳戶
  Future<void> _lockAccount(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final lockoutUntil = DateTime.now().add(
      Duration(minutes: lockoutDurationMinutes),
    );

    final lockoutData = {
      'email': email,
      'lockoutUntil': lockoutUntil.toIso8601String(),
      'lockedAt': DateTime.now().toIso8601String(),
    };

    await prefs.setString('lockout_$email', jsonEncode(lockoutData));
    _isAccountLocked = true;
    _lockoutUntil = lockoutUntil;
    _lockedEmail = email;
  }

  /// 檢查速率限制
  bool _checkRateLimit() {
    final now = DateTime.now();

    if (_lastFailedAttempt != null) {
      final timeDiff = now.difference(_lastFailedAttempt!);
      if (timeDiff.inMinutes < 1 && _loginAttempts >= maxAttemptsPerMinute) {
        return false;
      }
    }
    return true;
  }

  /// 驗證登入輸入
  bool _validateLoginInput(String email, String password) {
    // 基本驗證
    if (email.isEmpty || password.isEmpty) {
      return false;
    }

    // 電子郵件格式驗證
    // final emailRegex = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$');
    // if (!emailRegex.hasMatch(email)) {
    //   return false;
    // }

    // 密碼長度驗證
    if (password.length < 6) {
      return false;
    }

    return true;
  }

  /// 模擬登入驗證（可替換為真實API調用）
  Future<bool> _simulateLoginValidation(String email, String password) async {
    // 這裡是模擬驗證邏輯
    // 在真實應用中，這裡會調用後端API
    await Future.delayed(const Duration(milliseconds: 500));

    // 模擬一些有效的測試帳戶
    final validAccounts = {
      'test@example.com': 'password123',
      'admin@example.com': 'admin123',
      'user@example.com': 'user123',
    };

    return validAccounts[email] == password;
  }

  /// 增加登入嘗試次數
  Future<void> _incrementLoginAttempts() async {
    // 檢查是否需要重置嘗試次數（基於時間）
    await _checkAndResetAttemptsIfExpired();

    _loginAttempts++;
    _lastFailedAttempt = DateTime.now();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('login_attempts', _loginAttempts);
    await prefs.setString(
      'last_failed_attempt',
      _lastFailedAttempt!.toIso8601String(),
    );
  }

  /// 重置登入嘗試次數
  Future<void> _resetLoginAttempts() async {
    _loginAttempts = 0;
    _lastFailedAttempt = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('login_attempts');
    await prefs.remove('last_failed_attempt');
  }

  /// 初始化安全狀態
  Future<void> _initializeSecurityState() async {
    final prefs = await SharedPreferences.getInstance();
    _loginAttempts = prefs.getInt('login_attempts') ?? 0;

    final lastFailedAttemptStr = prefs.getString('last_failed_attempt');
    if (lastFailedAttemptStr != null) {
      _lastFailedAttempt = DateTime.parse(lastFailedAttemptStr);
    }

    // 初始化時檢查是否需要重置嘗試次數
    await _checkAndResetAttemptsIfExpired();
  }

  /// 檢查並重置過期的登入嘗試次數
  Future<void> _checkAndResetAttemptsIfExpired() async {
    if (_lastFailedAttempt == null) return;

    final now = DateTime.now();
    final timeSinceLastAttempt = now.difference(_lastFailedAttempt!);

    // 如果距離上次失敗嘗試超過設定的重置時間，則重置嘗試次數
    if (timeSinceLastAttempt.inHours >= attemptResetHours) {
      await _resetLoginAttempts();
    }
  }

  /// 檢查IP是否被封鎖
  bool _isIPBlocked(String ip) {
    return _blockedIPs.contains(ip);
  }

  /// 封鎖IP
  void _blockIP(String ip) {
    if (!_blockedIPs.contains(ip)) {
      _blockedIPs.add(ip);
    }
  }

  /// 生成簡單驗證碼（用於演示）
  String generateSimpleCaptcha() {
    final random = DateTime.now().millisecondsSinceEpoch % 10000;
    return random.toString().padLeft(4, '0');
  }

  /// 驗證驗證碼
  bool validateCaptcha(String input, String expected) {
    return input == expected;
  }

  /// 獲取帳戶鎖定剩餘時間
  Duration? getLockoutRemainingTime() {
    if (_lockoutUntil != null && DateTime.now().isBefore(_lockoutUntil!)) {
      return _lockoutUntil!.difference(DateTime.now());
    }
    return null;
  }

  /// 手動解鎖帳戶（管理員功能）
  Future<void> unlockAccount(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('lockout_$email');
    _isAccountLocked = false;
    _lockoutUntil = null;
    _lockedEmail = null;
    notifyListeners();
  }

  /// 手動重置登入嘗試次數（管理員功能）
  Future<void> resetLoginAttempts() async {
    await _resetLoginAttempts();
    notifyListeners();
  }

  /// 獲取登入嘗試次數下次重置時間
  DateTime? getNextAttemptResetTime() {
    if (_lastFailedAttempt == null) return null;
    return _lastFailedAttempt!.add(Duration(hours: attemptResetHours));
  }

  /// 獲取距離下次重置的剩餘時間
  Duration? getTimeUntilAttemptReset() {
    final nextReset = getNextAttemptResetTime();
    if (nextReset == null) return null;

    final now = DateTime.now();
    if (now.isAfter(nextReset)) return Duration.zero;

    return nextReset.difference(now);
  }

  // ========== API相關方法 ==========

  /// 獲取驗證碼
  Future<CaptchaResponse?> fetchCaptcha({bool silent = false}) async {
    try {
      print('🔧 [AuthProvider] 開始獲取驗證碼...');
      _isLoading = true;
      if (!silent) notifyListeners();

      final captcha = await AuthApiService.getCaptcha();
      _currentCaptcha = captcha;

      print('🔧 [AuthProvider] 驗證碼獲取成功: ${captcha.captchaId}');

      _isLoading = false;
      notifyListeners();
      return captcha;
    } catch (e) {
      print('🔧 [AuthProvider] 驗證碼獲取失敗: ${e.toString()}');
      _error = '獲取驗證碼失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return null;
    }
  }

  /// 刷新驗證碼
  Future<CaptchaResponse?> refreshCaptcha() async {
    if (_currentCaptcha == null) {
      return await fetchCaptcha();
    }

    try {
      _isLoading = true;
      notifyListeners();

      final captcha = await AuthApiService.refreshCaptcha(
        _currentCaptcha!.captchaId,
      );
      _currentCaptcha = captcha;

      _isLoading = false;
      notifyListeners();
      return captcha;
    } catch (e) {
      _error = '刷新驗證碼失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return null;
    }
  }

  /// 使用API進行註冊
  Future<bool> registerWithApi(
    String email,
    String password,
    String name,
  ) async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final response = await AuthApiService.register(
        email: email,
        password: password,
        name: name,
      );

      if (response.success) {
        _authToken = response.token;
        _refreshToken = response.refreshToken;
        _startSession();

        if (response.user != null) {
          _user = User(
            id: response.user!.id,
            email: response.user!.email,
            name: response.user!.name,
            avatar: response.user!.avatar,
            createdAt: response.user!.createdAt,
            lastLoginAt: response.user!.lastLoginAt,
          );
        }

        _isLoading = false;
        notifyListeners();
        return true;
      } else {
        _error = response.error ?? '註冊失敗';
        _isLoading = false;
        notifyListeners();
        return false;
      }
    } catch (e) {
      _error = '註冊失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// 刪除帳號（呼叫後端軟刪除並清除本地登入狀態）
  Future<bool> deleteAccount() async {
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final token = await tokenForApi();
      if (token == null || token.isEmpty) {
        _error = '請先登入';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final response = await AuthApiService.deleteAccount(token);
      if (!response.success) {
        _error = response.error ?? '刪除帳號失敗';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      await OAuthService.signOutAll();

      try {
        await NotificationService.instance.revokeCurrentToken();
      } catch (_) {}

      _user = null;
      _authToken = null;
      _refreshToken = null;
      _currentCaptcha = null;
      _oauthUser = null;
      _oauthProvider = null;
      await _clearStoredData();

      _isLoading = false;
      notifyListeners();
      return true;
    } catch (e) {
      _error = '刪除帳號失敗：${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  /// 使用API進行登出
  Future<void> logoutWithApi() async {
    if (_authToken != null) {
      await AuthApiService.logout(_authToken!);
    }

    // OAuth 登出
    await OAuthService.signOutAll();

    // Try revoke FCM token on backend (best-effort)
    try {
      if (_authToken != null) {
        await NotificationService.instance.revokeCurrentToken();
      }
    } catch (_) {}

    _user = null;
    _authToken = null;
    _refreshToken = null;
    _currentCaptcha = null;
    _oauthUser = null;
    _oauthProvider = null;
    _error = null;

    // 清除本地存儲的數據
    await _clearStoredData();

    notifyListeners();
  }

  void _startSession() {
    _renewedAt = DateTime.now();
    _lastRenewFailure = null;
    _sessionExpired = false;
    _expiryNoticePending = false;
  }

  /// 刷新認證令牌
  Future<bool> refreshAuthToken() async =>
      await _refresh() == TokenRefreshStatus.refreshed;

  /// 同時只送出一個刷新請求，避免同一個 refresh token 被重複使用。
  Future<TokenRefreshStatus> _refresh() {
    final refreshToken = _refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) {
      return Future.value(TokenRefreshStatus.rejected);
    }
    return _refreshInFlight ??= _doRefresh(refreshToken)
        .whenComplete(() => _refreshInFlight = null);
  }

  Future<TokenRefreshStatus> _doRefresh(String refreshToken) async {
    final result = await AuthApiService.refreshToken(refreshToken);
    // 等待期間已登出或重新登入，丟棄這次結果。
    if (_refreshToken != refreshToken) {
      return TokenRefreshStatus.unavailable;
    }
    switch (result.status) {
      case TokenRefreshStatus.refreshed:
        _authToken = result.token;
        _refreshToken = result.refreshToken;
        _renewedAt = DateTime.now();
        _lastRenewFailure = null;
        NotificationService.instance.renewAuthToken(result.token!);
        await _saveTokens();
        // 同一會員的續期不通知畫面，避免首頁推薦等區塊重新載入。
        break;
      case TokenRefreshStatus.rejected:
        // access token 若仍有效就繼續用到期滿，之後不再嘗試這個 refresh token。
        _refreshToken = null;
        await _saveTokens();
        break;
      case TokenRefreshStatus.unavailable:
        _lastRenewFailure = DateTime.now();
        break;
    }
    return result.status;
  }

  String? _subjectOf(String token) =>
      _decodeJwtPayload(token)?['sub']?.toString();

  bool _isSameMember(String token) {
    final current = _authToken;
    if (current == null) return false;
    if (current == token) return true;
    final subject = _subjectOf(token);
    return subject != null && subject == _subjectOf(current);
  }

  @override
  bool get hasSession => _authToken != null;

  @override
  String currentToken(String token) =>
      _isSameMember(token) ? _authToken! : token;

  @override
  Future<AuthRecovery> recover(String rejectedToken) async {
    final current = _authToken;
    if (current == null) {
      return _sessionExpired
          ? const AuthRecovery.expired()
          : const AuthRecovery.unavailable();
    }
    if (!_isSameMember(rejectedToken)) {
      return const AuthRecovery.unavailable();
    }
    if (current != rejectedToken && !_isTokenExpired(current)) {
      return AuthRecovery.recovered(current);
    }
    final status = await _refresh();
    final latest = _authToken;
    if (latest == null) return const AuthRecovery.expired();
    if (status == TokenRefreshStatus.refreshed) {
      return AuthRecovery.recovered(latest);
    }
    if (status == TokenRefreshStatus.rejected) {
      await _expireSession();
      return const AuthRecovery.expired();
    }
    return const AuthRecovery.unavailable();
  }

  Future<void> _expireSession() async {
    if (_authToken == null && _user == null) return;
    _sessionExpired = true;
    _expiryNoticePending = true;
    NotificationService.instance.clearAuthToken();
    await _clearAuthSession(debugReason: '登入已過期');
    notifyListeners();
  }

  /// 檢查是否需要驗證碼（始終需要）
  bool shouldShowCaptcha() {
    return true; // 始終需要驗證碼
  }

  /// 清除驗證碼
  void clearCaptcha() {
    _currentCaptcha = null;
    notifyListeners();
  }

  // ========== Token 和用戶數據管理 ==========

  /// 保存token到本地存儲
  Future<void> _saveTokens() async {
    final prefs = await SharedPreferences.getInstance();
    if (_authToken != null) {
      await prefs.setString('auth_token', _authToken!);
    } else {
      await prefs.remove('auth_token');
    }
    if (_refreshToken != null) {
      await prefs.setString('refresh_token', _refreshToken!);
    } else {
      await prefs.remove('refresh_token');
    }
    if (_renewedAt != null) {
      await prefs.setInt(_authRenewedAtKey, _renewedAt!.millisecondsSinceEpoch);
    } else {
      await prefs.remove(_authRenewedAtKey);
    }
  }

  /// 保存用戶數據到本地存儲
  Future<void> _saveUserData() async {
    final prefs = await SharedPreferences.getInstance();
    if (_user != null) {
      await prefs.setString('user_data', jsonEncode(_user!.toJson()));
    } else {
      await prefs.remove('user_data');
    }
  }

  /// 從本地存儲恢復token
  Future<void> _loadTokens() async {
    final prefs = await SharedPreferences.getInstance();
    _authToken = prefs.getString('auth_token');
    _refreshToken = prefs.getString('refresh_token');
    final renewedAt = prefs.getInt(_authRenewedAtKey);
    _renewedAt = renewedAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(renewedAt);
  }

  /// 從本地存儲恢復用戶數據
  Future<void> _loadUserData() async {
    final prefs = await SharedPreferences.getInstance();
    final userDataStr = prefs.getString('user_data');
    if (userDataStr != null) {
      try {
        final userData = jsonDecode(userDataStr);
        _user = User.fromJson(userData);
      } catch (e) {
        // 如果解析失敗，清除無效數據
        await prefs.remove('user_data');
      }
    }
  }

  /// 保存 OAuth 數據到本地存儲
  Future<void> _saveOAuthData() async {
    final prefs = await SharedPreferences.getInstance();
    if (_oauthUser != null) {
      await prefs.setString(
        'oauth_user_data',
        jsonEncode(_oauthUser!.toJson()),
      );
      await prefs.setString('oauth_provider', _oauthProvider ?? '');
    } else {
      await prefs.remove('oauth_user_data');
      await prefs.remove('oauth_provider');
    }
  }

  /// 從本地存儲恢復 OAuth 數據
  Future<void> _loadOAuthData() async {
    final prefs = await SharedPreferences.getInstance();
    final oauthUserDataStr = prefs.getString('oauth_user_data');
    if (oauthUserDataStr != null) {
      try {
        final oauthUserData = jsonDecode(oauthUserDataStr);
        _oauthUser = OAuthUser.fromJson(oauthUserData);
        _oauthProvider = prefs.getString('oauth_provider');
      } catch (e) {
        // 如果解析失敗，清除無效數據
        await prefs.remove('oauth_user_data');
        await prefs.remove('oauth_provider');
      }
    }
  }

  /// 清除本地存儲的token和用戶數據
  Future<void> _clearStoredData() async {
    _renewedAt = null;
    _lastRenewFailure = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    await prefs.remove('refresh_token');
    await prefs.remove(_authRenewedAtKey);
    await prefs.remove('user_data');
    await prefs.remove('oauth_user_data');
    await prefs.remove('oauth_provider');
  }

  /// 初始化認證狀態（應用啟動時調用）
  Future<void> initializeAuth() async {
    await _loadTokens();
    await _syncAuthWithApiEnvironment();
    await _loadUserData();
    await _loadOAuthData();
    await _initializeSecurityState();

    if (_authToken == null && _refreshToken != null) {
      if (await _refresh() == TokenRefreshStatus.rejected) {
        await _expireSession();
      }
    } else {
      // 網路不佳時不長時間卡在啟動畫面，續期會在背景完成。
      await maintainSession().timeout(
        const Duration(seconds: 8),
        onTimeout: () {},
      );
    }

    notifyListeners();
  }

  /// 切換 API 環境後，舊環境簽發的 JWT 在新環境會變成 401。
  Future<void> _syncAuthWithApiEnvironment() async {
    final prefs = await SharedPreferences.getInstance();
    final currentBase = ApiConfig.baseUrl;
    final previousBase = prefs.getString(_authApiBaseUrlKey);

    if (previousBase != null &&
        previousBase != currentBase &&
        (_authToken != null || _refreshToken != null)) {
      await _clearAuthSession(
        debugReason: 'API 環境已切換 ($previousBase → $currentBase)',
      );
    } else if (previousBase == null &&
        _refreshToken != null &&
        _authToken != null) {
      if (await _refresh() == TokenRefreshStatus.rejected) {
        await _clearAuthSession(debugReason: '目前 API 無法刷新登入狀態');
      }
    }

    await prefs.setString(_authApiBaseUrlKey, currentBase);
  }

  Future<void> _clearAuthSession({String? debugReason}) async {
    _authToken = null;
    _refreshToken = null;
    _user = null;
    _oauthUser = null;
    _oauthProvider = null;
    await _clearStoredData();
    if (kDebugMode && debugReason != null) {
      print('🔧 [AuthProvider] $debugReason，已清除舊登入狀態');
    }
  }

  /// 維持登入狀態（啟動、回到前景時呼叫）。
  /// 已過期且無法續期時結束登入；仍有效時在背景續期。
  Future<void> maintainSession() async {
    final token = _authToken;
    if (token == null || token.isEmpty) return;

    if (_isTokenExpiringSoon(token)) {
      if (await _refresh() == TokenRefreshStatus.rejected &&
          _authToken == token &&
          _isTokenExpired(token)) {
        await _expireSession();
      }
      return;
    }

    if (_shouldRenewInBackground()) {
      unawaited(_refresh());
    }
  }

  bool _shouldRenewInBackground() {
    final refreshToken = _refreshToken;
    if (refreshToken == null || _isTokenExpired(refreshToken)) return false;
    final now = DateTime.now();
    final failedAt = _lastRenewFailure;
    if (failedAt != null && now.difference(failedAt) < _renewRetryDelay) {
      return false;
    }
    final renewedAt = _renewedAt;
    return renewedAt == null ||
        now.difference(renewedAt).abs() >= renewInterval;
  }

  /// 取得可用於 API 的 token；必要時先嘗試 refresh。
  /// 登入已過期且無法續期時回傳 null。
  Future<String?> tokenForApi({bool forceRefresh = false}) async {
    if (_authToken == null || _authToken!.isEmpty) {
      return null;
    }
    if (forceRefresh) {
      await _refresh();
    }
    await maintainSession();
    return _authToken;
  }

  bool _isTokenExpired(String token) =>
      _isTokenExpiringSoon(token, threshold: Duration.zero);

  @override
  void dispose() {
    if (identical(AuthSession.handler, this)) AuthSession.handler = null;
    super.dispose();
  }

  bool _isTokenExpiringSoon(
    String token, {
    Duration threshold = const Duration(minutes: 2),
  }) {
    final expiry = _getJwtExpiry(token);
    if (expiry == null) return false;
    return DateTime.now().isAfter(expiry.subtract(threshold));
  }

  DateTime? _getJwtExpiry(String token) {
    final payload = _decodeJwtPayload(token);
    if (payload == null) return null;
    final exp = payload['exp'];
    if (exp is int) {
      return DateTime.fromMillisecondsSinceEpoch(exp * 1000, isUtc: true)
          .toLocal();
    }
    if (exp is String) {
      final parsed = int.tryParse(exp);
      if (parsed != null) {
        return DateTime.fromMillisecondsSinceEpoch(parsed * 1000, isUtc: true)
            .toLocal();
      }
    }
    return null;
  }

  String? get _custIdFromAuthToken {
    if (_authToken == null || _authToken!.isEmpty) return null;
    final payload = _decodeJwtPayload(_authToken!);
    final custId = payload?['cust_id'];
    if (custId is String && custId.isNotEmpty) return custId;
    return custId?.toString();
  }

  Map<String, dynamic>? _decodeJwtPayload(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return null;
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final jsonMap = jsonDecode(decoded);
      return jsonMap is Map<String, dynamic> ? jsonMap : null;
    } catch (_) {
      return null;
    }
  }
}
