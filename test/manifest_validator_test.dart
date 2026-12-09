import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

void main() {
  group('PekodexManifestValidator', () {
    test('validates built-in manifests cleanly', () {
      for (final path in [
        'test/fixtures/mangaball.json',
        'test/fixtures/mangadex.json',
        'test/fixtures/presets/madara.json',
        'test/fixtures/presets/mangathemesia.json',
      ]) {
        final result = PekodexManifestValidator.validateFile(path);
        expect(
          result.isValid,
          isTrue,
          reason: '$path failed: ${result.errors}',
        );
      }
    });

    test(
      'reports missing required fields, bad delegateTo, bad ensure, and unbalanced templates',
      () {
        final result = PekodexManifestValidator.validateMap({
          'schemaVersion': 2,
          'id': 'Invalid ID!',
          'name': '',
          'baseUrl': 'not-a-url',
          'contentWarning': 'EXTREME',
          'operations': {
            'popular': {'delegateTo': 'missing_op'},
            'details': {
              'method': 'GET',
              'path': '/manga/{{manga.url',
              'responseType': 'xml',
              'map': <String, dynamic>{},
            },
            'chapters': {
              'method': 'GET',
              'path': '/chapters',
              'responseType': 'json',
              'ensure': [
                {'ifMissing': '', 'run': 'nonexistent'},
              ],
              'pagination': {'enabled': true, 'maxPages': 500, 'startPage': -1},
              'map': {'url': r'$.id'},
            },
          },
        });

        expect(result.isValid, isFalse);
        final paths = result.errors.map((e) => e.path).toSet();
        expect(
          paths,
          containsAll([
            'schemaVersion',
            'id',
            'name',
            'baseUrl',
            'contentWarning',
            'operations.pages',
            'operations.popular.delegateTo',
            'operations.details.path',
            'operations.details.responseType',
            'operations.details.map',
            'operations.chapters.ensure[0].ifMissing',
            'operations.chapters.ensure[0].run',
            'operations.chapters.pagination.maxPages',
            'operations.chapters.pagination.startPage',
          ]),
        );
      },
    );

    test('detects circular extends references', () {
      final presets = <String, Map<String, dynamic>>{
        'a.json': {'extends': 'b.json', 'id': 'a'},
        'b.json': {'extends': 'a.json', 'id': 'b'},
      };
      final result = PekodexManifestValidator.validateMap({
        'extends': 'a.json',
        'id': 'child',
      }, resolvePreset: (ref) => presets[ref]);
      expect(result.isValid, isFalse);
      expect(result.errors.first.message, contains('Circular'));
    });
  });
}
