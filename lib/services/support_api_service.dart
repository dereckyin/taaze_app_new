import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';
import '../models/support.dart';
import 'auth_session.dart';

class SupportApiException implements Exception {
  final String message;
  final int? statusCode;

  const SupportApiException(this.message, {this.statusCode});

  bool get isAuthError => statusCode == 401;

  @override
  String toString() => message;
}

class SupportApiService {
  static String get baseUrl => ApiConfig.baseUrl;
  static const Duration timeout = Duration(seconds: 20);
  static const Duration uploadTimeout = Duration(seconds: 60);

  static Map<String, String> _headers(String authToken) => {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'Authorization': 'Bearer $authToken',
      };

  static Future<http.Response> _get(String token, Uri uri) =>
      AuthSession.send(token, (t) => http.get(uri, headers: _headers(t)).timeout(timeout));

  static Future<http.Response> _post(String token, Uri uri, {String? body}) =>
      AuthSession.send(token, (t) => http.post(uri, headers: _headers(t), body: body).timeout(timeout));

  static SupportApiException _error(http.Response res, String fallback) {
    final code = res.statusCode;
    var message = fallback;
    if (code == 401) {
      message = AuthSession.handler == null || AuthSession.handler!.hasSession
          ? '暫時無法驗證登入狀態，請稍後再試'
          : '登入已過期，請重新登入';
    } else if (code == 429) {
      message = '操作太頻繁，請稍後再試';
    } else if (code >= 500) {
      message = '客服服務暫時無法使用，請稍後再試';
    } else if (code == 400 || code == 404) {
      try {
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        final detail = data is Map ? data['detail'] : null;
        if (detail is String && detail.isNotEmpty) message = detail;
      } catch (_) {}
    }
    return SupportApiException(message, statusCode: code);
  }

  /// attachment_url may be `/api/v1/support/media/...` while baseUrl already ends with `/api/v1`.
  static String resolveMediaUrl(String attachmentUrl) {
    final path = attachmentUrl.trim();
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    final origin = baseUrl.replaceFirst(RegExp(r'/api/v1/?$'), '');
    if (path.startsWith('/')) return '$origin$path';
    return '$baseUrl/$path';
  }

  static Future<List<SupportConversation>> listConversations({
    required String authToken,
  }) async {
    final uri = Uri.parse('$baseUrl/support/conversations');
    final res = await _get(authToken, uri);
    if (res.statusCode != 200) {
      throw _error(res, '無法載入客服對話，請稍後再試');
    }
    final data = jsonDecode(res.body);
    if (data is! List) return [];
    return data
        .whereType<Map>()
        .map((e) => SupportConversation.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  static Future<SupportConversation> createConversation({
    required String authToken,
    required String body,
    String? subject,
    String? category,
    bool handoff = false,
  }) async {
    final uri = Uri.parse('$baseUrl/support/conversations');
    final res = await _post(
      authToken,
      uri,
          body: jsonEncode({
            'body': body,
            if (subject != null && subject.isNotEmpty) 'subject': subject,
            if (category != null && category.isNotEmpty) 'category': category,
            if (handoff) 'handoff': true,
          }),
    );
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw _error(res, '建立對話失敗，請稍後再試');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return SupportConversation.fromJson(data);
  }

  static Future<List<SupportMessage>> listMessages({
    required String authToken,
    required int convId,
    int? afterId,
    String? since,
    int limit = 100,
  }) async {
    final params = <String, String>{
      'limit': '$limit',
      if (afterId != null) 'after_id': '$afterId',
      if (since != null && since.isNotEmpty) 'since': since,
    };
    final uri = Uri.parse('$baseUrl/support/conversations/$convId/messages')
        .replace(queryParameters: params);
    final res = await _get(authToken, uri);
    if (res.statusCode != 200) {
      throw _error(res, '無法載入訊息，請稍後再試');
    }
    final data = jsonDecode(res.body);
    if (data is! List) return [];
    return data
        .whereType<Map>()
        .map((e) => SupportMessage.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  static Future<SupportMessage> sendMessage({
    required String authToken,
    required int convId,
    required String body,
    String? attachmentUrl,
  }) async {
    final uri = Uri.parse('$baseUrl/support/conversations/$convId/messages');
    final res = await _post(
      authToken,
      uri,
          body: jsonEncode({
            'body': body,
            if (attachmentUrl != null && attachmentUrl.isNotEmpty)
              'attachment_url': attachmentUrl,
          }),
    );
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw _error(res, '送出失敗，請稍後再試');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return SupportMessage.fromJson(data);
  }

  static Future<SupportMessage> uploadImageMessage({
    required String authToken,
    required int convId,
    required String filePath,
    required String filename,
    String contentType = 'image/jpeg',
  }) async {
    final uri = Uri.parse('$baseUrl/support/conversations/$convId/images');
    final res = await AuthSession.send(authToken, (t) async {
      final req = http.MultipartRequest('POST', uri);
      req.headers['Authorization'] = 'Bearer $t';
      req.headers['Accept'] = 'application/json';
      // contentType kept for API compatibility; server also sniffs by filename.
      req.fields['content_type'] = contentType;
      req.files.add(
        await http.MultipartFile.fromPath(
          'file',
          filePath,
          filename: filename,
        ),
      );
      final streamed = await req.send().timeout(uploadTimeout);
      return http.Response.fromStream(streamed);
    });
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw _error(res, '圖片上傳失敗，請稍後再試');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return SupportMessage.fromJson(data);
  }

  static Future<Uint8List> fetchMediaBytes({
    required String authToken,
    required String attachmentUrl,
  }) async {
    final uri = Uri.parse(resolveMediaUrl(attachmentUrl));
    final res = await AuthSession.send(
      authToken,
      (t) => http.get(uri, headers: {'Authorization': 'Bearer $t', 'Accept': '*/*'}).timeout(timeout),
    );
    if (res.statusCode != 200) {
      throw _error(res, '無法載入圖片');
    }
    return res.bodyBytes;
  }

  static Future<SupportConversation> closeConversation({
    required String authToken,
    required int convId,
  }) async {
    final uri = Uri.parse('$baseUrl/support/conversations/$convId/close');
    final res = await _post(authToken, uri);
    if (res.statusCode != 200) {
      throw _error(res, '無法結束對話，請稍後再試');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return SupportConversation.fromJson(data);
  }

  static Future<void> markRead({
    required String authToken,
    required int convId,
  }) async {
    final uri = Uri.parse('$baseUrl/support/conversations/$convId/read');
    final res = await _post(authToken, uri);
    if (res.statusCode != 204 && res.statusCode != 200) {
      throw _error(res, '無法更新已讀狀態');
    }
  }

  static Future<int> unreadCount({required String authToken}) async {
    final uri = Uri.parse('$baseUrl/support/unread-count');
    final res = await _get(authToken, uri);
    if (res.statusCode != 200) {
      throw _error(res, '無法取得未讀訊息數');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final raw = data['unread_count'] ?? data['unreadCount'] ?? 0;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw.toString()) ?? 0;
  }
}
