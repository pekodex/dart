import 'dart:async';

import 'package:pekodex/src/errors/pekodex_exception.dart';

/// Lightweight cancellation token that aborts pending waits or requests.
class PekodexCancelToken {
  bool _isCancelled = false;
  String? _reason;
  final Completer<void> _cancelled = Completer<void>();

  bool get isCancelled => _isCancelled;
  String? get reason => _reason;
  Future<void> get whenCancelled => _cancelled.future;

  void cancel([String? reason]) {
    if (_isCancelled) return;
    _isCancelled = true;
    _reason = reason;
    if (!_cancelled.isCompleted) {
      _cancelled.complete();
    }
  }

  void throwIfCancelled() {
    if (_isCancelled) {
      throw PekodexCancelledException(_reason ?? 'Request cancelled.');
    }
  }
}

/// Simple per-host interval rate limiter with Retry-After backoff and cancellation.
class PekodexRateLimiter {
  PekodexRateLimiter({
    required this.requestsPerSecond,
    this.onWait,
  }) : _minInterval = requestsPerSecond > 0
           ? Duration(microseconds: (1000000 / requestsPerSecond).round())
           : Duration.zero;

  final double requestsPerSecond;
  final void Function(String host, Duration wait)? onWait;
  final Duration _minInterval;
  final Map<String, DateTime> _nextAllowed = {};
  final Map<String, DateTime> _backoffUntil = {};

  /// Records a server-requested backoff delay (e.g. from `Retry-After` on 429/503).
  void recordBackoff(String host, Duration delay) {
    if (host.isEmpty || delay <= Duration.zero) return;
    final until = DateTime.now().add(delay);
    final current = _backoffUntil[host];
    if (current == null || until.isAfter(current)) {
      _backoffUntil[host] = until;
    }
  }

  /// Waits until a request to [host] is permitted under [requestsPerSecond] and any backoff.
  Future<void> acquire(String host, {PekodexCancelToken? cancelToken}) async {
    cancelToken?.throwIfCancelled();
    if (_minInterval <= Duration.zero && !_backoffUntil.containsKey(host)) {
      return;
    }

    final now = DateTime.now();
    var target = now;
    final scheduled = _nextAllowed[host];
    if (_minInterval > Duration.zero &&
        scheduled != null &&
        scheduled.isAfter(target)) {
      target = scheduled;
    }
    final backoff = _backoffUntil[host];
    if (backoff != null) {
      if (backoff.isAfter(target)) {
        target = backoff;
      } else if (!backoff.isAfter(now)) {
        _backoffUntil.remove(host);
      }
    }

    if (_minInterval > Duration.zero) {
      _nextAllowed[host] = target.add(_minInterval);
    }

    final wait = target.difference(now);
    if (wait <= Duration.zero) return;

    onWait?.call(host, wait);

    if (cancelToken == null) {
      await Future<void>.delayed(wait);
      return;
    }

    final completer = Completer<void>();
    final timer = Timer(wait, () {
      if (!completer.isCompleted) completer.complete();
    });
    unawaited(
      cancelToken.whenCancelled.then((_) {
        if (!completer.isCompleted) {
          timer.cancel();
          completer.completeError(
            PekodexCancelledException(
              cancelToken.reason ?? 'Rate limit wait cancelled.',
            ),
          );
        }
      }),
    );
    await completer.future;
  }
}
