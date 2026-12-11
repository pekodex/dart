import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:pekodex/src/errors/pekodex_exception.dart';
import 'package:pekodex/src/http/pekodex_http_client.dart';

/// Compact, AI-friendly site inspection report produced by [PekodexSiteInspector].
class SiteInspectionReport {
  const SiteInspectionReport({
    required this.requestedUrl,
    required this.finalUrl,
    required this.statusCode,
    required this.contentType,
    required this.wafDetected,
    this.wafProvider,
    this.title,
    this.htmlLang,
    this.detectedTheme,
    this.recommendedPreset,
    this.themeConfidence = 0,
    this.themeSignals = const [],
    this.embeddedDataSignals = const [],
    this.discoveredApiPaths = const [],
    this.repeatingContainers = const [],
    this.paginationCandidates = const [],
  });

  final String requestedUrl;
  final String finalUrl;
  final int statusCode;
  final String contentType;
  final bool wafDetected;
  final String? wafProvider;
  final String? title;
  final String? htmlLang;
  final String? detectedTheme;
  final String? recommendedPreset;
  final double themeConfidence;
  final List<String> themeSignals;
  final List<String> embeddedDataSignals;
  final List<String> discoveredApiPaths;
  final List<Map<String, Object?>> repeatingContainers;
  final List<Map<String, Object?>> paginationCandidates;

  Map<String, Object?> toJson() => {
    'requestedUrl': requestedUrl,
    'finalUrl': finalUrl,
    'statusCode': statusCode,
    'contentType': contentType,
    'wafDetected': wafDetected,
    if (wafProvider != null) 'wafProvider': wafProvider,
    if (title != null) 'title': title,
    if (htmlLang != null) 'htmlLang': htmlLang,
    if (detectedTheme != null) 'detectedTheme': detectedTheme,
    if (recommendedPreset != null) 'recommendedPreset': recommendedPreset,
    'themeConfidence': themeConfidence,
    'themeSignals': themeSignals,
    'embeddedDataSignals': embeddedDataSignals,
    'discoveredApiPaths': discoveredApiPaths,
    'repeatingContainers': repeatingContainers,
    'paginationCandidates': paginationCandidates,
  };
}

/// Inspects a target URL, fingerprints known manga CMS themes, detects WAF,
/// and summarizes candidate DOM containers & API endpoints for manifest authoring.
final class PekodexSiteInspector {
  const PekodexSiteInspector._();

  static Future<SiteInspectionReport> inspect(
    String url, {
    PekodexHttpClient? httpClient,
    Map<String, String> headers = const {},
  }) async {
    final normalized = _normalizeUrl(url);
    final uri = Uri.parse(normalized);
    final client = httpClient ?? DefaultPekodexHttpClient();
    final ownsClient = httpClient == null;

    try {
      final response = await client.send(
        PekodexHttpRequest(
          method: 'GET',
          uri: uri,
          headers: {
            'Accept':
                'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8',
            'User-Agent':
                'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
            ...headers,
          },
        ),
      );
      return analyzeHtml(
        requestedUrl: normalized,
        finalUrl: response.finalUri.toString(),
        statusCode: response.statusCode,
        headers: response.headers,
        body: response.body,
      );
    } on PekodexWafException catch (e) {
      return SiteInspectionReport(
        requestedUrl: normalized,
        finalUrl: normalized,
        statusCode: e.statusCode ?? 403,
        contentType: 'text/html',
        wafDetected: true,
        wafProvider: e.message,
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Pure offline analysis of an HTTP response body (also used by unit tests).
  static SiteInspectionReport analyzeHtml({
    required String requestedUrl,
    required String finalUrl,
    required int statusCode,
    required Map<String, String> headers,
    required String body,
  }) {
    final contentType =
        headers['content-type'] ?? headers['Content-Type'] ?? '';
    // steward:allow-pekodex.waf-no-full-body-lowercase (theme fingerprinting tool, not WAF detection)
    final lower = body.toLowerCase();

    final wafProvider = _detectWaf(statusCode, headers, lower);
    if (wafProvider != null) {
      return SiteInspectionReport(
        requestedUrl: requestedUrl,
        finalUrl: finalUrl,
        statusCode: statusCode,
        contentType: contentType,
        wafDetected: true,
        wafProvider: wafProvider,
      );
    }

    final doc = html_parser.parse(body);
    final title = doc.querySelector('title')?.text.trim();
    final htmlLang = doc.documentElement?.attributes['lang']?.trim();

    final themeResult = _fingerprintTheme(doc, lower);
    final embeddedSignals = _detectEmbeddedData(doc, body);
    final apiPaths = _discoverApiPaths(body);
    final containers = _findRepeatingContainers(doc);
    final pagination = _findPaginationCandidates(doc);

    return SiteInspectionReport(
      requestedUrl: requestedUrl,
      finalUrl: finalUrl,
      statusCode: statusCode,
      contentType: contentType,
      wafDetected: false,
      title: (title != null && title.isNotEmpty) ? title : null,
      htmlLang: (htmlLang != null && htmlLang.isNotEmpty) ? htmlLang : null,
      detectedTheme: themeResult.theme,
      recommendedPreset: themeResult.preset,
      themeConfidence: themeResult.confidence,
      themeSignals: themeResult.signals,
      embeddedDataSignals: embeddedSignals,
      discoveredApiPaths: apiPaths,
      repeatingContainers: containers,
      paginationCandidates: pagination,
    );
  }

  static String _normalizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'https://$trimmed';
  }

  static String? _detectWaf(
    int statusCode,
    Map<String, String> headers,
    String lowerBody,
  ) {
    final server = (headers['server'] ?? headers['Server'] ?? '').toLowerCase();
    if (lowerBody.contains('cf-browser-verification') ||
        lowerBody.contains('just a moment...') ||
        lowerBody.contains('challenge-platform') ||
        (statusCode == 403 &&
            server.contains('cloudflare') &&
            lowerBody.contains('cloudflare'))) {
      return 'cloudflare';
    }
    if (lowerBody.contains('ddos-guard') || server.contains('ddos-guard')) {
      return 'ddos-guard';
    }
    return null;
  }

  static _ThemeMatch _fingerprintTheme(dom.Document doc, String lowerBody) {
    final scores = <String, List<String>>{
      'madara': [],
      'mangathemesia': [],
      'zeistmanga': [],
      'keyoapp': [],
    };

    // Madara signals
    if (lowerBody.contains('wp-manga')) {
      scores['madara']!.add('wp-manga marker');
    }
    if (doc.querySelector('div.page-item-detail, div.c-tabs-item__content') !=
        null) {
      scores['madara']!.add('madara card selector');
    }
    if (lowerBody.contains('madara-core') ||
        lowerBody.contains('themes/madara')) {
      scores['madara']!.add('madara theme asset');
    }
    if (doc.querySelector('li.wp-manga-chapter') != null) {
      scores['madara']!.add('li.wp-manga-chapter');
    }

    // MangaThemesia signals
    if (doc.querySelector('div.listupd div.bs div.bsx') != null) {
      scores['mangathemesia']!.add('div.listupd div.bs div.bsx');
    }
    if (doc.querySelector('div#chapterlist, div#readerarea') != null) {
      scores['mangathemesia']!.add('#chapterlist/#readerarea');
    }
    if (lowerBody.contains('themesia') || lowerBody.contains('ts_reader')) {
      scores['mangathemesia']!.add('themesia/ts_reader script');
    }

    // ZeistManga (Blogger) signals
    if (lowerBody.contains('feeds/posts/default') &&
        lowerBody.contains('blogger')) {
      scores['zeistmanga']!.add('blogger feeds/posts/default');
    }
    if (lowerBody.contains('zeistmanga')) {
      scores['zeistmanga']!.add('zeistmanga marker');
    }

    // Keyoapp signals
    if (lowerBody.contains('cdn.keyoapp.com') ||
        lowerBody.contains('keyoapp')) {
      scores['keyoapp']!.add('keyoapp marker');
    }

    String? bestTheme;
    var bestSignals = const <String>[];
    for (final entry in scores.entries) {
      if (entry.value.length > bestSignals.length) {
        bestTheme = entry.key;
        bestSignals = entry.value;
      }
    }

    if (bestTheme == null || bestSignals.isEmpty) {
      return const _ThemeMatch(confidence: 0, signals: []);
    }

    final preset = switch (bestTheme) {
      'madara' => 'presets/madara.json',
      'mangathemesia' => 'presets/mangathemesia.json',
      _ => null,
    };

    final confidence = (bestSignals.length / 3.0).clamp(0.35, 1.0);
    return _ThemeMatch(
      theme: bestTheme,
      preset: preset,
      confidence: double.parse(confidence.toStringAsFixed(2)),
      signals: bestSignals,
    );
  }

  static List<String> _detectEmbeddedData(dom.Document doc, String body) {
    final signals = <String>[];
    if (doc.querySelector('script#__NEXT_DATA__') != null) {
      signals.add('next.js:__NEXT_DATA__');
    }
    if (body.contains('window.__NUXT__') || body.contains('__NUXT_DATA__')) {
      signals.add('nuxt:__NUXT__');
    }
    if (body.contains('ts_reader.run(')) {
      signals.add('mangathemesia:ts_reader.run');
    }
    if (doc.querySelector('script[type="application/ld+json"]') != null) {
      signals.add('json-ld');
    }
    return signals;
  }

  static List<String> _discoverApiPaths(String body) {
    final regex = RegExp(
      r'''['"]((?:https?:\/\/[^'"\s]+)?\/(?:api|wp-json|ajax|v1|v2)\/[a-zA-Z0-9_\-\/\.]+)['"]''',
    );
    final found = <String>{};
    for (final match in regex.allMatches(body)) {
      final candidate = match.group(1);
      if (candidate != null && candidate.length <= 120) {
        found.add(candidate);
        if (found.length >= 12) break;
      }
    }
    return found.toList(growable: false);
  }

  static List<Map<String, Object?>> _findRepeatingContainers(dom.Document doc) {
    final buckets = <String, List<dom.Element>>{};
    for (final el in doc.querySelectorAll('div, article, li')) {
      final classes = el.classes
          .where((c) => c.trim().isNotEmpty && !RegExp(r'^\d+$').hasMatch(c))
          .take(2)
          .toList();
      if (classes.isEmpty) continue;
      if (el.querySelector('a[href]') == null) continue;
      final key = '${el.localName}.${classes.join('.')}';
      buckets.putIfAbsent(key, () => []).add(el);
    }

    final ranked = buckets.entries.where((e) => e.value.length >= 3).toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));

    final result = <Map<String, Object?>>[];
    for (final entry in ranked.take(8)) {
      final sample = entry.value.first;
      final link = sample.querySelector('a[href]');
      final img = sample.querySelector('img');
      result.add({
        'selector': entry.key,
        'count': entry.value.length,
        'hasImage': img != null,
        'sampleHref': link?.attributes['href'],
        'sampleText': _compactText(link?.text ?? sample.text),
      });
    }
    return result;
  }

  static List<Map<String, Object?>> _findPaginationCandidates(
    dom.Document doc,
  ) {
    const selectors = [
      'a.nextpostslink',
      'a.next',
      'a[rel="next"]',
      'a.r',
      'div.nav-previous a',
      'li.next a',
      '.pagination a',
    ];
    final found = <Map<String, Object?>>[];
    for (final sel in selectors) {
      final el = doc.querySelector(sel);
      if (el == null) continue;
      found.add({
        'selector': sel,
        'href': el.attributes['href'],
        'text': _compactText(el.text),
      });
    }
    return found;
  }

  static String _compactText(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.length <= 80) return cleaned;
    return '${cleaned.substring(0, 77)}...';
  }
}

class _ThemeMatch {
  const _ThemeMatch({
    this.theme,
    this.preset,
    required this.confidence,
    required this.signals,
  });

  final String? theme;
  final String? preset;
  final double confidence;
  final List<String> signals;
}
