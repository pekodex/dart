import 'dart:convert';

import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _MapMockHttpClient implements PekodexHttpClient {
  _MapMockHttpClient(this.handler);

  final PekodexHttpResponse Function(PekodexHttpRequest request) handler;

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async =>
      handler(request);

  @override
  void close() {}
}

void main() {
  group('PekodexSiteInspector', () {
    test('fingerprints Madara theme, repeating containers, and pagination', () {
      const html = '''
      <html lang="pt-BR">
        <head><title>Scan Exemplo</title></head>
        <body>
          <link rel="stylesheet" href="/wp-content/themes/madara/style.css" />
          <div class="page-item-detail"><a href="/manga/a/">Manga A</a><img src="/a.jpg"/></div>
          <div class="page-item-detail"><a href="/manga/b/">Manga B</a><img src="/b.jpg"/></div>
          <div class="page-item-detail"><a href="/manga/c/">Manga C</a><img src="/c.jpg"/></div>
          <a class="nextpostslink" href="/manga/page/2/">Next</a>
          <script>fetch("/wp-json/wp-manga/v1/list")</script>
        </body>
      </html>
      ''';

      final report = PekodexSiteInspector.analyzeHtml(
        requestedUrl: 'https://scan.example.com',
        finalUrl: 'https://scan.example.com/',
        statusCode: 200,
        headers: const {'content-type': 'text/html'},
        body: html,
      );

      expect(report.wafDetected, isFalse);
      expect(report.title, 'Scan Exemplo');
      expect(report.htmlLang, 'pt-BR');
      expect(report.detectedTheme, 'madara');
      expect(report.recommendedPreset, 'presets/madara.json');
      expect(report.themeConfidence, greaterThan(0.5));
      expect(report.discoveredApiPaths, contains('/wp-json/wp-manga/v1/list'));
      expect(
        report.repeatingContainers.first['selector'],
        'div.page-item-detail',
      );
      expect(report.repeatingContainers.first['count'], 3);
      expect(report.paginationCandidates.first['selector'], 'a.nextpostslink');
    });

    test('detects Cloudflare WAF challenge pages', () {
      final report = PekodexSiteInspector.analyzeHtml(
        requestedUrl: 'https://protected.example.com',
        finalUrl: 'https://protected.example.com',
        statusCode: 403,
        headers: const {'server': 'cloudflare', 'content-type': 'text/html'},
        body:
            '<html><title>Just a moment...</title><body>cf-browser-verification</body></html>',
      );

      expect(report.wafDetected, isTrue);
      expect(report.wafProvider, 'cloudflare');
    });
  });

  group('PekodexSiteProber', () {
    test('extracts HTML CSS selector and JSONPath samples', () {
      final htmlRes = PekodexSiteProber.probeBody(
        url: 'https://example.com',
        statusCode: 200,
        body:
            '<ul><li><a href="/m/1">One</a></li><li><a href="/m/2">Two</a></li></ul>',
        expression: 'li a@href',
        responseType: 'html',
      );
      expect(htmlRes.matchCount, 2);
      expect(htmlRes.samples, ['/m/1', '/m/2']);

      final jsonRes = PekodexSiteProber.probeBody(
        url: 'https://api.example.com/list',
        statusCode: 200,
        body: jsonEncode({
          'data': [
            {'title': 'Alpha'},
            {'title': 'Beta'},
          ],
        }),
        expression: r'$.data[*].title',
        responseType: 'json',
      );
      expect(jsonRes.matchCount, 2);
      expect(jsonRes.samples, ['Alpha', 'Beta']);
    });
  });

  group('PekodexLiveTester & PekodexSourceDocGenerator', () {
    test(
      'runs full chained pipeline including image HEAD check and generates markdown doc',
      () async {
        final manifest = PekodexManifestLoader.parseMap({
          'schemaVersion': 1,
          'id': 'mock-source',
          'name': 'Mock Source',
          'baseUrl': 'https://mock.example.com',
          'imageHeaders': [
            {
              'hostSuffixes': ['cdn.example.com'],
              'headers': {'Referer': 'https://mock.example.com/'},
            },
          ],
          'operations': {
            'popular': {
              'method': 'GET',
              'path': '/popular',
              'responseType': 'json',
              'items': r'$.items[*]',
              'map': {'url': r'$.slug', 'title': r'$.title'},
            },
            'details': {
              'method': 'GET',
              'path': '/title/{{manga.url}}',
              'responseType': 'json',
              'map': {'title': r'$.title', 'status': r'$.status'},
            },
            'chapters': {
              'method': 'GET',
              'path': '/title/{{manga.url}}/chapters',
              'responseType': 'json',
              'items': r'$.chapters[*]',
              'map': {'url': r'$.id', 'name': r'$.name'},
            },
            'pages': {
              'method': 'GET',
              'path': '/chapter/{{chapter.url}}',
              'responseType': 'json',
              'items': r'$.pages[*]',
              'map': {'imageUrl': r'$'},
            },
          },
        });

        final client = _MapMockHttpClient((req) {
          if (req.method == 'HEAD' && req.uri.host == 'cdn.example.com') {
            final hasReferer =
                req.headers['Referer'] == 'https://mock.example.com/';
            return PekodexHttpResponse(
              statusCode: hasReferer ? 200 : 403,
              body: '',
              headers: const {'content-type': 'image/webp'},
              finalUri: req.uri,
            );
          }
          final body = switch (req.uri.path) {
            '/popular' => jsonEncode({
              'items': [
                {'slug': 'hero', 'title': 'Hero Tale'},
              ],
            }),
            '/title/hero' => jsonEncode({
              'title': 'Hero Tale',
              'status': 'ONGOING',
            }),
            '/title/hero/chapters' => jsonEncode({
              'chapters': [
                {'id': 'ch-1', 'name': 'Chapter 1'},
              ],
            }),
            '/chapter/ch-1' => jsonEncode({
              'pages': ['https://cdn.example.com/1.webp'],
            }),
            _ => '{}',
          };
          return PekodexHttpResponse(
            statusCode: 200,
            body: body,
            headers: const {'content-type': 'application/json'},
            finalUri: req.uri,
          );
        });

        final report = await PekodexLiveTester.testManifest(
          manifest,
          httpClient: client,
        );
        expect(report.passed, isTrue);
        expect(report.steps.map((s) => s.step).toList(), [
          'popular',
          'details',
          'chapters',
          'pages',
          'imageHead',
        ]);

        final md = PekodexSourceDocGenerator.generateMarkdown(
          manifest,
          liveReport: report,
        );
        expect(md, contains('# Mock Source (`mock-source`)'));
        expect(md, contains('Status geral: **PASSOU**'));
        expect(md, contains('cdn.example.com'));
      },
    );
  });

  group('PekodexMcpServer', () {
    test(
      'handles initialize, tools/list, and validate_manifest tool call',
      () async {
        final server = PekodexMcpServer();

        final initResp = await server.handleRequest({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': <String, dynamic>{},
        });
        expect((initResp?['result'] as Map)['serverInfo']['name'], 'peko');

        final listResp = await server.handleRequest({
          'jsonrpc': '2.0',
          'id': 2,
          'method': 'tools/list',
        });
        final tools = ((listResp?['result'] as Map)['tools'] as List)
            .cast<Map<String, dynamic>>();
        expect(
          tools.map((t) => t['name']),
          containsAll([
            'inspect_site',
            'probe_selector',
            'validate_manifest',
            'test_manifest_live',
            'generate_source_doc',
          ]),
        );

        final callResp = await server.handleRequest({
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'tools/call',
          'params': {
            'name': 'validate_manifest',
            'arguments': {'path': 'test/fixtures/mangadex.json'},
          },
        });
        final callResult = callResp?['result'] as Map;
        expect(callResult['isError'], isNull);
        final text =
            ((callResult['content'] as List).first as Map)['text'] as String;
        final parsed = jsonDecode(text) as Map<String, dynamic>;
        expect(parsed['isValid'], isTrue);
        expect(parsed['sourceId'], 'mangadex');
      },
    );
  });
}
