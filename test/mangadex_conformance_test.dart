import 'dart:convert';
import 'dart:io';

import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _FakeHttpClient implements PekodexHttpClient {
  _FakeHttpClient(this._handler);

  final PekodexHttpResponse Function(PekodexHttpRequest request) _handler;
  final List<PekodexHttpRequest> requests = [];

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    requests.add(request);
    return _handler(request);
  }

  @override
  void close() {}
}

void main() {
  late SourceManifest manifest;

  setUpAll(() async {
    final jsonText = await File('test/fixtures/mangadex.json').readAsString();
    manifest = PekodexManifestLoader.parseString(jsonText);
  });

  test(
    'popular sends repeated query params, computes offset, and resolves cover_art relationship',
    () async {
      final http = _FakeHttpClient((req) {
        return PekodexHttpResponse(
          statusCode: 200,
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({
            'offset': 20,
            'limit': 20,
            'total': 100,
            'data': [
              {
                'id': 'manga-uuid-1',
                'attributes': {
                  'title': {'en': 'Frieren'},
                },
                'relationships': [
                  {
                    'type': 'cover_art',
                    'attributes': {'fileName': 'cover1.jpg'},
                  },
                ],
              },
            ],
          }),
          finalUri: req.uri,
        );
      });

      final source = PekodexSource(
        manifest: manifest,
        httpClient: http,
        defaultLanguage: 'pt-BR',
      );

      final page = await source.popular(page: 2);

      final req = http.requests.first;
      expect(req.uri.path, '/manga');
      expect(req.uri.queryParameters['offset'], '20');
      expect(req.uri.queryParameters['order[followedCount]'], 'desc');
      expect(req.uri.queryParametersAll['includes[]'], ['cover_art']);
      expect(req.uri.queryParametersAll['availableTranslatedLanguage[]'], [
        'pt-br',
      ]);
      expect(req.uri.queryParametersAll['contentRating[]'], [
        'safe',
        'suggestive',
        'erotica',
      ]);

      expect(page.hasNextPage, isTrue);
      expect(page.items, hasLength(1));
      expect(page.items.first.title, 'Frieren');
      expect(
        page.items.first.thumbnailUrl,
        'https://uploads.mangadex.org/covers/manga-uuid-1/cover1.jpg.512.jpg',
      );
      expect(
        page.items.first.sourceUrl,
        'https://mangadex.org/title/manga-uuid-1',
      );
    },
  );

  test(
    'chapters and pages resolve scanlation_group and at-home image URLs via doc root',
    () async {
      final http = _FakeHttpClient((req) {
        if (req.uri.path == '/manga/manga-uuid-1/feed') {
          return PekodexHttpResponse(
            statusCode: 200,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'data': [
                {
                  'id': 'chap-uuid-1',
                  'attributes': {
                    'volume': '1',
                    'chapter': '2',
                    'title': 'The Journey',
                    'translatedLanguage': 'pt-br',
                    'publishAt': '2025-02-01T10:00:00+00:00',
                    'pages': 18,
                  },
                  'relationships': [
                    {
                      'type': 'scanlation_group',
                      'attributes': {'name': 'Kiwi Scan'},
                    },
                  ],
                },
                {
                  'id': 'chap-empty',
                  'attributes': {'chapter': '3', 'pages': 0},
                  'relationships': <Object?>[],
                },
              ],
            }),
            finalUri: req.uri,
          );
        }

        if (req.uri.path == '/at-home/server/chap-uuid-1') {
          return PekodexHttpResponse(
            statusCode: 200,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'baseUrl': 'https://uploads.mangadex.org',
              'chapter': {
                'hash': 'abc123',
                'data': ['p1.png', 'p2.png'],
              },
            }),
            finalUri: req.uri,
          );
        }

        throw StateError('Unexpected request: ${req.uri}');
      });

      final source = PekodexSource(
        manifest: manifest,
        httpClient: http,
        defaultLanguage: 'pt-BR',
      );

      final chapters = await source.chapters(
        const PekodexManga(
          url: 'manga-uuid-1',
          id: 'manga-uuid-1',
          title: 'Frieren',
          sourceId: 'mangadex',
        ),
      );

      expect(chapters, hasLength(1));
      expect(chapters.first.name, 'Vol. 1 Ch. 2 - The Journey');
      expect(chapters.first.scanlator, 'Kiwi Scan');
      expect(chapters.first.number, 2.0);

      final pages = await source.pages(chapters.first);
      expect(pages, hasLength(2));
      expect(
        pages[0].imageUrl,
        'https://uploads.mangadex.org/data/abc123/p1.png',
      );
      expect(pages[0].headers['Referer'], 'https://mangadex.org/');
    },
  );
}
