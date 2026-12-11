import 'package:pekodex/src/errors/pekodex_exception.dart';
import 'package:pekodex/src/models/pekodex_filter.dart';

/// Complete parsed source manifest describing how to scrape a site declaratively.
class SourceManifest {
  const SourceManifest({
    required this.schemaVersion,
    required this.id,
    required this.name,
    required this.baseUrl,
    this.mirrors = const [],
    this.languages = const ['en'],
    this.langMap = const {},
    this.contentWarning = 'SAFE',
    this.http = const HttpConfig(),
    this.imageHeaders = const [],
    this.webUrls = const WebUrlTemplates(),
    this.filters = const [],
    this.operations = const {},
    this.defaults = const {},
  });

  factory SourceManifest.fromJson(Map<String, dynamic> json) {
    final schemaVersion = (json['schemaVersion'] as num?)?.toInt() ?? 1;
    final id = json['id']?.toString().trim() ?? '';
    final name = json['name']?.toString().trim() ?? '';
    final baseUrl = (json['baseUrl']?.toString().trim() ?? '').replaceFirst(
      RegExp(r'/+$'),
      '',
    );

    if (schemaVersion != 1) {
      throw PekodexManifestException(
        'Unsupported schemaVersion: $schemaVersion (expected 1)',
        sourceId: id.isEmpty ? null : id,
      );
    }
    if (id.isEmpty) {
      throw const PekodexManifestException(
        'Manifest is missing required field "id".',
      );
    }
    if (name.isEmpty) {
      throw PekodexManifestException(
        'Manifest "$id" is missing required field "name".',
        sourceId: id,
      );
    }
    if (baseUrl.isEmpty) {
      throw PekodexManifestException(
        'Manifest "$id" is missing required field "baseUrl".',
        sourceId: id,
      );
    }

    final langMap = <String, List<String>>{};
    final rawLangMap = json['langMap'];
    if (rawLangMap is Map) {
      for (final entry in rawLangMap.entries) {
        final v = entry.value;
        if (v is List) {
          langMap[entry.key.toString()] = v
              .map((e) => e.toString())
              .toList(growable: false);
        } else if (v is String) {
          langMap[entry.key.toString()] = [v];
        }
      }
    }

    final languages = <String>[];
    final rawLanguages = json['languages'];
    if (rawLanguages is List && rawLanguages.isNotEmpty) {
      languages.addAll(rawLanguages.map((e) => e.toString()));
    } else if (langMap.isNotEmpty) {
      languages.addAll(langMap.keys);
    } else {
      languages.add('en');
    }

    final mirrors = <String>[];
    if (json['mirrors'] is List) {
      for (final m in json['mirrors'] as List) {
        final s = m.toString().trim().replaceFirst(RegExp(r'/+$'), '');
        if (s.isNotEmpty) mirrors.add(s);
      }
    }

    final imageHeaders = <ImageHeaderRule>[];
    if (json['imageHeaders'] is List) {
      for (final item in json['imageHeaders'] as List) {
        if (item is Map<String, dynamic>) {
          imageHeaders.add(ImageHeaderRule.fromJson(item));
        }
      }
    }

    final filters = <PekodexFilterDefinition>[];
    if (json['filters'] is List) {
      for (final item in json['filters'] as List) {
        if (item is Map<String, dynamic>) {
          filters.add(PekodexFilterDefinition.fromJson(item));
        }
      }
    }

    final operations = <String, OperationSpec>{};
    final rawOps = json['operations'];
    if (rawOps is Map) {
      for (final entry in rawOps.entries) {
        if (entry.value is Map<String, dynamic>) {
          operations[entry.key.toString()] = OperationSpec.fromJson(
            entry.value as Map<String, dynamic>,
          );
        }
      }
    }

    final defaults = <String, Object?>{};
    if (json['defaults'] is Map) {
      for (final entry in (json['defaults'] as Map).entries) {
        defaults[entry.key.toString()] = entry.value;
      }
    }

    return SourceManifest(
      schemaVersion: schemaVersion,
      id: id,
      name: name,
      baseUrl: baseUrl,
      mirrors: mirrors,
      languages: languages,
      langMap: langMap,
      contentWarning: json['contentWarning']?.toString() ?? 'SAFE',
      http: json['http'] is Map<String, dynamic>
          ? HttpConfig.fromJson(json['http'] as Map<String, dynamic>)
          : const HttpConfig(),
      imageHeaders: imageHeaders,
      webUrls: json['webUrls'] is Map<String, dynamic>
          ? WebUrlTemplates.fromJson(json['webUrls'] as Map<String, dynamic>)
          : const WebUrlTemplates(),
      filters: filters,
      operations: operations,
      defaults: defaults,
    );
  }

  final int schemaVersion;
  final String id;
  final String name;
  final String baseUrl;
  final List<String> mirrors;
  final List<String> languages;
  final Map<String, List<String>> langMap;
  final String contentWarning;
  final HttpConfig http;
  final List<ImageHeaderRule> imageHeaders;
  final WebUrlTemplates webUrls;
  final List<PekodexFilterDefinition> filters;
  final Map<String, OperationSpec> operations;
  final Map<String, Object?> defaults;

  /// Resolves an app language code (e.g. `pt-BR`) into the site-specific codes.
  List<String> resolveSiteLanguages(String? language) {
    final target = (language == null || language.isEmpty)
        ? languages.first
        : language;
    if (langMap.containsKey(target)) return langMap[target]!;
    final lower = target.toLowerCase();
    for (final entry in langMap.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return [target];
  }
}

class HttpConfig {
  const HttpConfig({
    this.headers = const {},
    this.strictJsonContentType = false,
    this.preferHttp1 = false,
    this.rateLimitPerSecond = 0,
    this.timeoutSeconds = 20,
  });

  factory HttpConfig.fromJson(Map<String, dynamic> json) {
    final headers = <String, String>{};
    if (json['headers'] is Map) {
      for (final entry in (json['headers'] as Map).entries) {
        headers[entry.key.toString()] = entry.value.toString();
      }
    }
    return HttpConfig(
      headers: headers,
      strictJsonContentType: json['strictJsonContentType'] == true,
      preferHttp1: json['preferHttp1'] == true,
      rateLimitPerSecond: (json['rateLimitPerSecond'] as num?)?.toDouble() ?? 0,
      timeoutSeconds: (json['timeoutSeconds'] as num?)?.toInt() ?? 20,
    );
  }

  final Map<String, String> headers;
  final bool strictJsonContentType;
  final bool preferHttp1;
  final double rateLimitPerSecond;
  final int timeoutSeconds;
}

class ImageHeaderRule {
  const ImageHeaderRule({
    this.hostSuffixes = const [],
    this.headers = const {},
  });

  factory ImageHeaderRule.fromJson(Map<String, dynamic> json) {
    final suffixes = <String>[];
    if (json['hostSuffixes'] is List) {
      for (final s in json['hostSuffixes'] as List) {
        suffixes.add(s.toString().toLowerCase());
      }
    }
    final headers = <String, String>{};
    if (json['headers'] is Map) {
      for (final entry in (json['headers'] as Map).entries) {
        headers[entry.key.toString()] = entry.value.toString();
      }
    }
    return ImageHeaderRule(hostSuffixes: suffixes, headers: headers);
  }

  final List<String> hostSuffixes;
  final Map<String, String> headers;

  bool matchesHost(String host) {
    if (hostSuffixes.isEmpty) return true;
    final lower = host.toLowerCase();
    for (final suffix in hostSuffixes) {
      if (lower == suffix || lower.endsWith('.$suffix')) return true;
    }
    return false;
  }
}

class WebUrlTemplates {
  const WebUrlTemplates({this.manga, this.chapter});

  factory WebUrlTemplates.fromJson(Map<String, dynamic> json) {
    return WebUrlTemplates(
      manga: json['manga']?.toString(),
      chapter: json['chapter']?.toString(),
    );
  }

  final String? manga;
  final String? chapter;
}

class EnsureStep {
  const EnsureStep({required this.ifMissing, required this.run});

  factory EnsureStep.fromJson(Map<String, dynamic> json) {
    return EnsureStep(
      ifMissing: json['ifMissing']?.toString() ?? '',
      run: json['run']?.toString() ?? '',
    );
  }

  final String ifMissing;
  final String run;
}

class FireAndForgetSpec {
  const FireAndForgetSpec({
    required this.method,
    required this.path,
    this.headers = const {},
    this.query = const {},
    this.body,
    this.bodyType = 'json',
  });

  factory FireAndForgetSpec.fromJson(Map<String, dynamic> json) {
    return FireAndForgetSpec(
      method: json['method']?.toString().toUpperCase() ?? 'POST',
      path: json['path']?.toString() ?? '',
      headers: _stringMap(json['headers']),
      query: _queryMap(json['query']),
      body: json['body'],
      bodyType: json['bodyType']?.toString() ?? 'json',
    );
  }

  final String method;
  final String path;
  final Map<String, String> headers;
  final Map<String, Object> query;
  final Object? body;
  final String bodyType;
}

class PaginationSpec {
  const PaginationSpec({
    this.enabled = true,
    this.maxPages = 20,
    this.startPage = 1,
    this.pageSize = 0,
    this.hasNextPage,
    this.hasNextSelector,
    this.nextUrlSelector,
    this.nextUrlPath,
  });

  factory PaginationSpec.fromJson(Map<String, dynamic> json) {
    return PaginationSpec(
      enabled: json['enabled'] != false,
      maxPages: (json['maxPages'] as num?)?.toInt() ?? 20,
      startPage: (json['startPage'] as num?)?.toInt() ?? 1,
      pageSize: (json['pageSize'] as num?)?.toInt() ?? 0,
      hasNextPage: json['hasNextPage']?.toString(),
      hasNextSelector: json['hasNextSelector']?.toString(),
      nextUrlSelector: json['nextUrlSelector']?.toString(),
      nextUrlPath: json['nextUrlPath']?.toString(),
    );
  }

  final bool enabled;
  final int maxPages;
  final int startPage;
  final int pageSize;
  final String? hasNextPage;
  final String? hasNextSelector;
  final String? nextUrlSelector;
  final String? nextUrlPath;
}

/// Declarative caching hints declared on a manifest operation (`operations.<op>.cache`).
class PekodexCacheHint {
  const PekodexCacheHint({
    this.ttlSeconds,
    this.staleWhileRevalidateSeconds,
    this.ephemeralUrls = false,
    this.readOnly,
    this.varyBy = const [],
  });

  factory PekodexCacheHint.fromJson(Map<String, dynamic> json) {
    final varyBy = <String>[];
    if (json['varyBy'] is List) {
      for (final v in json['varyBy'] as List) {
        final s = v.toString().trim();
        if (s.isNotEmpty) varyBy.add(s);
      }
    }
    return PekodexCacheHint(
      ttlSeconds: (json['ttlSeconds'] as num?)?.toInt(),
      staleWhileRevalidateSeconds:
          (json['staleWhileRevalidateSeconds'] as num?)?.toInt(),
      ephemeralUrls: json['ephemeralUrls'] == true,
      readOnly: json['readOnly'] is bool ? json['readOnly'] as bool : null,
      varyBy: List<String>.unmodifiable(varyBy),
    );
  }

  final int? ttlSeconds;
  final int? staleWhileRevalidateSeconds;
  final bool ephemeralUrls;
  final bool? readOnly;
  final List<String> varyBy;
}

class OperationSpec {
  const OperationSpec({
    this.delegateTo,
    this.overrideVars = const {},
    this.ensure = const [],
    this.method = 'GET',
    this.path = '',
    this.headers = const {},
    this.query = const {},
    this.body,
    this.bodyType = 'json',
    this.responseType = 'json',
    this.root,
    this.items,
    this.filter,
    this.hasNextPage,
    this.hasNextSelector,
    this.nextCursor,
    this.reverseItems = false,
    this.map = const {},
    this.afterFireAndForget,
    this.pagination,
    this.cache,
  });

  factory OperationSpec.fromJson(Map<String, dynamic> json) {
    final ensure = <EnsureStep>[];
    if (json['ensure'] is List) {
      for (final item in json['ensure'] as List) {
        if (item is Map<String, dynamic>) {
          ensure.add(EnsureStep.fromJson(item));
        }
      }
    }

    final overrideVars = <String, Object?>{};
    if (json['overrideVars'] is Map) {
      for (final entry in (json['overrideVars'] as Map).entries) {
        overrideVars[entry.key.toString()] = entry.value;
      }
    }

    final map = <String, Object?>{};
    if (json['map'] is Map) {
      for (final entry in (json['map'] as Map).entries) {
        map[entry.key.toString()] = entry.value;
      }
    }

    return OperationSpec(
      delegateTo: json['delegateTo']?.toString(),
      overrideVars: overrideVars,
      ensure: ensure,
      method: json['method']?.toString().toUpperCase() ?? 'GET',
      path: json['path']?.toString() ?? '',
      headers: _stringMap(json['headers']),
      query: _queryMap(json['query']),
      body: json['body'],
      bodyType:
          json['bodyType']?.toString() ??
          (json['body'] != null ? 'json' : 'none'),
      responseType: json['responseType']?.toString().toLowerCase() ?? 'json',
      root: json['root']?.toString(),
      items: json['items']?.toString(),
      filter: json['filter']?.toString(),
      hasNextPage: json['hasNextPage']?.toString(),
      hasNextSelector: json['hasNextSelector']?.toString(),
      nextCursor: json['nextCursor']?.toString(),
      reverseItems: json['reverseItems'] == true,
      map: map,
      afterFireAndForget: json['afterFireAndForget'] is Map<String, dynamic>
          ? FireAndForgetSpec.fromJson(
              json['afterFireAndForget'] as Map<String, dynamic>,
            )
          : null,
      pagination: json['pagination'] is Map<String, dynamic>
          ? PaginationSpec.fromJson(json['pagination'] as Map<String, dynamic>)
          : null,
      cache: json['cache'] is Map<String, dynamic>
          ? PekodexCacheHint.fromJson(json['cache'] as Map<String, dynamic>)
          : null,
    );
  }

  /// Optional delegation to another operation (e.g., `popular` delegates to `search` with `sortBy: 'views'`).
  final String? delegateTo;
  final Map<String, Object?> overrideVars;
  final List<EnsureStep> ensure;
  final String method;
  final String path;
  final Map<String, String> headers;
  final Map<String, Object> query;
  final Object? body;
  final String bodyType;

  /// `json` or `html`.
  final String responseType;
  final String? root;
  final String? items;
  final String? filter;
  final String? hasNextPage;
  final String? hasNextSelector;
  final String? nextCursor;
  final bool reverseItems;
  final Map<String, Object?> map;
  final FireAndForgetSpec? afterFireAndForget;
  final PaginationSpec? pagination;
  final PekodexCacheHint? cache;
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return const {};
  return {
    for (final entry in raw.entries)
      entry.key.toString(): entry.value.toString(),
  };
}

Map<String, Object> _queryMap(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, Object>{};
  for (final entry in raw.entries) {
    final val = entry.value;
    if (val is List) {
      out[entry.key.toString()] = val
          .map((e) => e.toString())
          .toList(growable: false);
    } else if (val != null) {
      out[entry.key.toString()] = val.toString();
    }
  }
  return out;
}
