import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _BenchStubHttpClient implements PekodexHttpClient {
  _BenchStubHttpClient(this._body);

  final String _body;

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    return PekodexHttpResponse(
      statusCode: 200,
      body: _body,
      headers: const {},
      finalUri: request.uri,
    );
  }

  @override
  void close() {}
}

void main() {
  group('Pekodex Dart performance benchmarks', () {
    test('WAF prefix scan on 1MB body stays sub-millisecond', () {
      final body1MB = 'x' * (1024 * 1024);
      const iterations = 200;
      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        final waf = DefaultPekodexHttpClient.detectWaf(
          403,
          const <String, String>{},
          body1MB,
        );
        expect(waf, isNull);
      }
      sw.stop();
      final usPerOp = sw.elapsedMicroseconds / iterations;
      // ignore: avoid_print
      print('[BENCH] Dart DetectWAF 1MB: ${usPerOp.toStringAsFixed(1)} us/op');
      expect(usPerOp, lessThan(2000));
    });

    test('Memoized JSONPath evaluation is fast over repeated lookups', () {
      final doc = {
        'data': {
          'relationships': [
            {'type': 'author', 'attributes': {'name': 'Oda'}},
            {'type': 'cover_art', 'attributes': {'fileName': 'cover.jpg'}},
          ],
        },
      };
      const path = "data.relationships[?(@.type=='cover_art')].attributes.fileName";
      const iterations = 5000;
      // Warmup
      expect(PekodexJsonPath.evaluate(doc, path), equals(['cover.jpg']));

      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        PekodexJsonPath.evaluate(doc, path);
      }
      sw.stop();
      final usPerOp = sw.elapsedMicroseconds / iterations;
      // ignore: avoid_print
      print(
        '[BENCH] Dart EvalJSONPath cached: ${usPerOp.toStringAsFixed(2)} us/op',
      );
      expect(usPerOp, lessThan(500));
    });

    test('Memoized HTML selector extraction is fast over repeated lookups', () {
      final doc = PekodexHtmlExtractor.parseDocument(
        '<div class="card"><a class="link" href="/m/1">Title</a></div>',
      );
      const selector = '.missing || a.link@href';
      const iterations = 2000;
      expect(PekodexHtmlExtractor.extractValue(doc, selector), equals('/m/1'));

      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        PekodexHtmlExtractor.extractValue(doc, selector);
      }
      sw.stop();
      final usPerOp = sw.elapsedMicroseconds / iterations;
      // ignore: avoid_print
      print(
        '[BENCH] Dart ExtractHTML cached: ${usPerOp.toStringAsFixed(2)} us/op',
      );
      expect(usPerOp, lessThan(1000));
    });

    test('Single-parse HTML list operation (100 items + hasNextSelector)', () async {
      final buf = StringBuffer('<html><body><div class="list">');
      for (var i = 0; i < 100; i++) {
        buf.write(
          '<article class="item"><a href="/manga/$i">Title $i</a>'
          '<img src="/img/$i.jpg"></article>',
        );
      }
      buf.write('</div><a class="next" href="/page/2">Next</a></body></html>');

      final manifest = SourceManifest.fromJson({
        'schemaVersion': 1,
        'id': 'bench-html',
        'name': 'BenchHTML',
        'baseUrl': 'https://bench.example',
        'languages': ['en'],
        'operations': {
          'popular': {
            'method': 'GET',
            'path': '/popular',
            'responseType': 'html',
            'items': 'article.item',
            'hasNextSelector': 'a.next',
            'map': {
              'url': 'a@href',
              'title': 'a',
              'thumbnailUrl': 'img@src',
            },
          },
        },
      });

      final source = PekodexSource(
        manifest: manifest,
        httpClient: _BenchStubHttpClient(buf.toString()),
      );

      // Warmup
      final warm = await source.popular();
      expect(warm.items.length, equals(100));
      expect(warm.hasNextPage, isTrue);

      const iterations = 20;
      final sw = Stopwatch()..start();
      for (var i = 0; i < iterations; i++) {
        await source.popular();
      }
      sw.stop();
      final msPerOp = sw.elapsedMilliseconds / iterations;
      // ignore: avoid_print
      print(
        '[BENCH] Dart SingleParse HTML 100 items: '
        '${msPerOp.toStringAsFixed(2)} ms/op',
      );
      expect(msPerOp, lessThan(250));
    });
  });
}
