import 'dart:async';

import 'package:pekodex/src/http/pekodex_http_client.dart';

/// Wraps a [PekodexHttpClient] and coalesces concurrent identical read-only
/// requests using [PekodexHttpRequest.canonicalCacheKey].
class SingleflightPekodexHttpClient implements PekodexHttpClient {
  SingleflightPekodexHttpClient(this._inner);

  final PekodexHttpClient _inner;
  final Map<String, Future<PekodexHttpResponse>> _inflight = {};

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) {
    if (!request.effectiveReadOnly) {
      return _inner.send(request);
    }

    final key = request.canonicalCacheKey();
    final existing = _inflight[key];
    if (existing != null) {
      return existing;
    }

    final future = _inner.send(request).whenComplete(() {
      _inflight.remove(key);
    });
    _inflight[key] = future;
    return future;
  }

  @override
  void close() => _inner.close();
}

/// Cached HTTP response entry stored by [PekodexCacheStore].
class PekodexCachedEntry {
  const PekodexCachedEntry({
    required this.response,
    required this.expiresAt,
    required this.staleUntil,
  });

  final PekodexHttpResponse response;
  final DateTime expiresAt;
  final DateTime staleUntil;
}

/// Pluggable cache store interface for [CachingPekodexHttpClient].
abstract interface class PekodexCacheStore {
  FutureOr<PekodexCachedEntry?> get(String key);
  FutureOr<void> set(String key, PekodexCachedEntry entry);
}

/// Simple in-memory [PekodexCacheStore] implementation.
class MemoryPekodexCacheStore implements PekodexCacheStore {
  final Map<String, PekodexCachedEntry> _entries = {};

  @override
  PekodexCachedEntry? get(String key) => _entries[key];

  @override
  void set(String key, PekodexCachedEntry entry) {
    _entries[key] = entry;
  }
}

/// Wraps a [PekodexHttpClient] with [PekodexCacheHint]-aware caching,
/// conditional `If-None-Match` / `If-Modified-Since` 304 revalidation,
/// and stale-on-error fallback.
class CachingPekodexHttpClient implements PekodexHttpClient {
  CachingPekodexHttpClient(
    this._inner, {
    PekodexCacheStore? store,
    this.defaultTtl = const Duration(minutes: 5),
    DateTime Function()? now,
  }) : _store = store ?? MemoryPekodexCacheStore(),
       _now = now ?? DateTime.now;

  final PekodexHttpClient _inner;
  final PekodexCacheStore _store;
  final Duration defaultTtl;
  final DateTime Function() _now;

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    if (!request.effectiveReadOnly) {
      return _inner.send(request);
    }

    final now = _now();
    final key = request.canonicalCacheKey();
    final cached = await _store.get(key);

    PekodexCachedEntry? stale;
    if (cached != null) {
      if (now.isBefore(cached.expiresAt)) {
        return cached.response.copyWith(fromCache: true);
      }
      if (now.isBefore(cached.staleUntil)) {
        stale = cached;
      }
    }

    var outbound = request;
    if (stale != null) {
      final etag = stale.response.etag;
      final lastMod = stale.response.lastModified;
      if ((etag != null && etag.isNotEmpty) ||
          (lastMod != null && lastMod.isNotEmpty)) {
        outbound = request.copyWith(
          headers: {
            ...request.headers,
            if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
            if (lastMod != null && lastMod.isNotEmpty)
              'If-Modified-Since': lastMod,
          },
        );
      }
    }

    final PekodexHttpResponse response;
    try {
      response = await _inner.send(outbound);
    } on Object {
      if (stale != null) {
        return stale.response.copyWith(fromCache: true);
      }
      rethrow;
    }

    final (ttl, swr) = _resolveTtls(request, response);
    if ((response.statusCode == 304 || response.notModified) && stale != null) {
      final reused = stale.response.copyWith(
        etag: response.etag ?? stale.response.etag,
        lastModified: response.lastModified ?? stale.response.lastModified,
        fromCache: true,
        notModified: true,
      );
      await _storeEntry(key, reused, now, ttl, swr);
      return reused;
    }

    if (response.statusCode >= 200 &&
        response.statusCode < 300 &&
        ttl > Duration.zero) {
      await _storeEntry(key, response, now, ttl, swr);
    }
    return response;
  }

  (Duration, Duration) _resolveTtls(
    PekodexHttpRequest request,
    PekodexHttpResponse response,
  ) {
    var ttl = defaultTtl;
    var swr = Duration.zero;
    final hint = request.cacheHint;
    if (hint != null) {
      if (hint.ttlSeconds != null && hint.ttlSeconds! > 0) {
        ttl = Duration(seconds: hint.ttlSeconds!);
      }
      if (hint.staleWhileRevalidateSeconds != null &&
          hint.staleWhileRevalidateSeconds! > 0) {
        swr = Duration(seconds: hint.staleWhileRevalidateSeconds!);
      }
    }
    if (response.cacheControlMaxAge > 0) {
      final headerTtl = Duration(seconds: response.cacheControlMaxAge);
      if (hint?.ttlSeconds == null ||
          hint!.ttlSeconds! <= 0 ||
          headerTtl < ttl) {
        ttl = headerTtl;
      }
    }
    return (ttl, swr);
  }

  Future<void> _storeEntry(
    String key,
    PekodexHttpResponse response,
    DateTime now,
    Duration ttl,
    Duration swr,
  ) async {
    final expiresAt = now.add(ttl);
    final staleUntil = expiresAt.add(swr > Duration.zero ? swr : ttl);
    await _store.set(
      key,
      PekodexCachedEntry(
        response: response,
        expiresAt: expiresAt,
        staleUntil: staleUntil,
      ),
    );
  }

  @override
  void close() => _inner.close();
}
