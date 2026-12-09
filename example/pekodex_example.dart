import 'dart:convert';

import 'package:pekodex/pekodex.dart';

/// Minimal in-memory [PekodexHttpClient] so the example runs offline.
class _MockHttpClient implements PekodexHttpClient {
  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) async {
    return PekodexHttpResponse(
      statusCode: 200,
      headers: const {'content-type': 'application/json'},
      finalUri: request.uri,
      body: jsonEncode({
        'results': [
          {
            'slug': 'frieren-beyond-journeys-end',
            'title': "Frieren: Beyond Journey's End",
            'cover': 'https://example.com/covers/frieren.jpg',
            'status': 'ongoing',
          },
        ],
        'hasNext': false,
      }),
    );
  }

  @override
  void close() {}
}

Future<void> main() async {
  // 1. Parse a declarative Pekodex v1 manifest (or use PekodexManifestLoader.loadFile).
  final manifest = PekodexManifestLoader.parseMap({
    'schemaVersion': 1,
    'id': 'example-source',
    'name': 'Example Source',
    'baseUrl': 'https://api.example.com',
    'languages': ['pt-BR', 'en'],
    'operations': {
      'popular': {
        'method': 'GET',
        'path': '/manga/popular',
        'query': {'page': '{{page}}', 'lang': '{{lang}}'},
        'responseType': 'json',
        'items': r'$.results[*]',
        'hasNextPage': r'$.hasNext == true',
        'map': {
          'url': r'$.slug',
          'title': r'$.title',
          'thumbnailUrl': r'$.cover',
          'status': r'$.status',
        },
      },
    },
  });

  // 2. Instantiate a source with a custom or default HTTP client.
  final source = PekodexSource(
    manifest: manifest,
    httpClient: _MockHttpClient(),
    defaultLanguage: 'pt-BR',
  );

  try {
    // 3. Execute scraping operations.
    final page = await source.popular(page: 1);
    for (final manga in page.items) {
      print('${manga.title} (${manga.status.name}) -> ${manga.url}');
    }
  } finally {
    source.close();
  }
}
