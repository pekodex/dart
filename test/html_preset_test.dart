import 'dart:convert';

import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _HtmlMockClient implements PekodexHttpClient {
  _HtmlMockClient(this.responses);

  final Map<String, String> responses;

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    final body = responses[request.uri.path];
    if (body == null) {
      throw PekodexHttpException(
        'Not found in mock: ${request.uri}',
        url: request.uri,
        statusCode: 404,
      );
    }
    return PekodexHttpResponse(
      statusCode: 200,
      body: body,
      headers: const {'content-type': 'text/html'},
      finalUri: request.uri,
    );
  }

  @override
  void close() {}
}

void main() {
  test(
    'inherits presets/madara.json and scrapes HTML list, details, chapters, and pages',
    () async {
      final registry = PekodexRegistry(
        httpClient: _HtmlMockClient({
          '/manga/page/1/': '''
          <div class="page-item-detail">
            <div class="post-title"><a href="https://demo-madara.test/manga/solo-leveling/">Solo Leveling</a></div>
            <img data-src="https://demo-madara.test/uploads/solo.jpg" />
          </div>
          <a class="nextpostslink" href="/manga/page/2/">Next</a>
        ''',
          '/manga/solo-leveling/': '''
          <div class="post-title"><h1>Solo Leveling</h1></div>
          <div class="summary_image"><img data-src="/uploads/solo-hd.jpg" /></div>
          <div class="author-content"><a>Chugong</a></div>
          <div class="genres-content"><a>Action</a><a>Fantasy</a></div>
          <div class="description-summary"><div class="summary__content"><p>A weak hunter rises.</p></div></div>
          <div class="post-status">
            <div class="post-content_item"><div class="summary-content">2018</div></div>
            <div class="post-content_item"><div class="summary-content">Completed</div></div>
          </div>
        ''',
          '/manga/solo-leveling/ajax/chapters/': '''
          <ul>
            <li class="wp-manga-chapter">
              <a href="https://demo-madara.test/manga/solo-leveling/chapter-1/">Chapter 1</a>
              <span class="chapter-release-date"><i>2026-05-01</i></span>
            </li>
          </ul>
        ''',
          '/manga/solo-leveling/chapter-1/': '''
          <div class="reading-content">
            <img class="wp-manga-chapter-img" data-src="https://cdn.demo-madara.test/1.jpg" />
            <img class="wp-manga-chapter-img" src="/pages/2.jpg" />
          </div>
        ''',
        }),
      );

      registry.loadDirectory('test/fixtures');

      final childJson = jsonEncode({
        'schemaVersion': 1,
        'extends': 'presets/madara.json',
        'id': 'demo-madara',
        'name': 'Demo Madara',
        'baseUrl': 'https://demo-madara.test',
        'languages': ['pt-BR'],
      });

      final source = registry.registerSourceJson(childJson);

      final pop = await source.popular(page: 1);
      expect(pop.hasNextPage, isTrue);
      expect(pop.items, hasLength(1));
      expect(pop.items.first.url, '/manga/solo-leveling/');
      expect(pop.items.first.title, 'Solo Leveling');

      final detail = await source.details(pop.items.first);
      expect(detail.status, MangaStatus.completed);
      expect(detail.authors, ['Chugong']);
      expect(detail.genres, ['Action', 'Fantasy']);
      expect(
        detail.thumbnailUrl,
        'https://demo-madara.test/uploads/solo-hd.jpg',
      );
      expect(detail.synopsis, 'A weak hunter rises.');

      final chaps = await source.chapters(detail);
      expect(chaps, hasLength(1));
      expect(chaps.first.url, '/manga/solo-leveling/chapter-1/');
      expect(chaps.first.number, 1.0);

      final pages = await source.pages(chaps.first);
      expect(pages, hasLength(2));
      expect(pages[0].imageUrl, 'https://cdn.demo-madara.test/1.jpg');
      expect(pages[1].imageUrl, 'https://demo-madara.test/pages/2.jpg');
    },
  );
}
