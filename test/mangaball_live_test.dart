@Tags(['live'])
library;

import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

void main() {
  test(
    'live smoke test against mangaball.net using sources/mangaball.json',
    () async {
      final manifest = PekodexManifestLoader.loadFile(
        'test/fixtures/mangaball.json',
      );
      final source = PekodexSource(manifest: manifest);
      addTearDown(source.close);

      final popular = await source.popular(page: 1, language: 'en');
      expect(
        popular.items,
        isNotEmpty,
        reason: 'popular() should return live titles',
      );

      final first = popular.items.first;
      final detail = await source.details(first, language: 'en');
      expect(detail.title, isNotEmpty);

      final chapters = await source.chapters(detail, language: 'en');
      expect(
        chapters,
        isNotEmpty,
        reason: 'chapters() should return live chapters',
      );

      final pages = await source.pages(chapters.first, language: 'en');
      expect(
        pages,
        isNotEmpty,
        reason: 'pages() should return live page image URLs',
      );
    },
  );

  test(
    'live smoke test against api.mangadex.org using sources/mangadex.json',
    () async {
      final manifest = PekodexManifestLoader.loadFile(
        'test/fixtures/mangadex.json',
      );
      final source = PekodexSource(manifest: manifest);
      addTearDown(source.close);

      final popular = await source.popular(page: 1, language: 'en');
      expect(
        popular.items,
        isNotEmpty,
        reason: 'popular() should return live titles',
      );

      PekodexManga? detail;
      List<PekodexChapter> chapters = const [];
      // Top popular titles may only have external-licensed chapters (pages == 0); find first hosted title.
      for (final candidate in popular.items.take(8)) {
        final fetched = await source.chapters(candidate, language: 'en');
        if (fetched.isNotEmpty) {
          detail = await source.details(candidate, language: 'en');
          chapters = fetched;
          break;
        }
      }

      expect(
        detail,
        isNotNull,
        reason:
            'Expected at least one popular MangaDex title with hosted chapters',
      );
      expect(detail!.title, isNotEmpty);
      expect(chapters, isNotEmpty);

      final pages = await source.pages(chapters.first, language: 'en');
      expect(
        pages,
        isNotEmpty,
        reason: 'pages() should return live page image URLs',
      );
    },
  );
}
