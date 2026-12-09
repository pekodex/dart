/// Normalized publication status for a manga title.
enum MangaStatus {
  ongoing,
  completed,
  onHiatus,
  cancelled,
  unknown;

  static MangaStatus fromNormalized(String? raw) {
    if (raw == null || raw.isEmpty) return MangaStatus.unknown;
    return switch (raw.trim().toUpperCase()) {
      'ONGOING' || 'PUBLISHING' || 'RELEASING' => MangaStatus.ongoing,
      'COMPLETED' || 'FINISHED' || 'COMPLETE' => MangaStatus.completed,
      'ON_HIATUS' || 'HIATUS' || 'PAUSED' => MangaStatus.onHiatus,
      'CANCELLED' ||
      'CANCELED' ||
      'DISCONTINUED' ||
      'DROPPED' => MangaStatus.cancelled,
      _ => MangaStatus.unknown,
    };
  }
}
