import 'dart:convert';

import 'package:pekodex/src/expression/html_extractor.dart';
import 'package:pekodex/src/expression/json_path.dart';
import 'package:pekodex/src/http/pekodex_http_client.dart';

/// Result of probing a live or local HTML/JSON response with a CSS selector or JSONPath.
class SiteProbeResult {
  const SiteProbeResult({
    required this.url,
    required this.statusCode,
    required this.responseType,
    required this.expression,
    required this.matchCount,
    required this.samples,
  });

  final String url;
  final int statusCode;
  final String responseType;
  final String expression;
  final int matchCount;
  final List<Object?> samples;

  Map<String, Object?> toJson() => {
    'url': url,
    'statusCode': statusCode,
    'responseType': responseType,
    'expression': expression,
    'matchCount': matchCount,
    'samples': samples,
  };
}

/// Tests a CSS selector (HTML) or JSONPath (JSON) against a URL and returns
/// compact match counts + sample values for fast, hallucination-free authoring.
final class PekodexSiteProber {
  const PekodexSiteProber._();

  static Future<SiteProbeResult> probeUrl({
    required String url,
    required String expression,
    String responseType = 'html',
    String method = 'GET',
    Map<String, String> headers = const {},
    Object? body,
    String bodyType = 'none',
    int limit = 5,
    PekodexHttpClient? httpClient,
  }) async {
    final normalized = (url.startsWith('http://') || url.startsWith('https://'))
        ? url
        : 'https://$url';
    final client = httpClient ?? DefaultPekodexHttpClient();
    final ownsClient = httpClient == null;

    try {
      final response = await client.send(
        PekodexHttpRequest(
          method: method.toUpperCase(),
          uri: Uri.parse(normalized),
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
            ...headers,
          },
          body: body,
          bodyType: switch (bodyType.toLowerCase()) {
            'json' => PekodexBodyType.json,
            'form' => PekodexBodyType.form,
            'text' => PekodexBodyType.text,
            _ => PekodexBodyType.none,
          },
        ),
      );

      return probeBody(
        url: response.finalUri.toString(),
        statusCode: response.statusCode,
        body: response.body,
        expression: expression,
        responseType: responseType,
        limit: limit,
      );
    } finally {
      if (ownsClient) client.close();
    }
  }

  /// Pure offline probe against a response body string.
  static SiteProbeResult probeBody({
    required String url,
    required int statusCode,
    required String body,
    required String expression,
    String responseType = 'html',
    int limit = 5,
  }) {
    final normalizedType = responseType.toLowerCase();
    final cap = limit.clamp(1, 50);

    if (normalizedType == 'json') {
      final decoded = jsonDecode(body);
      final matches = PekodexJsonPath.evaluateList(decoded, expression);
      return SiteProbeResult(
        url: url,
        statusCode: statusCode,
        responseType: 'json',
        expression: expression,
        matchCount: matches.length,
        samples: matches.take(cap).toList(growable: false),
      );
    }

    final doc = PekodexHtmlExtractor.parseDocument(body);
    final values = PekodexHtmlExtractor.extractValues(doc, expression);
    return SiteProbeResult(
      url: url,
      statusCode: statusCode,
      responseType: 'html',
      expression: expression,
      matchCount: values.length,
      samples: values.take(cap).toList(growable: false),
    );
  }
}
