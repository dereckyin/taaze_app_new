import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:my_app/config/api_config.dart';
import 'package:my_app/providers/auth_provider.dart';
import 'package:my_app/providers/notification_provider.dart';
import 'package:my_app/providers/support_provider.dart';
import 'package:my_app/screens/support_conversations_screen.dart';
import 'package:my_app/services/support_api_service.dart';
import 'package:my_app/widgets/session_watcher.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

var _seq = 0;

String jwt(Duration life, {String sub = '1001'}) {
  String enc(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  final exp = DateTime.now().add(life).millisecondsSinceEpoch ~/ 1000;
  return '${enc({'alg': 'HS256'})}.${enc({'sub': sub, 'exp': exp, 'jti': '${_seq++}'})}.sig';
}

void storeSession({
  required String access,
  String? refresh,
  DateTime? renewedAt,
}) {
  SharedPreferences.setMockInitialValues({
    'auth_api_base_url': ApiConfig.baseUrl,
    'auth_token': access,
    if (refresh != null) 'refresh_token': refresh,
    if (renewedAt != null) 'auth_renewed_at': renewedAt.millisecondsSinceEpoch,
    'user_data': jsonEncode({'id': '1001', 'email': 'a@b.c', 'name': 'A'}),
  });
}

class FakeApi {
  int refreshStatus = 200;
  int refreshCalls = 0;
  final Set<String> rejected = {};
  final newAccess = jwt(const Duration(days: 30));
  final newRefresh = jwt(const Duration(days: 90));

  late final client = MockClient((req) async {
    if (req.url.path.endsWith('/auth/refresh')) {
      refreshCalls++;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      if (refreshStatus != 200) {
        return http.Response('{"detail":"no"}', refreshStatus);
      }
      return http.Response(
        jsonEncode({
          'access_token': newAccess,
          'token_type': 'bearer',
          'refresh_token': newRefresh,
        }),
        200,
      );
    }
    final bearer = req.headers['Authorization']?.replaceFirst('Bearer ', '');
    if (rejected.contains(bearer)) {
      return http.Response('{"detail":"invalid"}', 401);
    }
    if (req.url.path.endsWith('/unread-count')) {
      return http.Response('{"unread_count":3}', 200);
    }
    return http.Response('[]', 200);
  });

  Future<T> run<T>(Future<T> Function() body) =>
      http.runWithClient(body, () => client);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const valid = Duration(days: 10);
  const expired = Duration(days: -1);
  late FakeApi api;
  late AuthProvider auth;

  setUp(() {
    api = FakeApi();
    auth = AuthProvider();
  });
  tearDown(() => auth.dispose());

  test('expired access token is renewed and stored', () async {
    storeSession(access: jwt(expired), refresh: jwt(valid));
    await api.run(auth.initializeAuth);
    expect(auth.authToken, api.newAccess);
    expect(auth.isAuthenticated, isTrue);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('refresh_token'), api.newRefresh);
  });

  test('active session is renewed in the background once a day', () async {
    storeSession(access: jwt(valid), refresh: jwt(valid));
    await api.run(() async {
      await auth.initializeAuth();
      await auth.maintainSession();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await auth.maintainSession();
    });
    expect(api.refreshCalls, 1);
    expect(auth.authToken, api.newAccess);
  });

  test('dead session is cleared at startup', () async {
    api.refreshStatus = 401;
    storeSession(access: jwt(expired), refresh: jwt(expired));
    await api.run(auth.initializeAuth);
    expect(auth.isAuthenticated, isFalse);
    expect(auth.sessionExpired, isTrue);
    expect(await auth.tokenForApi(), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('auth_token'), isNull);
  });

  test('valid access token survives a rejected refresh', () async {
    api.refreshStatus = 401;
    final access = jwt(valid);
    storeSession(access: access, refresh: jwt(valid));
    await api.run(() async {
      await auth.initializeAuth();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(await auth.tokenForApi(), access);
    });
    expect(api.refreshCalls, 1);
    expect(auth.isAuthenticated, isTrue);
  });

  test('server outage keeps the session', () async {
    api.refreshStatus = 503;
    final access = jwt(expired);
    storeSession(access: access, refresh: jwt(valid));
    await api.run(auth.initializeAuth);
    expect(auth.isAuthenticated, isTrue);
    expect(auth.authToken, access);
  });

  test('concurrent 401s share one refresh and retry', () async {
    final access = jwt(valid);
    api.rejected.add(access);
    storeSession(access: access, refresh: jwt(valid), renewedAt: DateTime.now());
    await api.run(() async {
      await auth.initializeAuth();
      final counts = await Future.wait([
        SupportApiService.unreadCount(authToken: access),
        SupportApiService.unreadCount(authToken: access),
      ]);
      expect(counts, [3, 3]);
    });
    expect(api.refreshCalls, 1);
  });

  test('another member token is never swapped', () async {
    storeSession(access: jwt(valid), renewedAt: DateTime.now());
    await api.run(auth.initializeAuth);
    final other = jwt(valid, sub: '2002');
    expect(auth.currentToken(other), other);
    expect((await auth.recover(other)).expired, isFalse);
    expect(auth.isAuthenticated, isTrue);
  });

  testWidgets('unrecoverable 401 shows a re-login prompt', (tester) async {
    final access = jwt(valid);
    api.rejected.add(access);
    storeSession(access: access, renewedAt: DateTime.now());
    await api.run(() async {
      await auth.initializeAuth();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: auth),
            ChangeNotifierProvider(create: (_) => SupportProvider()),
            ChangeNotifierProvider(create: (_) => NotificationProvider()),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SessionWatcher(
                child: SupportConversationsScreen(embedded: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    });
    expect(auth.isAuthenticated, isFalse);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.byType(LoginRequiredView), findsOneWidget);
    expect(find.text('重新登入'), findsNWidgets(2));
    expect(find.textContaining('401'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
