/// Normalized chapter representation returned by Pekodex operations.
class PekodexChapter {
  const PekodexChapter({
    required this.url,
    required this.name,
    required this.sourceId,
    this.id,
    this.number,
    this.volume,
    this.scanlator,
    this.language,
    this.uploadedAt,
    this.sourceUrl,
    this.memo = const {},
  });

  /// Canonical chapter identifier or path passed to `pages()`.
  final String url;
  final String? id;
  final String name;
  final String sourceId;
  final double? number;
  final double? volume;
  final String? scanlator;
  final String? language;
  final DateTime? uploadedAt;
  final String? sourceUrl;
  final Map<String, Object?> memo;

  Map<String, Object?> toContextMap() => {
    'url': url,
    'id': id ?? memo['id'] ?? url,
    'name': name,
    'sourceId': sourceId,
    'number': number,
    'volume': volume,
    'scanlator': scanlator,
    'language': language,
    'sourceUrl': sourceUrl,
    'memo': memo,
  };

  Map<String, Object?> toJson() => {
    'url': url,
    if (id != null) 'id': id,
    'name': name,
    'sourceId': sourceId,
    if (number != null) 'number': number,
    if (volume != null) 'volume': volume,
    if (scanlator != null) 'scanlator': scanlator,
    if (language != null) 'language': language,
    if (uploadedAt != null) 'uploadedAt': uploadedAt!.toUtc().toIso8601String(),
    if (sourceUrl != null) 'sourceUrl': sourceUrl,
    if (memo.isNotEmpty) 'memo': memo,
  };
}
