/// Normalized target magazine demographic for a manga title.
enum MangaDemographic {
  shounen,
  shoujo,
  seinen,
  josei;

  static MangaDemographic? fromNormalized(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    return switch (raw.trim().toUpperCase()) {
      'SHOUNEN' || 'SHONEN' => MangaDemographic.shounen,
      'SHOUJO' || 'SHOJO' => MangaDemographic.shoujo,
      'SEINEN' => MangaDemographic.seinen,
      'JOSEI' => MangaDemographic.josei,
      _ => null,
    };
  }
}
