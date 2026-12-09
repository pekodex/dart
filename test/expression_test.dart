import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

void main() {
  group('PekodexJsonPath', () {
    final sample = {
      'data': [
        {'id': '1', 'name': 'One Piece'},
        {'id': '2', 'name': 'Berserk'},
      ],
      'pagination': {'page': 1, 'total_pages': 3},
    };

    test('evaluates nested keys and wildcards', () {
      expect(PekodexJsonPath.evaluate(sample, r'$.pagination.page'), 1);
      expect(PekodexJsonPath.evaluate(sample, r'$.data[0].name'), 'One Piece');
      expect(PekodexJsonPath.evaluate(sample, r'$.data[-1].name'), 'Berserk');
      expect(PekodexJsonPath.evaluate(sample, r'$.data[*].name'), [
        'One Piece',
        'Berserk',
      ]);
    });
  });

  group('PekodexTemplateEngine', () {
    test('evaluates pipes, defaults, omitIfBlank, and ternaries', () {
      final ctx = <String, Object?>{
        'query': '  ',
        'sortBy': null,
        'siteLang': ['pt-br', 'pt-pt'],
        'prefs': {'hideNsfw': true},
      };

      expect(
        PekodexTemplateEngine.render(
          "{{sortBy | defaultIfBlank(query, 'lastupdate')}}",
          ctx,
        ),
        'lastupdate',
      );
      expect(
        PekodexTemplateEngine.render('{{query | trim | omitIfBlank}}', ctx),
        same(PekodexOmit.value),
      );
      expect(
        PekodexTemplateEngine.render(
          "{{prefs.hideNsfw ? 'no_18' : 'all'}}",
          ctx,
        ),
        'no_18',
      );
      expect(
        PekodexTemplateEngine.render("{{join(siteLang, ',')}}", ctx),
        'pt-br,pt-pt',
      );
    });

    test('evaluates comparisons and membership predicates', () {
      final root = {
        'lang': 'pt-br',
        'pagination': {'page': 1, 'total_pages': 5},
      };
      final ctx = <String, Object?>{
        'siteLang': ['pt-br', 'pt-pt'],
      };

      expect(
        PekodexTemplateEngine.evalBool(
          r'$.pagination.page < $.pagination.total_pages',
          ctx,
          root: root,
        ),
        isTrue,
      );
      expect(
        PekodexTemplateEngine.evalBool(r'$.lang in siteLang', ctx, root: root),
        isTrue,
      );
    });
  });

  group('PekodexTransforms', () {
    test('normalizes Windows cover path and resolves relative URLs', () {
      final result = PekodexTransforms.applyAll(
        r' 685146\cover_123.jpg ',
        const [
          {'op': 'trim'},
          {'op': 'replace', 'from': r'\', 'to': '/'},
          {
            'op': 'prefixIfNotStartsWith',
            'prefix': 'https://cdn.example.test/covers/',
            'check': 'http',
          },
        ],
      );

      expect(result, 'https://cdn.example.test/covers/685146/cover_123.jpg');
    });

    test('parses ISO UTC dates and relative dates', () {
      final dt = PekodexTransforms.parseDate('2026-11-10T14:30:00');
      expect(dt, isNotNull);
      expect(dt!.isUtc, isTrue);
      expect(dt.year, 2026);
      expect(dt.month, 11);

      final rel = PekodexTransforms.parseDate('2 hours ago');
      expect(rel, isNotNull);
    });
  });

  group('PekodexHtmlExtractor', () {
    test('extracts text, attributes, and fallback chains', () {
      final doc = PekodexHtmlExtractor.parseDocument('''
        <div class="card">
          <a href="/manga/solo-leveling">Solo Leveling</a>
          <img data-src="https://cdn.example.test/cover.jpg" src="/placeholder.gif" />
        </div>
      ''');

      expect(
        PekodexHtmlExtractor.extractValue(doc, 'div.card a@href'),
        '/manga/solo-leveling',
      );
      expect(
        PekodexHtmlExtractor.extractValue(doc, 'div.card a'),
        'Solo Leveling',
      );
      expect(
        PekodexHtmlExtractor.extractValue(
          doc,
          'img@data-lazy-src || img@data-src || img@src',
        ),
        'https://cdn.example.test/cover.jpg',
      );
    });
  });
}
