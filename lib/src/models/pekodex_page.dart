import 'package:pekodex/src/models/pekodex_manga.dart';

/// A single page image within a chapter, including any required HTTP headers (e.g., Referer).
class PekodexPage {
  const PekodexPage({
    required this.index,
    required this.imageUrl,
    this.headers = const {},
  });

  final int index;
  final String imageUrl;
  final Map<String, String> headers;

  Map<String, Object?> toJson() => {
    'index': index,
    'imageUrl': imageUrl,
    if (headers.isNotEmpty) 'headers': headers,
  };
}

/// Paginated list of mangas returned by `popular`, `latest`, or `search`.
class PekodexMangasPage {
  const PekodexMangasPage({
    required this.items,
    required this.hasNextPage,
    this.page = 1,
    this.nextCursor,
  });

  final List<PekodexManga> items;
  final bool hasNextPage;
  final int page;
  final String? nextCursor;

  Map<String, Object?> toJson() => {
    'items': [for (final item in items) item.toJson()],
    'hasNextPage': hasNextPage,
    'page': page,
    if (nextCursor != null) 'nextCursor': nextCursor,
  };
}
