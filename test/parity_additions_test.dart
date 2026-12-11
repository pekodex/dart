import 'dart:convert';
import 'dart:io';

import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _CaptureHttpClient implements PekodexHttpClient {
  _CaptureHttpClient(this._handler);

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
  final sourcesRoot =
      Platform.environment['PEKODEX_SOURCES_DIR'] ?? '../sources';

  test(
    'mangaball manifest enables preferHttp1, Origin header, and maps universal fields',
    () async {
      final jsonText = await File(
        '$sourcesRoot/sources/mangaball.json',
      ).readAsString();
      final manifest = PekodexManifestLoader.parseString(jsonText);

      expect(manifest.http.preferHttp1, isTrue);
      expect(manifest.http.headers['Origin'], 'https://mangaball.net');

      final http = _CaptureHttpClient((req) {
        return PekodexHttpResponse(
          statusCode: 200,
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({
            'data': {
              'id': 'mb-1',
              'slug': 'solo-leveling',
              'name': 'Solo Leveling',
              'status': 'completed',
              'originalLanguage': 'ko',
              'publicationDemographic': 'shounen',
              'availableTranslatedLanguages': ['pt-br', 'en'],
              'is18plus': false,
              'is_hentai': false,
            },
          }),
          finalUri: req.uri,
        );
      });

      final source = PekodexSource(
        manifest: manifest,
        httpClient: http,
        defaultLanguage: 'pt-BR',
      );

      final manga = await source.detailsByUrl('solo-leveling');

      expect(http.requests, hasLength(1));
      expect(http.requests.first.preferHttp1, isTrue);
      expect(http.requests.first.headers['Origin'], 'https://mangaball.net');
      expect(manga.contentRating, ContentRating.safe);
      expect(manga.demographic, MangaDemographic.shounen);
      expect(manga.originalLanguage, 'ko');
      expect(manga.availableLanguages, ['pt-br', 'en']);

      final json = manga.toJson();
      expect(json['contentRating'], 'safe');
      expect(json['demographic'], 'shounen');
      expect(json['originalLanguage'], 'ko');
      expect(json['availableLanguages'], ['pt-br', 'en']);
    },
  );

  test(
    'mangadex manifest supports dataSaver preference and maps universal fields',
    () async {
      final jsonText = await File(
        '$sourcesRoot/sources/mangadex.json',
      ).readAsString();
      final manifest = PekodexManifestLoader.parseString(jsonText);

      expect(manifest.defaults['dataSaver'], isFalse);

      final http = _CaptureHttpClient((req) {
        if (req.uri.path.startsWith('/at-home/server/')) {
          return PekodexHttpResponse(
            statusCode: 200,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'baseUrl': 'https://uploads.mangadex.org',
              'chapter': {
                'hash': 'abc123',
                'data': ['1.png', '2.png'],
                'dataSaver': ['1-saver.jpg', '2-saver.jpg'],
              },
            }),
            finalUri: req.uri,
          );
        }
        return PekodexHttpResponse(
          statusCode: 200,
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({
            'data': {
              'id': 'md-uuid-1',
              'attributes': {
                'title': {'en': 'Frieren'},
                'description': {'pt-br': 'Uma elfa.'},
                'status': 'ongoing',
                'contentRating': 'suggestive',
                'publicationDemographic': 'shounen',
                'originalLanguage': 'ja',
                'availableTranslatedLanguages': ['pt-br', 'en', 'es'],
                'links': {
                  'al': '118586',
                  'mal': '126287',
                  'mu': '165944',
                  'kt': '56674',
                },
                'tags': <Object?>[],
              },
              'relationships': <Object?>[],
            },
          }),
          finalUri: req.uri,
        );
      });

      final source = PekodexSource(
        manifest: manifest,
        httpClient: http,
        defaultLanguage: 'pt-BR',
      );

      final fullPages = await source.pagesByUrl('ch-1');
      expect(fullPages, hasLength(2));
      expect(
        fullPages.first.imageUrl,
        'https://uploads.mangadex.org/data/abc123/1.png',
      );

      final saverPages = await source.pagesByUrl(
        'ch-1',
        preferences: const {'dataSaver': true},
      );
      expect(saverPages, hasLength(2));
      expect(
        saverPages.first.imageUrl,
        'https://uploads.mangadex.org/data-saver/abc123/1-saver.jpg',
      );

      final manga = await source.detailsByUrl('md-uuid-1', id: 'md-uuid-1');
      expect(manga.contentRating, ContentRating.suggestive);
      expect(manga.demographic, MangaDemographic.shounen);
      expect(manga.originalLanguage, 'ja');
      expect(manga.availableLanguages, ['pt-br', 'en', 'es']);
      expect(manga.externalIds, {
        'al': '118586',
        'mal': '126287',
        'mu': '165944',
        'kt': '56674',
      });
      expect(manga.toJson()['externalIds'], {
        'al': '118586',
        'mal': '126287',
        'mu': '165944',
        'kt': '56674',
      });
    },
  );

  test('PekodexManga omits unset universal fields from toJson()', () {
    const minimal = PekodexManga(url: 'x', title: 'X', sourceId: 'test');
    final json = minimal.toJson();
    expect(json.containsKey('contentRating'), isFalse);
    expect(json.containsKey('demographic'), isFalse);
    expect(json.containsKey('originalLanguage'), isFalse);
    expect(json.containsKey('availableLanguages'), isFalse);
    expect(json.containsKey('externalIds'), isFalse);
  });
}
