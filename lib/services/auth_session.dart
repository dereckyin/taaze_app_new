import 'package:http/http.dart' as http;

/// Outcome of recovering from a 401.
class AuthRecovery {
  /// A fresh token to retry with.
  final String? token;

  /// True when the session has ended and the member must log in again.
  final bool expired;

  const AuthRecovery.recovered(String this.token) : expired = false;
  const AuthRecovery.expired()
      : token = null,
        expired = true;
  const AuthRecovery.unavailable()
      : token = null,
        expired = false;
}

abstract class AuthSessionHandler {
  bool get hasSession;

  /// Latest token for the same member, or [token] when unknown.
  String currentToken(String token);

  /// Called after the API rejected [rejectedToken] with 401.
  Future<AuthRecovery> recover(String rejectedToken);
}

/// Lets static API services renew an expired token without knowing the provider.
class AuthSession {
  static AuthSessionHandler? handler;

  static String currentToken(String token) =>
      handler?.currentToken(token) ?? token;

  static Future<AuthRecovery> recover(String rejectedToken) async =>
      await handler?.recover(rejectedToken) ??
      const AuthRecovery.unavailable();

  /// Sends an authenticated request, renewing the token and retrying once on 401.
  static Future<http.Response> send(
    String token,
    Future<http.Response> Function(String token) request,
  ) async {
    final used = currentToken(token);
    final response = await request(used);
    if (response.statusCode != 401) return response;
    final fresh = (await recover(used)).token;
    if (fresh == null) return response;
    return request(fresh);
  }
}
