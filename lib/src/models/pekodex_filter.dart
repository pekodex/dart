/// Filter option label/value pair defined in a source manifest.
class PekodexFilterOption {
  const PekodexFilterOption({required this.label, required this.value});

  factory PekodexFilterOption.fromJson(Map<String, dynamic> json) {
    return PekodexFilterOption(
      label: json['label']?.toString() ?? '',
      value: json['value']?.toString() ?? '',
    );
  }

  final String label;
  final String value;
}

/// Declarative filter definition exposed to the app UI.
class PekodexFilterDefinition {
  const PekodexFilterDefinition({
    required this.id,
    required this.label,
    required this.type,
    this.defaultValue,
    this.defaultAscending = false,
    this.options = const [],
  });

  factory PekodexFilterDefinition.fromJson(Map<String, dynamic> json) {
    final rawOptions = json['options'];
    final options = <PekodexFilterOption>[];
    if (rawOptions is List) {
      for (final item in rawOptions) {
        if (item is Map<String, dynamic>) {
          options.add(PekodexFilterOption.fromJson(item));
        }
      }
    }
    return PekodexFilterDefinition(
      id: json['id']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      type: json['type']?.toString() ?? 'select',
      defaultValue: json['default'],
      defaultAscending: json['defaultAscending'] == true,
      options: options,
    );
  }

  final String id;
  final String label;

  /// One of: `sort`, `select`, `checkbox`, `tristate_group`, `text`.
  final String type;
  final Object? defaultValue;
  final bool defaultAscending;
  final List<PekodexFilterOption> options;
}

/// Runtime filter selection passed by callers to `search()`.
class PekodexSearchOptions {
  const PekodexSearchOptions({
    this.page = 1,
    this.cursor,
    this.language,
    this.sortBy,
    this.sortOrder,
    this.selects = const {},
    this.flags = const {},
    this.includedTags = const [],
    this.excludedTags = const [],
    this.preferences = const {},
  });

  final int page;
  final String? cursor;
  final String? language;
  final String? sortBy;
  final String? sortOrder;
  final Map<String, String> selects;
  final Map<String, bool> flags;
  final List<String> includedTags;
  final List<String> excludedTags;
  final Map<String, Object?> preferences;
}
