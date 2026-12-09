import 'dart:convert';

import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _RecordingMockClient implements PekodexHttpClient {
  _RecordingMockClient(this.handler);

  final PekodexHttpResponse Function(PekodexHttpRequest request) handler;
  final List<Uri> requestedUris = [];

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    requestedUris.add(request.uri);
    return handler(request);
  }

  @override
  void close() {}
}

void main() {
  group('PekodexSource automatic chapter pagination', () {
    test(
      'paginates JSON offset feed and deduplicates overlapping chapters',
      () async {
        final manifest = PekodexManifestLoader.parseMap({
          'schemaVersion': 1,
          'id': 'paginated-json',
          'name': 'Paginated JSON',
          'baseUrl': 'https://api.example.com',
          'operations': {
            'details': {
              'method': 'GET',
              'path': '/manga/{{manga.url}}',
              'responseType': 'json',
              'map': {'title': r'$.title'},
            },
            'chapters': {
              'method': 'GET',
              'path': '/manga/{{manga.url}}/chapters',
              'query': {'limit': '2', 'offset': '{{offset}}'},
              'responseType': 'json',
              'items': r'$.data[*]',
              'pagination': {
                'enabled': true,
                'startPage': 1,
                'pageSize': 2,
                'maxPages': 10,
                'hasNextPage': r'$.offset + $.limit < $.total',
              },
              'map': {
                'url': r'$.id',
                'name': r'$.name',
                'chapterNumber': r'$.num',
              },
            },
            'pages': {
              'method': 'GET',
              'path': '/ch/{{chapter.url}}',
              'responseType': 'json',
              'items': r'$.pages[*]',
              'map': {'imageUrl': r'$'},
            },
          },
        });

        final client = _RecordingMockClient((req) {
          final offset = int.parse(req.uri.queryParameters['offset'] ?? '0');
          final payload = switch (offset) {
            0 => {
              'offset': 0,
              'limit': 2,
              'total': 5,
              'data': [
                {'id': 'c5', 'name': 'Ch. 5', 'num': 5},
                {'id': 'c4', 'name': 'Ch. 4', 'num': 4},
              ],
            },
            2 => {
              'offset': 2,
              'limit': 2,
              'total': 5,
              'data': [
                // Duplicate of c4 should be deduplicated
                {'id': 'c4', 'name': 'Ch. 4', 'num': 4},
                {'id': 'c3', 'name': 'Ch. 3', 'num': 3},
              ],
            },
            _ => {
              'offset': 4,
              'limit': 2,
              'total': 5,
              'data': [
                {'id': 'c2', 'name': 'Ch. 2', 'num': 2},
                {'id': 'c1', 'name': 'Ch. 1', 'num': 1},
              ],
            },
          };
          return PekodexHttpResponse(
            statusCode: 200,
            body: jsonEncode(payload),
            headers: const {'content-type': 'application/json'},
            finalUri: req.uri,
          );
        });

        final source = PekodexSource(manifest: manifest, httpClient: client);
        final chapters = await source.chapters(
          const PekodexManga(
            url: 'm1',
            title: 'Test',
            sourceId: 'paginated-json',
          ),
        );

        expect(client.requestedUris.length, 3);
        expect(chapters.map((c) => c.url).toList(), [
          'c5',
          'c4',
          'c3',
          'c2',
          'c1',
        ]);
      },
    );

    test(
      'follows HTML nextUrlSelector across pages and respects maxPages',
      () async {
        final manifest = PekodexManifestLoader.parseMap({
          'schemaVersion': 1,
          'id': 'paginated-html',
          'name': 'Paginated HTML',
          'baseUrl': 'https://html.example.com',
          'operations': {
            'details': {
              'method': 'GET',
              'path': '{{manga.url}}',
              'responseType': 'html',
              'map': {'title': 'h1'},
            },
            'chapters': {
              'method': 'GET',
              'path': '{{manga.url}}',
              'responseType': 'html',
              'items': 'li.ch',
              'pagination': {
                'enabled': true,
                'maxPages': 2,
                'nextUrlSelector': 'a.next-ch@href',
              },
              'map': {'url': 'a@href', 'name': 'a'},
            },
            'pages': {
              'method': 'GET',
              'path': '{{chapter.url}}',
              'responseType': 'html',
              'items': 'img',
              'map': {'imageUrl': '@src'},
            },
          },
        });

        final client = _RecordingMockClient((req) {
          final html = switch (req.uri.path) {
            '/m/1' =>
              '<ul><li class="ch"><a href="/c/3">Ch 3</a></li></ul><a class="next-ch" href="/m/1/page/2">Next</a>',
            '/m/1/page/2' =>
              '<ul><li class="ch"><a href="/c/2">Ch 2</a></li></ul><a class="next-ch" href="/m/1/page/3">Next</a>',
            _ => '<ul><li class="ch"><a href="/c/1">Ch 1</a></li></ul>',
          };
          return PekodexHttpResponse(
            statusCode: 200,
            body: html,
            headers: const {'content-type': 'text/html'},
            finalUri: req.uri,
          );
        });

        final source = PekodexSource(manifest: manifest, httpClient: client);
        final chapters = await source.chapters(
          const PekodexManga(
            url: '/m/1',
            title: 'Test',
            sourceId: 'paginated-html',
          ),
        );

        // maxPages = 2 stops after page 2 even though page 3 link exists
        expect(client.requestedUris.length, 2);
        expect(chapters.map((c) => c.url).toList(), ['/c/3', '/c/2']);
      },
    );
  });
}
