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
    final jsonText = await File('test/fixtures/mangaball.json').readAsString();
    manifest = PekodexManifestLoader.parseString(jsonText);
  });

  test('loads mangaball manifest with 42 languages and filters', () {
    expect(manifest.id, 'mangaball');
    expect(manifest.baseUrl, 'https://mangaball.net');
    expect(manifest.languages.length, 42);
    expect(manifest.languages, contains('pt-BR'));
    expect(manifest.resolveSiteLanguages('pt-BR'), ['pt-br', 'pt-pt']);
    expect(manifest.resolveSiteLanguages('en'), ['en']);
    expect(manifest.filters, isNotEmpty);
  });

  test(
    'popular delegates to search with sort_by=views and parses cover fallback',
    () async {
      final http = _FakeHttpClient((req) {
        return PekodexHttpResponse(
          statusCode: 200,
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({
            'data': [
              {
                'id': '67a1b2c3',
                'slug': 'solo-leveling',
                'name': 'Solo Leveling',
                'image': {
                  'cover': {'path': r'2025\solo.jpg'},
                },
              },
              {
                'id': '67a1b2c4',
                'slug': 'one-piece',
                'name': 'One Piece',
                'image': {
                  'cdn_mangadex': 'https://uploads.mangadex.org/covers/op.jpg',
                },
              },
            ],
            'pagination': {'page': 1, 'total_pages': 3},
          }),
          finalUri: req.uri,
        );
      });

      final source = PekodexSource(
        manifest: manifest,
        httpClient: http,
        defaultLanguage: 'pt-BR',
      );

      final page = await source.popular(page: 1);

      expect(http.requests, hasLength(1));
      final req = http.requests.first;
      expect(req.method, 'GET');
      expect(req.uri.path, '/api/v1/title/search-advanced');
      expect(req.uri.queryParameters['sort_by'], 'views');
      expect(req.uri.queryParameters['sort_order'], 'desc');
      expect(req.uri.queryParameters['chapterLanguage'], 'pt-br,pt-pt');

      expect(page.hasNextPage, isTrue);
      expect(page.items, hasLength(2));

      expect(page.items[0].id, '67a1b2c3');
      expect(page.items[0].url, 'solo-leveling');
      expect(page.items[0].title, 'Solo Leveling');
      expect(
        page.items[0].thumbnailUrl,
        'https://bulbasaur.poke-black-and-white.net/covers/2025/solo.jpg',
      );
      expect(
        page.items[0].sourceUrl,
        'https://mangaball.net/title-detail/67a1b2c3',
      );

      expect(
        page.items[1].thumbnailUrl,
        'https://uploads.mangadex.org/covers/op.jpg',
      );
    },
  );

  test('search passes query, filters, included/excluded tags', () async {
    final http = _FakeHttpClient((req) {
      return PekodexHttpResponse(
        statusCode: 200,
        headers: const {'content-type': 'application/json'},
        body: jsonEncode({
          'data': <Object?>[],
          'pagination': {'page': 2, 'total_pages': 2},
        }),
        finalUri: req.uri,
      );
    });

    final source = PekodexSource(manifest: manifest, httpClient: http);
    final page = await source.search(
      'chainsaw',
      options: const PekodexSearchOptions(
        page: 2,
        language: 'en',
        selects: {'status': 'ongoing', 'type': 'manga'},
        includedTags: ['685146c5f3ed681c80f257e3'],
        excludedTags: ['685148cf15e8b86aae68e4db'],
      ),
    );

    final qp = http.requests.first.uri.queryParameters;
    expect(qp['keyword'], 'chainsaw');
    expect(qp['page'], '2');
    expect(qp['status'], 'ongoing');
    expect(qp['type'], 'manga');
    expect(qp['included_tags'], '685146c5f3ed681c80f257e3');
    expect(qp['excluded_tags'], '685148cf15e8b86aae68e4db');
    expect(page.hasNextPage, isFalse);
  });

  test(
    'chapters auto-runs details when memo.id is missing, filters language and scanlator blacklist',
    () async {
      final http = _FakeHttpClient((req) {
        if (req.uri.path == '/api/v1/title/detail/solo-leveling') {
          return PekodexHttpResponse(
            statusCode: 200,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'data': {
                'id': '67a1b2c3',
                'slug': 'solo-leveling',
                'name': 'Solo Leveling',
                'description': ['A hunter rises.', 'Second paragraph.'],
                'status': 'completed',
                'author': [
                  {'name': 'Chugong'},
                ],
                'tags': [
                  {'name': 'Action'},
                  {'name': 'Fantasy'},
                ],
              },
            }),
            finalUri: req.uri,
          );
        }

        if (req.uri.path == '/api/v1/chapter/chapter-listing-by-title-id') {
          expect(req.method, 'POST');
          expect(req.strictJsonContentType, isTrue);
          expect(req.body, {'title_id': '67a1b2c3'});
          return PekodexHttpResponse(
            statusCode: 200,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'data': [
                {
                  'id': 'ch-pt-1',
                  'number': 1.0,
                  'volume': 1.0,
                  'name': 'Prologue',
                  'lang': 'pt-br',
                  'created_at': '2025-01-10T12:00:00Z',
                  'group': {'name': 'Scan Boa'},
                },
                {
                  'id': 'ch-pt-blocked',
                  'number': 1.0,
                  'volume': 0,
                  'name': 'Spam',
                  'lang': 'pt-br',
                  'created_at': '2025-01-10T12:00:00Z',
                  'group': {'name': 'SpamScan'},
                },
                {
                  'id': 'ch-en-1',
                  'number': 1.0,
                  'volume': 0,
                  'name': 'Ch 1',
                  'lang': 'en',
                  'created_at': '2025-01-10T12:00:00Z',
                  'group': {'name': 'EnglishScan'},
                },
              ],
            }),
            finalUri: req.uri,
          );
        }

        throw StateError('Unexpected request: ${req.method} ${req.uri}');
      });

      final source = PekodexSource(
        manifest: manifest,
        httpClient: http,
        defaultLanguage: 'pt-BR',
      );

      final chapters = await source.chapters(
        const PekodexManga(
          url: 'solo-leveling',
          title: 'Solo Leveling',
          sourceId: 'mangaball',
        ),
        scanlatorBlacklist: const {'spamscan'},
      );

      expect(http.requests, hasLength(2));
      expect(http.requests[0].uri.path, '/api/v1/title/detail/solo-leveling');
      expect(
        http.requests[1].uri.path,
        '/api/v1/chapter/chapter-listing-by-title-id',
      );

      expect(chapters, hasLength(1));
      expect(chapters.first.url, 'ch-pt-1');
      expect(chapters.first.name, 'Vol. 1 Ch. 1 Prologue');
      expect(chapters.first.scanlator, 'Scan Boa');
      expect(chapters.first.number, 1.0);
      expect(
        chapters.first.sourceUrl,
        'https://mangaball.net/chapter-detail/ch-pt-1',
      );
    },
  );

  test(
    'pages extracts image URLs, attaches Referer header, and fires view update',
    () async {
      final http = _FakeHttpClient((req) {
        if (req.uri.path == '/api/v1/chapter-detail') {
          expect(req.uri.queryParameters['chapter_id'], 'ch-pt-1');
          return PekodexHttpResponse(
            statusCode: 200,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'data': {
                'chapter': {
                  'pages': [
                    'https://cdn.mangaball.net/ch-pt-1/01.webp',
                    'https://cdn.mangaball.net/ch-pt-1/02.webp',
                  ],
                },
              },
            }),
            finalUri: req.uri,
          );
        }
        if (req.uri.path == '/api/v1/views/update') {
          expect(req.method, 'POST');
          expect(req.body, {'object_id': 'ch-pt-1', 'object_type': 'chapter'});
          return PekodexHttpResponse(
            statusCode: 200,
            headers: const {},
            body: '{}',
            finalUri: req.uri,
          );
        }
        throw StateError('Unexpected request: ${req.method} ${req.uri}');
      });

      final source = PekodexSource(manifest: manifest, httpClient: http);
      final pages = await source.pagesByUrl('ch-pt-1');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(pages, hasLength(2));
      expect(pages[0].index, 0);
      expect(pages[0].imageUrl, 'https://cdn.mangaball.net/ch-pt-1/01.webp');
      expect(pages[0].headers['Referer'], 'https://mangaball.net/');
      expect(
        http.requests.map((r) => r.uri.path),
        contains('/api/v1/views/update'),
      );
    },
  );
}
