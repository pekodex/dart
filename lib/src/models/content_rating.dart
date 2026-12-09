/// Normalized maturity / content rating for a manga title.
enum ContentRating {
  safe,
  suggestive,
  erotica,
  pornographic;

  static ContentRating? fromNormalized(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    return switch (raw.trim().toUpperCase()) {
      'SAFE' || 'ALL' || 'EVERYONE' || 'G' || 'PG' => ContentRating.safe,
      'SUGGESTIVE' || 'ECCHI' || 'TEEN' || 'PG-13' => ContentRating.suggestive,
      'EROTICA' ||
      'MATURE' ||
      '18+' ||
      'R18' ||
      'ADULT' => ContentRating.erotica,
      'PORNOGRAPHIC' ||
      'HENTAI' ||
      'NSFW' ||
      'X' ||
      'EXPLICIT' => ContentRating.pornographic,
      _ => null,
    };
  }
}
