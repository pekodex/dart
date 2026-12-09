import 'dart:async';

/// Simple per-host interval rate limiter to prevent upstream IP bans.
class PekodexRateLimiter {
  PekodexRateLimiter({required this.requestsPerSecond})
    : _minInterval = requestsPerSecond > 0
          ? Duration(microseconds: (1000000 / requestsPerSecond).round())
          : Duration.zero;

  final double requestsPerSecond;
  final Duration _minInterval;
  final Map<String, DateTime> _nextAllowed = {};

  /// Waits until a request to [host] is permitted under [requestsPerSecond].
  Future<void> acquire(String host) async {
    if (_minInterval <= Duration.zero) return;

    final now = DateTime.now();
    final scheduled = _nextAllowed[host];
    if (scheduled == null || !scheduled.isAfter(now)) {
      _nextAllowed[host] = now.add(_minInterval);
      return;
    }

    final wait = scheduled.difference(now);
    _nextAllowed[host] = scheduled.add(_minInterval);
    await Future<void>.delayed(wait);
  }
}
