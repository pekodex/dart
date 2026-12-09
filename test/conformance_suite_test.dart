import 'dart:convert';
import 'dart:io';

import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _FixtureMockHttpClient implements PekodexHttpClient {
  _FixtureMockHttpClient(this.mocks);

  final List<Map<String, dynamic>> mocks;

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    final fullUrl = request.uri.toString();
    for (final mock in mocks) {
      final method = (mock['method']?.toString() ?? 'GET').toUpperCase();
      if (method != request.method.toUpperCase()) continue;

      final urlContains = mock['urlContains']?.toString() ?? '';
      if (urlContains.isNotEmpty && !fullUrl.contains(urlContains)) continue;

      final urlContainsAll = mock['urlContainsAll'];
      if (urlContainsAll is List) {
        final allMatch = urlContainsAll.every(
          (s) => fullUrl.contains(s.toString()),
        );
        if (!allMatch) continue;
      }

      final rawBody = mock['body'];
      final body = rawBody is String ? rawBody : jsonEncode(rawBody);
      final headers = <String, String>{
        'content-type': rawBody is String
            ? 'text/html; charset=utf-8'
            : 'application/json',
        if (mock['headers'] is Map)
          for (final e in (mock['headers'] as Map).entries)
            e.key.toString(): e.value.toString(),
      };
      return PekodexHttpResponse(
        statusCode: (mock['statusCode'] as num?)?.toInt() ?? 200,
        body: body,
        headers: headers,
        finalUri: request.uri,
      );
    }

    throw StateError('No conformance mock matched ${request.method} $fullUrl');
  }

  @override
  void close() {}
}

void main() {
  final specRoot = Platform.environment['PEKODEX_SPEC_DIR'] ?? '../spec';
  final conformanceDir = Directory('$specRoot/v1/conformance');
  final fixtures =
      conformanceDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

  group('Golden Conformance Suite (spec/v1/conformance)', () {
    test('discovers at least 3 golden fixtures', () {
      expect(fixtures.length, greaterThanOrEqualTo(3));
    });

    for (final fixtureFile in fixtures) {
      final fixture =
          jsonDecode(fixtureFile.readAsStringSync()) as Map<String, dynamic>;
      final title = fixture['name']?.toString() ?? fixtureFile.path;

      test(title, () async {
        final presets = <String, Map<String, dynamic>>{};
        if (fixture['presets'] is Map) {
          for (final entry in (fixture['presets'] as Map).entries) {
            final presetJson = File(
              '${conformanceDir.path}/${entry.value}',
            ).readAsStringSync();
            presets[entry.key.toString()] =
                jsonDecode(presetJson) as Map<String, dynamic>;
          }
        }

        final SourceManifest manifest;
        if (fixture['manifestPath'] is String) {
          manifest = PekodexManifestLoader.loadFile(
            '${conformanceDir.path}/${fixture['manifestPath']}',
          );
        } else {
          manifest = PekodexManifestLoader.parseMap(
            fixture['manifest'] as Map<String, dynamic>,
            resolvePreset: (ref) => presets[ref],
          );
        }

        final mocks = (fixture['mocks'] as List).cast<Map<String, dynamic>>();
        final source = PekodexSource(
          manifest: manifest,
          httpClient: _FixtureMockHttpClient(mocks),
          defaultLanguage: fixture['language']?.toString(),
        );

        final calls = (fixture['calls'] as List).cast<Map<String, dynamic>>();
        for (final call in calls) {
          final op = call['operation'].toString();
          final input = (call['input'] as Map<String, dynamic>?) ?? const {};
          final expected =
              (call['expect'] as Map<String, dynamic>?) ?? const {};

          switch (op) {
            case 'popular':
              final page = await source.popular(
                page: (input['page'] as num?)?.toInt() ?? 1,
                language: input['language']?.toString(),
              );
              _assertMangaPage(page, expected);
            case 'latest':
              final page = await source.latest(
                page: (input['page'] as num?)?.toInt() ?? 1,
                language: input['language']?.toString(),
              );
              _assertMangaPage(page, expected);
            case 'search':
              final page = await source.search(
                input['query']?.toString() ?? '',
                options: PekodexSearchOptions(
                  page: (input['page'] as num?)?.toInt() ?? 1,
                  language: input['language']?.toString(),
                ),
              );
              _assertMangaPage(page, expected);
            case 'details':
              final mangaMap = input['manga'] as Map<String, dynamic>;
              final manga = await source.details(
                PekodexManga(
                  url: mangaMap['url'].toString(),
                  id: mangaMap['id']?.toString(),
                  title: mangaMap['title']?.toString() ?? '',
                  sourceId: source.id,
                  memo: (mangaMap['memo'] as Map<String, dynamic>?) ?? const {},
                ),
              );
              if (expected.containsKey('title')) {
                expect(manga.title, expected['title']);
              }
              if (expected.containsKey('status')) {
                expect(
                  manga.status.name.toUpperCase(),
                  expected['status']
                      .toString()
                      .replaceAll('_', '')
                      .toUpperCase(),
                );
              }
              if (expected.containsKey('authors')) {
                expect(manga.authors, expected['authors']);
              }
              if (expected.containsKey('genres')) {
                expect(manga.genres, expected['genres']);
              }
              if (expected.containsKey('thumbnailUrl')) {
                expect(manga.thumbnailUrl, expected['thumbnailUrl']);
              }
            case 'chapters':
              final mangaMap = input['manga'] as Map<String, dynamic>;
              final blacklist =
                  (input['scanlatorBlacklist'] as List?)
                      ?.map((e) => e.toString())
                      .toSet() ??
                  const <String>{};
              final chapters = await source.chapters(
                PekodexManga(
                  url: mangaMap['url'].toString(),
                  id: mangaMap['id']?.toString(),
                  title: mangaMap['title']?.toString() ?? '',
                  sourceId: source.id,
                  memo: (mangaMap['memo'] as Map<String, dynamic>?) ?? const {},
                ),
                scanlatorBlacklist: blacklist,
              );
              if (expected.containsKey('itemCount')) {
                expect(chapters.length, expected['itemCount']);
              }
              if (expected['items'] is List) {
                final expectedItems = (expected['items'] as List)
                    .cast<Map<String, dynamic>>();
                for (var i = 0; i < expectedItems.length; i++) {
                  final exp = expectedItems[i];
                  final actual = chapters[i];
                  if (exp.containsKey('url')) expect(actual.url, exp['url']);
                  if (exp.containsKey('name')) expect(actual.name, exp['name']);
                  if (exp.containsKey('number')) {
                    expect(actual.number, exp['number']);
                  }
                  if (exp.containsKey('scanlator')) {
                    expect(actual.scanlator, exp['scanlator']);
                  }
                }
              }
            case 'pages':
              final chMap = input['chapter'] as Map<String, dynamic>;
              final pages = await source.pages(
                PekodexChapter(
                  url: chMap['url'].toString(),
                  name: chMap['name']?.toString() ?? '',
                  sourceId: source.id,
                ),
              );
              if (expected.containsKey('itemCount')) {
                expect(pages.length, expected['itemCount']);
              }
              if (expected['items'] is List) {
                final expectedItems = (expected['items'] as List)
                    .cast<Map<String, dynamic>>();
                for (var i = 0; i < expectedItems.length; i++) {
                  final exp = expectedItems[i];
                  final actual = pages[i];
                  if (exp.containsKey('index')) {
                    expect(actual.index, exp['index']);
                  }
                  if (exp.containsKey('imageUrl')) {
                    expect(actual.imageUrl, exp['imageUrl']);
                  }
                  if (exp.containsKey('headers')) {
                    expect(actual.headers, exp['headers']);
                  }
                }
              }
            default:
              fail('Unsupported conformance operation: $op');
          }
        }
      });
    }
  });
}

void _assertMangaPage(PekodexMangasPage page, Map<String, dynamic> expected) {
  if (expected.containsKey('hasNextPage')) {
    expect(page.hasNextPage, expected['hasNextPage']);
  }
  if (expected.containsKey('itemCount')) {
    expect(page.items.length, expected['itemCount']);
  }
  if (expected['items'] is List) {
    final expectedItems = (expected['items'] as List)
        .cast<Map<String, dynamic>>();
    for (var i = 0; i < expectedItems.length; i++) {
      final exp = expectedItems[i];
      final actual = page.items[i];
      if (exp.containsKey('url')) expect(actual.url, exp['url']);
      if (exp.containsKey('title')) expect(actual.title, exp['title']);
      if (exp.containsKey('thumbnailUrl')) {
        expect(actual.thumbnailUrl, exp['thumbnailUrl']);
      }
    }
  }
}
