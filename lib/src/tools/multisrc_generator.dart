import 'dart:convert';
import 'dart:io';

class MultisrcGenerateOptions {
  const MultisrcGenerateOptions({
    required this.healthFilePath,
    required this.outputDir,
    this.themes = const {'madara', 'mangathemesia'},
    this.includeNsfw = true,
    this.includeProtected = true,
    this.presetsRelativePath = '../../presets',
  });

  final String healthFilePath;
  final String outputDir;
  final Set<String> themes;
  final bool includeNsfw;
  final bool includeProtected;
  final String presetsRelativePath;
}

class MultisrcGenerateReport {
  const MultisrcGenerateReport({
    required this.totalScanned,
    required this.totalGenerated,
    required this.generatedByTheme,
    required this.generatedFiles,
  });

  final int totalScanned;
  final int totalGenerated;
  final Map<String, int> generatedByTheme;
  final List<String> generatedFiles;
}

/// Generates lean Pekodex v1 source manifests extending shared theme presets
/// (`madara`, `mangathemesia`, etc.) from `data/sources-health.json`.
final class PekodexMultisrcGenerator {
  const PekodexMultisrcGenerator._();

  static const _encoder = JsonEncoder.withIndent('  ');

  static MultisrcGenerateReport generate(MultisrcGenerateOptions options) {
    final healthFile = File(options.healthFilePath);
    if (!healthFile.existsSync()) {
      throw ArgumentError(
        'Health inventory not found: ${options.healthFilePath}',
      );
    }

    final decoded = jsonDecode(healthFile.readAsStringSync());
    if (decoded is! Map<String, dynamic> || decoded['extensions'] is! List) {
      throw const FormatException('Invalid sources-health.json format.');
    }

    final extensions = (decoded['extensions'] as List)
        .whereType<Map<String, dynamic>>();
    final allowedStatuses = <String>{
      'up',
      if (options.includeProtected) 'up_protected',
    };

    var totalScanned = 0;
    final generatedByTheme = <String, int>{};
    final generatedFiles = <String>[];
    final usedIds = <String>{};

    for (final ext in extensions) {
      totalScanned++;
      final theme = ext['theme']?.toString().trim().toLowerCase() ?? '';
      if (theme.isEmpty || !options.themes.contains(theme)) continue;

      final status = ext['status']?.toString().trim().toLowerCase() ?? '';
      if (!allowedStatuses.contains(status)) continue;

      final contentWarning = _mapContentWarning(
        ext['contentWarning']?.toString(),
      );
      if (!options.includeNsfw && contentWarning == 'NSFW') continue;

      final liveUrls = _extractLiveUrls(ext['urls'], allowedStatuses);
      if (liveUrls.isEmpty) continue;

      final baseUrl = liveUrls.first;
      final mirrors = liveUrls.skip(1).toList(growable: false);

      final rawId = ext['id']?.toString().trim() ?? '';
      final name = ext['name']?.toString().trim() ?? '';
      if (rawId.isEmpty || name.isEmpty) continue;

      var id = _sanitizeId(rawId);
      if (id.isEmpty) continue;
      if (!usedIds.add(id)) {
        var suffix = 2;
        while (!usedIds.add('$id-$suffix')) {
          suffix++;
        }
        id = '$id-$suffix';
      }

      final languages = _extractLanguages(ext['languages']);

      final manifest = <String, dynamic>{
        'schemaVersion': 1,
        'extends': '${options.presetsRelativePath}/$theme.json',
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        if (mirrors.isNotEmpty) 'mirrors': mirrors,
        'languages': languages,
        'contentWarning': contentWarning,
      };

      final themeDir = Directory('${options.outputDir}/$theme');
      if (!themeDir.existsSync()) {
        themeDir.createSync(recursive: true);
      }

      final outPath = '${themeDir.path}/$id.json';
      File(outPath).writeAsStringSync('${_encoder.convert(manifest)}\n');

      generatedByTheme[theme] = (generatedByTheme[theme] ?? 0) + 1;
      generatedFiles.add(outPath);
    }

    return MultisrcGenerateReport(
      totalScanned: totalScanned,
      totalGenerated: generatedFiles.length,
      generatedByTheme: generatedByTheme,
      generatedFiles: generatedFiles,
    );
  }

  static String _sanitizeId(String raw) {
    final cleaned = raw
        .toLowerCase()
        .replaceAll('/', '-')
        .replaceAll(RegExp(r'[^a-z0-9._-]+'), '-')
        .replaceAll(RegExp(r'-{2,}'), '-')
        .replaceAll(RegExp(r'^[^a-z0-9]+|[^a-z0-9]+$'), '');
    return cleaned;
  }

  static String _mapContentWarning(String? raw) {
    return switch (raw?.trim().toUpperCase()) {
      'CONTENT_WARNING_NSFW' || 'NSFW' => 'NSFW',
      'CONTENT_WARNING_MIXED' || 'MIXED' => 'MIXED',
      _ => 'SAFE',
    };
  }

  static List<String> _extractLanguages(Object? raw) {
    if (raw is List) {
      final langs = raw
          .map((e) => e?.toString().trim() ?? '')
          .where((s) => s.isNotEmpty)
          .toSet()
          .toList(growable: false);
      if (langs.isNotEmpty) return langs;
    }
    return const ['en'];
  }

  static List<String> _extractLiveUrls(
    Object? raw,
    Set<String> allowedStatuses,
  ) {
    if (raw is! List) return const [];
    final preferred = <String>[];
    final secondary = <String>[];

    for (final item in raw) {
      if (item is! Map) continue;
      final status = item['status']?.toString().trim().toLowerCase() ?? '';
      if (!allowedStatuses.contains(status)) continue;

      final url = _normalizeBaseUrl(item['url']?.toString());
      if (url == null) continue;

      if (status == 'up') {
        if (!preferred.contains(url)) preferred.add(url);
      } else {
        if (!preferred.contains(url) && !secondary.contains(url)) {
          secondary.add(url);
        }
      }
    }

    return [...preferred, ...secondary];
  }

  static String? _normalizeBaseUrl(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim().replaceFirst(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return trimmed;
  }
}
