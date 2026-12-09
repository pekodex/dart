import 'package:pekodex/src/models/manga_status.dart';

/// Normalized manga representation returned by Pekodex operations.
class PekodexManga {
  const PekodexManga({
    required this.url,
    required this.title,
    required this.sourceId,
    this.id,
    this.language,
    this.thumbnailUrl,
    this.synopsis,
    this.authors = const [],
    this.artists = const [],
    this.genres = const [],
    this.altTitles = const [],
    this.status = MangaStatus.unknown,
    this.rating,
    this.ratingCount,
    this.sourceUrl,
    this.memo = const {},
  });

  /// Canonical source-relative identifier or path (e.g., slug or relative URL).
  final String url;

  /// Optional stable upstream ID (often mirrors `memo['id']`).
  final String? id;

  final String title;
  final String sourceId;
  final String? language;
  final String? thumbnailUrl;
  final String? synopsis;
  final List<String> authors;
  final List<String> artists;
  final List<String> genres;
  final List<String> altTitles;
  final MangaStatus status;
  final double? rating;
  final int? ratingCount;

  /// Full web URL for opening the title in a browser.
  final String? sourceUrl;

  /// Auxiliary key-value state preserved across operations (e.g., `{'id': '...'}`).
  final Map<String, Object?> memo;

  PekodexManga copyWith({
    String? url,
    String? id,
    String? title,
    String? sourceId,
    String? language,
    String? thumbnailUrl,
    String? synopsis,
    List<String>? authors,
    List<String>? artists,
    List<String>? genres,
    List<String>? altTitles,
    MangaStatus? status,
    double? rating,
    int? ratingCount,
    String? sourceUrl,
    Map<String, Object?>? memo,
  }) {
    return PekodexManga(
      url: url ?? this.url,
      id: id ?? this.id,
      title: title ?? this.title,
      sourceId: sourceId ?? this.sourceId,
      language: language ?? this.language,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      synopsis: synopsis ?? this.synopsis,
      authors: authors ?? this.authors,
      artists: artists ?? this.artists,
      genres: genres ?? this.genres,
      altTitles: altTitles ?? this.altTitles,
      status: status ?? this.status,
      rating: rating ?? this.rating,
      ratingCount: ratingCount ?? this.ratingCount,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      memo: memo ?? this.memo,
    );
  }

  Map<String, Object?> toContextMap() => {
    'url': url,
    'id': id ?? memo['id'],
    'title': title,
    'sourceId': sourceId,
    'language': language,
    'thumbnailUrl': thumbnailUrl,
    'sourceUrl': sourceUrl,
    'memo': memo,
  };

  Map<String, Object?> toJson() => {
    'url': url,
    if (id != null) 'id': id,
    'title': title,
    'sourceId': sourceId,
    if (language != null) 'language': language,
    if (thumbnailUrl != null) 'thumbnailUrl': thumbnailUrl,
    if (synopsis != null) 'synopsis': synopsis,
    if (authors.isNotEmpty) 'authors': authors,
    if (artists.isNotEmpty) 'artists': artists,
    if (genres.isNotEmpty) 'genres': genres,
    if (altTitles.isNotEmpty) 'altTitles': altTitles,
    'status': status.name,
    if (rating != null) 'rating': rating,
    if (ratingCount != null) 'ratingCount': ratingCount,
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (memo.isNotEmpty) 'memo': memo,
  };
}
