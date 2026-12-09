import 'dart:convert';

/// Pure, deterministic transformation pipeline applied to extracted values.
final class PekodexTransforms {
  const PekodexTransforms._();

  static Object? applyAll(
    Object? value,
    List<Map<String, dynamic>> transforms, {
    String? baseUrl,
  }) {
    var current = value;
    for (final step in transforms) {
      current = apply(current, step, baseUrl: baseUrl);
    }
    return current;
  }

  static Object? apply(
    Object? value,
    Map<String, dynamic> step, {
    String? baseUrl,
  }) {
    final op = step['op']?.toString() ?? '';
    switch (op) {
      case 'trim':
        return _mapStringOrList(value, (s) => s.trim());

      case 'replace':
        final from = step['from']?.toString() ?? '';
        final to = step['to']?.toString() ?? '';
        return _mapStringOrList(value, (s) => s.replaceAll(from, to));

      case 'regexReplace':
        final pattern = step['pattern']?.toString() ?? '';
        final to = step['to']?.toString() ?? '';
        final re = RegExp(
          pattern,
          caseSensitive: step['caseSensitive'] != false,
        );
        return _mapStringOrList(value, (s) => s.replaceAll(re, to));

      case 'regexExtract':
        final pattern = step['pattern']?.toString() ?? '';
        final group = (step['group'] as num?)?.toInt() ?? 1;
        final re = RegExp(
          pattern,
          caseSensitive: step['caseSensitive'] != false,
        );
        return _mapStringOrList(value, (s) {
          final m = re.firstMatch(s);
          if (m == null) return '';
          if (group <= m.groupCount) return m.group(group) ?? '';
          return m.group(0) ?? '';
        });

      case 'prefix':
        final prefix = step['prefix']?.toString() ?? '';
        return _mapStringOrList(value, (s) => s.isEmpty ? s : '$prefix$s');

      case 'prefixIfNotStartsWith':
        final prefix = step['prefix']?.toString() ?? '';
        final check = step['check']?.toString() ?? prefix;
        return _mapStringOrList(value, (s) {
          if (s.isEmpty) return s;
          return s.startsWith(check) ? s : '$prefix$s';
        });

      case 'suffix':
        final suffix = step['suffix']?.toString() ?? '';
        return _mapStringOrList(value, (s) => s.isEmpty ? s : '$s$suffix');

      case 'lowercase':
        return _mapStringOrList(value, (s) => s.toLowerCase());

      case 'uppercase':
        return _mapStringOrList(value, (s) => s.toUpperCase());

      case 'split':
        if (value == null) return const <String>[];
        final sep = step['sep']?.toString() ?? ',';
        return value
            .toString()
            .split(sep)
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);

      case 'join':
        if (value is List) {
          final sep = step['sep']?.toString() ?? ', ';
          return value
              .map((e) => e?.toString().trim() ?? '')
              .where((e) => e.isNotEmpty)
              .join(sep);
        }
        return value?.toString();

      case 'removeEmpty':
        if (value is List) {
          return value
              .where((e) => e != null && e.toString().trim().isNotEmpty)
              .toList();
        }
        if (value is String && value.trim().isEmpty) return null;
        return value;

      case 'dedupe':
        if (value is List) {
          final seen = <String>{};
          final out = <Object?>[];
          for (final item in value) {
            final key = item?.toString() ?? '';
            if (seen.add(key)) out.add(item);
          }
          return out;
        }
        return value;

      case 'first':
        if (value is List) return value.isEmpty ? null : value.first;
        return value;

      case 'last':
        if (value is List) return value.isEmpty ? null : value.last;
        return value;

      case 'parseNumber':
        if (value is num) return value.toDouble();
        if (value == null) return null;
        final match = RegExp(r'-?\d+(?:\.\d+)?').firstMatch(value.toString());
        return match == null ? null : double.tryParse(match.group(0)!);

      case 'parseDate':
        return parseDate(value, tz: step['tz']?.toString() ?? 'UTC');

      case 'mapValues':
        final rawMap = step['values'] ?? step['map'];
        final defaultValue = step['default'];
        if (value == null) return defaultValue;
        final key = value.toString().trim().toLowerCase();
        if (rawMap is Map) {
          for (final entry in rawMap.entries) {
            if (entry.key.toString().toLowerCase() == key) {
              return entry.value;
            }
          }
        }
        return defaultValue ?? value;

      case 'urlResolve':
        final targetBase = step['baseUrl']?.toString() ?? baseUrl;
        if (targetBase == null || targetBase.isEmpty) return value;
        final baseUri = Uri.tryParse(targetBase);
        if (baseUri == null) return value;
        return _mapStringOrList(value, (s) {
          if (s.isEmpty) return s;
          return baseUri.resolve(s).toString();
        });

      case 'stripBaseUrl':
        final targetBase = step['baseUrl']?.toString() ?? baseUrl;
        if (targetBase == null || targetBase.isEmpty) return value;
        final normalizedBase = targetBase.endsWith('/')
            ? targetBase.substring(0, targetBase.length - 1)
            : targetBase;
        return _mapStringOrList(value, (s) {
          if (s.startsWith(normalizedBase)) {
            final rest = s.substring(normalizedBase.length);
            return rest.isEmpty ? '/' : rest;
          }
          return s;
        });

      case 'base64Decode':
        return _mapStringOrList(value, (s) {
          if (s.isEmpty) return s;
          try {
            return utf8.decode(base64Decode(base64.normalize(s)));
          } on FormatException {
            return s;
          }
        });

      default:
        return value;
    }
  }

  static Object? _mapStringOrList(Object? value, String Function(String) fn) {
    if (value == null) return null;
    if (value is List) {
      return value
          .map((e) => e == null ? '' : fn(e.toString()))
          .toList(growable: false);
    }
    return fn(value.toString());
  }

  /// Parses ISO-8601 timestamps, Unix epochs (seconds/ms), and common relative dates
  /// (e.g., `"2 hours ago"`, `"3 days ago"`).
  static DateTime? parseDate(Object? raw, {String tz = 'UTC'}) {
    if (raw == null) return null;
    if (raw is DateTime) return raw;
    if (raw is num) {
      final intVal = raw.toInt();
      if (intVal <= 0) return null;
      // Heuristic: > 10^12 is milliseconds, otherwise seconds
      final ms = intVal > 1000000000000 ? intVal : intVal * 1000;
      return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
    }

    final str = raw.toString().trim();
    if (str.isEmpty) return null;

    // Direct ISO-8601 (append Z for ISO_LOCAL_DATE_TIME when tz == UTC)
    final hasZone = RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(str);
    final candidate =
        (!hasZone && tz.toUpperCase() == 'UTC' && str.contains('T'))
        ? '${str}Z'
        : str;
    final iso = DateTime.tryParse(candidate);
    if (iso != null) return iso.toUtc();

    // Relative time: "5 minutes ago", "2 hours ago", "3 days ago"
    final rel = RegExp(
      r'^(\d+)\s+(second|minute|hour|day|week|month|year)s?\s+ago$',
      caseSensitive: false,
    ).firstMatch(str);
    if (rel != null) {
      final amount = int.parse(rel.group(1)!);
      final unit = rel.group(2)!.toLowerCase();
      final now = DateTime.now().toUtc();
      return switch (unit) {
        'second' => now.subtract(Duration(seconds: amount)),
        'minute' => now.subtract(Duration(minutes: amount)),
        'hour' => now.subtract(Duration(hours: amount)),
        'day' => now.subtract(Duration(days: amount)),
        'week' => now.subtract(Duration(days: amount * 7)),
        'month' => now.subtract(Duration(days: amount * 30)),
        'year' => now.subtract(Duration(days: amount * 365)),
        _ => null,
      };
    }

    return null;
  }
}
