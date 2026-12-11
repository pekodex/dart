import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:pekodex/src/errors/pekodex_exception.dart';
import 'package:pekodex/src/http/rate_limiter.dart';
import 'package:pekodex/src/manifest/source_manifest.dart';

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
    this.sourceId,
    this.operation,
    this.language,
    this.isReadOnly = false,
    this.isTelemetry = false,
    this.cacheHint,
    this.cancelToken,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final Object? body;
  final PekodexBodyType bodyType;
  final bool strictJsonContentType;
  final bool preferHttp1;

  /// Semantic metadata populated by [PekodexSource] so clients can optimize
  /// caching, singleflight coalescing, and telemetry without URL heuristics.
  final String? sourceId;
  final String? operation;
  final String? language;
  final bool isReadOnly;
  final bool isTelemetry;
  final PekodexCacheHint? cacheHint;
  final PekodexCancelToken? cancelToken;

  /// Whether this request is safe to cache and coalesce across concurrent callers.
  bool get effectiveReadOnly {
    if (isTelemetry) return false;
    if (cacheHint?.readOnly != null) return cacheHint!.readOnly!;
    if (isReadOnly) return true;
    final m = method.trim().toUpperCase();
    return m.isEmpty || m == 'GET' || m == 'HEAD';
  }

  /// Returns a copy with overridden headers.
  PekodexHttpRequest copyWith({
    Uri? uri,
    Map<String, String>? headers,
    PekodexCancelToken? cancelToken,
  }) {
    return PekodexHttpRequest(
      method: method,
      uri: uri ?? this.uri,
      headers: headers ?? this.headers,
      body: body,
      bodyType: bodyType,
      strictJsonContentType: strictJsonContentType,
      preferHttp1: preferHttp1,
      sourceId: sourceId,
      operation: operation,
      language: language,
      isReadOnly: isReadOnly,
      isTelemetry: isTelemetry,
      cacheHint: cacheHint,
      cancelToken: cancelToken ?? this.cancelToken,
    );
  }

  /// Cross-language v1 deterministic cache key matching `spec/v1/client_contract.json`:
  /// `v1|<sourceId>|<operation>|<METHOD>|<normalizedUrl>|<bodyHash>`
  String canonicalCacheKey() {
    final src = (sourceId ?? '').trim().toLowerCase();
    final op = (operation ?? '').trim().toLowerCase();
    final m = method.trim().toUpperCase();
    final normUrl = _normalizeCanonicalUri(uri);
    final bodyHash = _canonicalBodyHash(body, bodyType);
    return 'v1|${src.isEmpty ? '_' : src}|${op.isEmpty ? '_' : op}|'
        '${m.isEmpty ? 'GET' : m}|$normUrl|$bodyHash';
  }

  static String _normalizeCanonicalUri(Uri raw) {
    final scheme = raw.scheme.toLowerCase();
    final host = raw.host.toLowerCase();
    if (!raw.hasQuery) {
      return raw.replace(scheme: scheme, host: host).toString();
    }
    final all = raw.queryParametersAll;
    final sortedKeys = all.keys.toList()..sort();
    final parts = <String>[];
    for (final k in sortedKeys) {
      final vals = List<String>.from(all[k] ?? const [])..sort();
      final encK = Uri.encodeQueryComponent(k);
      for (final v in vals) {
        parts.add('$encK=${Uri.encodeQueryComponent(v)}');
      }
    }
    final base = raw
        .replace(scheme: scheme, host: host, query: '')
        .toString()
        .replaceFirst(RegExp(r'\?$'), '');
    return parts.isEmpty ? base : '$base?${parts.join('&')}';
  }

  static String _canonicalBodyHash(Object? body, PekodexBodyType bodyType) {
    if (body == null || bodyType == PekodexBodyType.none) return '-';
    final String canonical;
    switch (bodyType) {
      case PekodexBodyType.none:
        return '-';
      case PekodexBodyType.form:
        if (body is Map) {
          final keys = body.keys.map((k) => k.toString()).toList()..sort();
          canonical = [
            for (final k in keys)
              '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(body[k]?.toString() ?? '')}',
          ].join('&');
        } else {
          canonical = body.toString();
        }
      case PekodexBodyType.text:
        canonical = body.toString();
      case PekodexBodyType.json:
        canonical = body is String ? body : jsonEncode(_sortJsonValue(body));
    }
    if (canonical.isEmpty) return '-';
    return _fnv1a32Hex(canonical);
  }

  static Object? _sortJsonValue(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return {
        for (final k in keys) k: _sortJsonValue(value[k]),
      };
    }
    if (value is List) {
      return [for (final item in value) _sortJsonValue(item)];
    }
    return value;
  }

  /// Platform-safe (VM + Web/JS) FNV-1a 32-bit hash formatted as 8 lowercase hex chars.
  static String _fnv1a32Hex(String input) {
    const mask32 = 0xffffffff;
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(input)) {
      hash ^= byte;
      // Multiply by 0x01000193 (1 + 2 + 16 + 128 + 256 + 16777216) using 32-bit safe ops.
      hash = (hash +
              ((hash << 1) & mask32) +
              ((hash << 4) & mask32) +
              ((hash << 7) & mask32) +
              ((hash << 8) & mask32) +
              ((hash << 24) & mask32)) &
          mask32;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }
}

enum PekodexBodyType { none, json, form, text }

/// Raw HTTP response consumed by the Pekodex engine.
class PekodexHttpResponse {
  const PekodexHttpResponse({
    required this.statusCode,
    required this.body,
    required this.headers,
    required this.finalUri,
    this.etag,
    this.lastModified,
    this.cacheControlMaxAge = 0,
    this.fromCache = false,
    this.notModified = false,
  });

  final int statusCode;
  final String body;
  final Map<String, String> headers;
  final Uri finalUri;
  final String? etag;
  final String? lastModified;
  final int cacheControlMaxAge;
  final bool fromCache;
  final bool notModified;

  PekodexHttpResponse copyWith({
    int? statusCode,
    String? body,
    Map<String, String>? headers,
    Uri? finalUri,
    String? etag,
    String? lastModified,
    int? cacheControlMaxAge,
    bool? fromCache,
    bool? notModified,
  }) {
    return PekodexHttpResponse(
      statusCode: statusCode ?? this.statusCode,
      body: body ?? this.body,
      headers: headers ?? this.headers,
      finalUri: finalUri ?? this.finalUri,
      etag: etag ?? this.etag,
      lastModified: lastModified ?? this.lastModified,
      cacheControlMaxAge: cacheControlMaxAge ?? this.cacheControlMaxAge,
      fromCache: fromCache ?? this.fromCache,
      notModified: notModified ?? this.notModified,
    );
  }
}

/// Metrics emitted for completed HTTP requests.
class PekodexRequestMetrics {
  const PekodexRequestMetrics({
    required this.method,
    required this.uri,
    required this.statusCode,
    required this.duration,
    required this.bodyBytes,
    required this.fromCache,
    this.sourceId,
    this.operation,
    this.error,
  });

  final String? sourceId;
  final String? operation;
  final String method;
  final Uri uri;
  final int statusCode;
  final Duration duration;
  final int bodyBytes;
  final bool fromCache;
  final Object? error;
}

/// Optional observer interface for request telemetry, rate-limit waits, WAF hits, and mirror failovers.
abstract class PekodexObserver {
  const PekodexObserver();

  void onRequestComplete(PekodexRequestMetrics metrics) {}
  void onRateLimitWait(String host, Duration wait) {}
  void onWafDetected(
    String? sourceId,
    String provider,
    Uri url,
    int statusCode,
  ) {}
  void onMirrorSwitch(
    String sourceId,
    String fromOrigin,
    String toOrigin,
    Object cause,
  ) {}
}

/// Pluggable HTTP transport interface so apps can supply Dio, custom cookies, or mocks.
abstract interface class PekodexHttpClient {
  Future<PekodexHttpResponse> send(PekodexHttpRequest request);
  void close();
}

/// Default `package:http`-backed client with rate limiting, Retry-After backoff,
/// strict Content-Type, 304 support, cancellation, and WAF detection.
class DefaultPekodexHttpClient implements PekodexHttpClient {
  DefaultPekodexHttpClient({
    http.Client? inner,
    this.timeout = const Duration(seconds: 20),
    this.defaultUserAgent =
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    PekodexRateLimiter? rateLimiter,
    this.observer,
  }) : _inner = inner ?? http.Client(),
       _ownsInner = inner == null,
       _rateLimiter = rateLimiter;

  final http.Client _inner;
  final bool _ownsInner;
  final Duration timeout;
  final String defaultUserAgent;
  final PekodexRateLimiter? _rateLimiter;
  final PekodexObserver? observer;

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    final sw = Stopwatch()..start();
    request.cancelToken?.throwIfCancelled();

    if (_rateLimiter != null && request.uri.host.isNotEmpty) {
      await _rateLimiter.acquire(
        request.uri.host,
        cancelToken: request.cancelToken,
      );
    }

    request.cancelToken?.throwIfCancelled();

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
      final sendFuture = _inner.send(req).timeout(timeout);
      if (request.cancelToken != null) {
        streamed = await Future.any<http.StreamedResponse>([
          sendFuture,
          request.cancelToken!.whenCancelled.then<http.StreamedResponse>(
            (_) => throw PekodexCancelledException(
              request.cancelToken!.reason ?? 'Request cancelled.',
            ),
          ),
        ]);
      } else {
        streamed = await sendFuture;
      }
    } on PekodexCancelledException {
      rethrow;
    } on Object catch (e) {
      _emitMetrics(request, 0, 0, false, sw.elapsed, error: e);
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

    if ((response.statusCode == 429 || response.statusCode == 503) &&
        _rateLimiter != null &&
        request.uri.host.isNotEmpty) {
      final delay = _parseRetryAfter(lowerHeaders['retry-after']);
      if (delay != null && delay > Duration.zero) {
        _rateLimiter.recordBackoff(request.uri.host, delay);
      }
    }

    final waf = detectWaf(response.statusCode, lowerHeaders, response.body);
    if (waf != null) {
      final finalUri = streamed.request?.url ?? request.uri;
      observer?.onWafDetected(
        request.sourceId,
        waf,
        finalUri,
        response.statusCode,
      );
      final err = PekodexWafException(
        'Request blocked by $waf challenge (HTTP ${response.statusCode})',
        url: finalUri,
        wafProvider: waf,
        statusCode: response.statusCode,
        responseBody: _snippet(response.body),
      );
      _emitMetrics(
        request,
        response.statusCode,
        response.bodyBytes.length,
        false,
        sw.elapsed,
        error: err,
      );
      throw err;
    }

    if (response.statusCode == 304) {
      final out = PekodexHttpResponse(
        statusCode: 304,
        body: '',
        headers: lowerHeaders,
        finalUri: streamed.request?.url ?? request.uri,
        etag: lowerHeaders['etag'],
        lastModified: lowerHeaders['last-modified'],
        cacheControlMaxAge: _parseCacheControlMaxAge(
          lowerHeaders['cache-control'],
        ),
        notModified: true,
      );
      _emitMetrics(request, 304, 0, true, sw.elapsed);
      return out;
    }

    if (response.statusCode < 200 || response.statusCode >= 400) {
      final err = PekodexHttpException(
        'Upstream returned HTTP ${response.statusCode}',
        url: request.uri,
        statusCode: response.statusCode,
        responseBody: _snippet(response.body),
      );
      _emitMetrics(
        request,
        response.statusCode,
        response.bodyBytes.length,
        false,
        sw.elapsed,
        error: err,
      );
      throw err;
    }

    final out = PekodexHttpResponse(
      statusCode: response.statusCode,
      body: response.body,
      headers: lowerHeaders,
      finalUri: streamed.request?.url ?? request.uri,
      etag: lowerHeaders['etag'],
      lastModified: lowerHeaders['last-modified'],
      cacheControlMaxAge: _parseCacheControlMaxAge(
        lowerHeaders['cache-control'],
      ),
    );
    _emitMetrics(
      request,
      response.statusCode,
      response.bodyBytes.length,
      false,
      sw.elapsed,
    );
    return out;
  }

  void _emitMetrics(
    PekodexHttpRequest request,
    int statusCode,
    int bodyBytes,
    bool fromCache,
    Duration duration, {
    Object? error,
  }) {
    observer?.onRequestComplete(
      PekodexRequestMetrics(
        sourceId: request.sourceId,
        operation: request.operation,
        method: request.method,
        uri: request.uri,
        statusCode: statusCode,
        duration: duration,
        bodyBytes: bodyBytes,
        fromCache: fromCache,
        error: error,
      ),
    );
  }

  static Duration? _parseRetryAfter(String? raw) {
    final s = raw?.trim() ?? '';
    if (s.isEmpty) return null;
    final secs = int.tryParse(s);
    if (secs != null && secs > 0) return Duration(seconds: secs);
    return null;
  }

  static int _parseCacheControlMaxAge(String? raw) {
    if (raw == null || raw.isEmpty) return 0;
    for (final part in raw.split(',')) {
      final p = part.trim().toLowerCase();
      if (p.startsWith('max-age=')) {
        final secs = int.tryParse(p.substring(8));
        if (secs != null && secs > 0) return secs;
      }
    }
    return 0;
  }

  /// Detects Cloudflare, DDoS-Guard, and Sucuri challenge responses within the
  /// first 8192 characters of [body].
  static String? detectWaf(
    int statusCode,
    Map<String, String> lowerHeaders,
    String body,
  ) {
    final server = (lowerHeaders['server'] ?? '').toLowerCase();
    final cfMitigated = (lowerHeaders['cf-mitigated'] ?? '').toLowerCase();
    final prefix = body.length > 8192 ? body.substring(0, 8192) : body;
    final sample = prefix.toLowerCase();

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
