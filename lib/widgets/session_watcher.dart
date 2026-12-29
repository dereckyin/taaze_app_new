import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import '../providers/notification_provider.dart';
import '../providers/support_provider.dart';
import '../screens/login_screen.dart';

/// 開啟登入頁，成功後回到原畫面並回傳新的 token。
Future<String?> promptRelogin(BuildContext context) async {
  final auth = context.read<AuthProvider>();
  ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  await Navigator.of(context).push(
    MaterialPageRoute(builder: (_) => const LoginScreen(popOnSuccess: true)),
  );
  final token = auth.authToken;
  return token == null || token.isEmpty ? null : token;
}

/// 回到前景時續期登入，並在登入過期時提示重新登入。
class SessionWatcher extends StatefulWidget {
  final Widget child;

  const SessionWatcher({super.key, required this.child});

  @override
  State<SessionWatcher> createState() => _SessionWatcherState();
}

class _SessionWatcherState extends State<SessionWatcher>
    with WidgetsBindingObserver {
  late final AuthProvider _auth;
  String? _lastToken;

  @override
  void initState() {
    super.initState();
    _auth = context.read<AuthProvider>();
    _lastToken = _auth.authToken;
    _auth.addListener(_onAuthChanged);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onAuthChanged());
  }

  @override
  void dispose() {
    _auth.removeListener(_onAuthChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _auth.maintainSession();
    }
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final notifications = context.read<NotificationProvider>();
    final token = _auth.authToken;
    final signedIn = _lastToken == null && token != null;
    _lastToken = token;

    if (signedIn) {
      notifications.refresh(authToken: token);
      context.read<SupportProvider>().refreshUnreadCount(token);
      return;
    }
    if (token != null) {
      notifications.setAuthToken(token);
      return;
    }
    if (!_auth.takeExpiryNotice()) return;

    context.read<SupportProvider>().clearSession();
    notifications.clearSession();
    // 讓呼叫端先顯示自己的提示，再以可重新登入的提示取代。
    Future.delayed(const Duration(milliseconds: 300), _showExpiryNotice);
  }

  void _showExpiryNotice() {
    if (!mounted || !_auth.sessionExpired) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: const Text('登入已過期，請重新登入'),
          duration: const Duration(seconds: 8),
          persist: false,
          action: SnackBarAction(
            label: '重新登入',
            onPressed: () {
              if (mounted) promptRelogin(context);
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 需要登入才能使用的區塊所顯示的提示。
class LoginRequiredView extends StatelessWidget {
  final String message;
  final VoidCallback onLogin;

  const LoginRequiredView({
    super.key,
    required this.message,
    required this.onLogin,
  });

  @override
  Widget build(BuildContext context) {
    final expired = context.watch<AuthProvider>().sessionExpired;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 40, color: Colors.grey[400]),
            const SizedBox(height: 12),
            Text(
              expired ? '登入已過期，請重新登入' : message,
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey[700]),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onLogin,
              child: Text(expired ? '重新登入' : '立即登入'),
            ),
          ],
        ),
      ),
    );
  }
}
