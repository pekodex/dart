import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:pekodex/src/errors/pekodex_exception.dart';
import 'package:pekodex/src/http/rate_limiter.dart';

/// Outgoing HTTP request produced by the Pekodex engine.
class PekodexHttpRequest {
  const PekodexHttpRequest({
    required this.method,
    required this.uri,
    this.headers = const {},
    this.body,
    this.bodyType = PekodexBodyType.none,
    this.strictJsonContentType = false,
    this.preferHttp1 = false,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Object? body;
  final PekodexBodyType bodyType;
  final bool strictJsonContentType;
  final bool preferHttp1;
}

enum PekodexBodyType { none, json, form, text }

/// Raw HTTP response consumed by the Pekodex engine.
class PekodexHttpResponse {
  const PekodexHttpResponse({
    required this.statusCode,
    required this.body,
    required this.headers,
    required this.finalUri,
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;
  final Uri finalUri;
}

/// Pluggable HTTP transport interface so apps can supply Dio, custom cookies, or mocks.
abstract interface class PekodexHttpClient {
  Future<PekodexHttpResponse> send(PekodexHttpRequest request);
  void close();
}

/// Default `package:http`-backed client with rate limiting, strict Content-Type, and WAF detection.
class DefaultPekodexHttpClient implements PekodexHttpClient {
  DefaultPekodexHttpClient({
    http.Client? inner,
    this.timeout = const Duration(seconds: 20),
    this.defaultUserAgent =
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    PekodexRateLimiter? rateLimiter,
  }) : _inner = inner ?? http.Client(),
       _ownsInner = inner == null,
       _rateLimiter = rateLimiter;

  final http.Client _inner;
  final bool _ownsInner;
  final Duration timeout;
  final String defaultUserAgent;
  final PekodexRateLimiter? _rateLimiter;

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    if (_rateLimiter != null && request.uri.host.isNotEmpty) {
      await _rateLimiter.acquire(request.uri.host);
    }

    final req = http.Request(request.method.toUpperCase(), request.uri);
    final headers = <String, String>{
      'User-Agent': defaultUserAgent,
      ...request.headers,
    };

    switch (request.bodyType) {
      case PekodexBodyType.none:
        break;
      case PekodexBodyType.json:
        final encoded = request.body is String
            ? request.body as String
            : jsonEncode(request.body);
        if (request.strictJsonContentType) {
          // Using bodyBytes prevents `package:http` from appending `; charset=utf-8`.
          req.bodyBytes = utf8.encode(encoded);
          headers['Content-Type'] = 'application/json';
        } else {
          req.body = encoded;
          headers.putIfAbsent(
            'Content-Type',
            () => 'application/json; charset=utf-8',
          );
        }
      case PekodexBodyType.form:
        if (request.body is Map) {
          final fields = <String, String>{};
          for (final entry in (request.body as Map).entries) {
            if (entry.value != null) {
              fields[entry.key.toString()] = entry.value.toString();
            }
          }
          req.bodyFields = fields;
        } else if (request.body != null) {
          req.body = request.body.toString();
          headers.putIfAbsent(
            'Content-Type',
            () => 'application/x-www-form-urlencoded',
          );
        }
      case PekodexBodyType.text:
        if (request.body != null) {
          req.body = request.body.toString();
        }
    }

    req.headers.addAll(headers);

    final http.StreamedResponse streamed;
    try {
      streamed = await _inner.send(req).timeout(timeout);
    } on Object catch (e) {
      throw PekodexHttpException(
        'HTTP request failed: $e',
        url: request.uri,
        cause: e,
      );
    }

    final response = await http.Response.fromStream(streamed);
    final lowerHeaders = <String, String>{
      for (final entry in response.headers.entries)
        entry.key.toLowerCase(): entry.value,
    };

    final waf = detectWaf(response.statusCode, lowerHeaders, response.body);
    if (waf != null) {
      throw PekodexWafException(
        'Request blocked by $waf challenge (HTTP ${response.statusCode})',
        url: request.uri,
        wafProvider: waf,
        statusCode: response.statusCode,
        responseBody: _snippet(response.body),
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 400) {
      throw PekodexHttpException(
        'Upstream returned HTTP ${response.statusCode}',
        url: request.uri,
        statusCode: response.statusCode,
        responseBody: _snippet(response.body),
      );
    }

    return PekodexHttpResponse(
      statusCode: response.statusCode,
      body: response.body,
      headers: lowerHeaders,
      finalUri: streamed.request?.url ?? request.uri,
    );
  }

  /// Detects Cloudflare, DDoS-Guard, and Sucuri challenge responses.
  static String? detectWaf(
    int statusCode,
    Map<String, String> lowerHeaders,
    String body,
  ) {
    final server = (lowerHeaders['server'] ?? '').toLowerCase();
    final cfMitigated = (lowerHeaders['cf-mitigated'] ?? '').toLowerCase();
    final sample = body.length > 8192
        ? body.substring(0, 8192).toLowerCase()
        : body.toLowerCase();

    if (cfMitigated == 'challenge' ||
        sample.contains('just a moment...') ||
        sample.contains('cf-browser-verification') ||
        sample.contains('challenges.cloudflare.com') ||
        (server.contains('cloudflare') &&
            (statusCode == 403 || statusCode == 503 || statusCode == 429))) {
      return 'cloudflare';
    }
    if ((server.contains('ddos-guard') || sample.contains('ddos-guard')) &&
        (statusCode == 403 || statusCode == 503)) {
      return 'ddos-guard';
    }
    if ((server.contains('sucuri') ||
            sample.contains('sucuri website firewall')) &&
        statusCode == 403) {
      return 'sucuri';
    }
    return null;
  }

  static String _snippet(String body) =>
      body.length > 500 ? '${body.substring(0, 500)}...' : body;

  @override
  void close() {
    if (_ownsInner) _inner.close();
  }
}
