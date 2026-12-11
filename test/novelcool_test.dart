import 'dart:convert';
import 'dart:io';

import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _StubHttpClient implements PekodexHttpClient {
  _StubHttpClient(this.responses);

  final Map<String, String> responses;
  final List<String> requestedUrls = [];

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    final url = request.uri.toString();
    requestedUrls.add(url);
    final body = responses[url];
    if (body == null) {
      throw PekodexHttpException('Not found', statusCode: 404, url: request.uri);
    }
    return PekodexHttpResponse(
      statusCode: 200,
      body: body,
      headers: const {},
      finalUri: request.uri,
    );
  }

  @override
  void close() {}
}

void main() {
  test('novelcool manifest filters novels/0-views, resolves multi-subdomain relative URLs, and paginates chapter pages', () async {
    final sourcesRoot = Platform.environment['PEKODEX_SOURCES_DIR'] ?? '../sources';
    final raw =
        jsonDecode(
              File('$sourcesRoot/sources/novelcool.json').readAsStringSync(),
            )
            as Map<String, dynamic>;
    final manifest = SourceManifest.fromJson(raw);

    final http = _StubHttpClient({
      'https://br.novelcool.com/category/popular.html': '''
        <div class="book-list">
          <div class="book-item">
            <div class="book-pic" title="Dandadan">
              <a href="/novel/Dandadan.html"><img src="/files/images/default/default_pic.jpg" lazy_url="https://img.novelcool.com/dandadan.jpg"/></a>
              <div class="book-type book-type-manga">Mangá</div>
              <div class="book-data-view">12,345</div>
            </div>
            <div class="book-info"><a href="/novel/Dandadan.html"><div class="book-name">Dandadan</div></a></div>
          </div>
          <div class="book-item">
            <div class="book-pic" title="Shadow Slave">
              <a href="/novel/Shadow-Slave.html"><img src="https://img.novelcool.com/ss.jpg"/></a>
              <div class="book-type book-type-novel">Romance</div>
              <div class="book-data-view">99,000</div>
            </div>
            <div class="book-info"><a href="/novel/Shadow-Slave.html"><div class="book-name">Shadow Slave</div></a></div>
          </div>
          <div class="book-item">
            <div class="book-pic" title="Polluted Zero Views">
              <a href="/novel/Zero-Views.html"><img src="https://img.novelcool.com/z.jpg"/></a>
              <div class="book-type book-type-manga">Mangá</div>
              <div class="book-data-view">0</div>
            </div>
            <div class="book-info"><a href="/novel/Zero-Views.html"><div class="book-name">Polluted Zero Views</div></a></div>
          </div>
        </div>
      ''',
      'https://br.novelcool.com/chapter/Cap-1/1001-10-1.html': '''
        <section class="mangaread-img">
          <img class="mangaread-manga-pic" src="https://wpimg.yx247.com/p1.webp"/>
          <img class="mangaread-manga-pic" src="/files/images/default/default_pic.jpg"/>
          <img class="mangaread-manga-pic" src="https://wpimg.yx247.com/p2.webp"/>
        </section>
        <div class="mangaread-next-btn"><a href="/chapter/Cap-1/1001-10-2.html">Próximo</a></div>
      ''',
      'https://br.novelcool.com/chapter/Cap-1/1001-10-2.html': '''
        <section class="mangaread-img">
          <img class="mangaread-manga-pic" src="https://wpimg.yx247.com/p2.webp"/>
          <img class="mangaread-manga-pic" src="https://wpimg.yx247.com/p3.webp"/>
        </section>
        <div class="mangaread-next-btn"><a href="https://br.novelcool.com/chapter/Cap-2/1002-10-1.html">Próximo</a></div>
      ''',
    });

    final source = PekodexSource(
      manifest: manifest,
      httpClient: http,
      defaultLanguage: 'pt-BR',
    );

    final pop = await source.popular(language: 'pt-BR');
    expect(pop.items, hasLength(1));
    expect(pop.items.first.url, 'https://br.novelcool.com/novel/Dandadan.html');

    final pages = await source.pages(
      const PekodexChapter(
        url: 'https://br.novelcool.com/chapter/Cap-1/1001/',
        name: 'Cap 1',
        sourceId: 'novelcool',
      ),
      language: 'pt-BR',
    );
    expect(pages.map((p) => p.imageUrl).toList(), [
      'https://wpimg.yx247.com/p1.webp',
      'https://wpimg.yx247.com/p2.webp',
      'https://wpimg.yx247.com/p3.webp',
    ]);
    expect(pages.map((p) => p.index).toList(), [0, 1, 2]);
  });
}
