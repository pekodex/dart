import 'dart:convert';

import 'package:pekodex/src/expression/date_parser.dart';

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

      case 'regex':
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
        return parseDate(
          value,
          tz: step['tz']?.toString() ?? 'UTC',
          dateOrder: step['dateOrder']?.toString() ?? 'dmy',
        );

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

  /// Parses ISO-8601 timestamps, Unix epochs (seconds/ms), numeric slash/dot
  /// dates, localized month names (EN, PT, ES, FR, DE, IT, RU), and
  /// multilingual relative dates.
  static DateTime? parseDate(
    Object? raw, {
    String tz = 'UTC',
    String dateOrder = 'dmy',
    DateTime? now,
  }) {
    return PekodexDateParser.parse(raw, tz: tz, dateOrder: dateOrder, now: now);
  }
}
