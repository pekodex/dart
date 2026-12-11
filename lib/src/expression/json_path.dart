/// Deterministic, lightweight JSONPath evaluator for Pekodex manifests.
///
/// Supports:
/// - `$` (root value)
/// - `$.field.nested`
/// - `$.items[*]` and `$.items[*].name`
/// - `$.items[0]` and `$.items[-1]`
/// - Bracketed keys like `$['foo-bar']` or `$["foo.bar"]`
final class PekodexJsonPath {
  const PekodexJsonPath._();

  static final RegExp _tokenPattern = RegExp(
    r"""\.([A-Za-z0-9_\-]+)|\[(\*\s*|\?\(@\.[A-Za-z0-9_\-]+\s*(?:==|!=)\s*(?:'[^']*'|"[^"]*")\)|-?\d+|'[^']*'|"[^"]*")\]""",
  );

  static final RegExp _filterPattern = RegExp(
    r"""^\?\(@\.([A-Za-z0-9_\-]+)\s*(==|!=)\s*(?:'([^']*)'|"([^"]*)")\)$""",
  );

  static final Map<String, _CompiledJsonPath> _pathCache = {};

  static _CompiledJsonPath _compile(String trimmed) {
    final cached = _pathCache[trimmed];
    if (cached != null) return cached;

    final normalized = trimmed.startsWith(r'$')
        ? trimmed.substring(1)
        : '.$trimmed';
    final segments = <_PathSegment>[];

    for (final match in _tokenPattern.allMatches(normalized)) {
      final dotKey = match.group(1);
      final bracket = match.group(2)?.trim();
      if (dotKey != null) {
        segments.add(_KeySegment(dotKey));
      } else if (bracket != null) {
        if (bracket == '*') {
          segments.add(const _WildcardSegment());
        } else if (bracket.startsWith('?(')) {
          final fm = _filterPattern.firstMatch(bracket);
          if (fm != null) {
            segments.add(
              _FilterSegment(
                field: fm.group(1)!,
                equals: fm.group(2) == '==',
                value: fm.group(3) ?? fm.group(4) ?? '',
              ),
            );
          }
        } else if ((bracket.startsWith("'") && bracket.endsWith("'")) ||
            (bracket.startsWith('"') && bracket.endsWith('"'))) {
          segments.add(_KeySegment(bracket.substring(1, bracket.length - 1)));
        } else {
          final index = int.tryParse(bracket);
          if (index != null) {
            segments.add(_IndexSegment(index));
          }
        }
      }
    }

    final compiled = _CompiledJsonPath(
      segments: List<_PathSegment>.unmodifiable(segments),
      hasWildcard: segments.any(
        (s) => s is _WildcardSegment || s is _FilterSegment,
      ),
    );
    _pathCache[trimmed] = compiled;
    return compiled;
  }

  /// Evaluates [path] against [root] and returns either a single value or a `List`
  /// when a wildcard `[*]` or filter `[?(@.k=='v')]` is present.
  static Object? evaluate(Object? root, String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed == r'$') return root;

    final compiled = _compile(trimmed);
    final segments = compiled.segments;
    if (segments.isEmpty) return null;
    final hasWildcard = compiled.hasWildcard;
    var current = <Object?>[root];

    for (final segment in segments) {
      final next = <Object?>[];
      for (final node in current) {
        if (node == null) continue;
        switch (segment) {
          case _KeySegment(:final key):
            if (node is Map && node.containsKey(key)) {
              next.add(node[key]);
            }
          case _IndexSegment(:final index):
            if (node is List && node.isNotEmpty) {
              final resolved = index < 0 ? node.length + index : index;
              if (resolved >= 0 && resolved < node.length) {
                next.add(node[resolved]);
              }
            }
          case _WildcardSegment():
            if (node is List) {
              next.addAll(node);
            } else if (node is Map) {
              next.addAll(node.values);
            }
          case _FilterSegment(:final field, :final equals, :final value):
            if (node is List) {
              for (final item in node) {
                if (item is Map) {
                  final actual = item[field]?.toString();
                  final matches = actual == value;
                  if (equals ? matches : !matches) {
                    next.add(item);
                  }
                }
              }
            }
        }
      }
      current = next;
      if (current.isEmpty) break;
    }

    if (hasWildcard) return current;
    return current.isEmpty ? null : current.first;
  }

  /// Evaluates [path] and always returns a list of matched values.
  static List<Object?> evaluateList(Object? root, String path) {
    final result = evaluate(root, path);
    if (result == null) return const [];
    if (result is List) return result;
    return [result];
  }
}

final class _CompiledJsonPath {
  const _CompiledJsonPath({
    required this.segments,
    required this.hasWildcard,
  });

  final List<_PathSegment> segments;
  final bool hasWildcard;
}

sealed class _PathSegment {
  const _PathSegment();
}

final class _KeySegment extends _PathSegment {
  const _KeySegment(this.key);
  final String key;
}

final class _IndexSegment extends _PathSegment {
  const _IndexSegment(this.index);
  final int index;
}

final class _WildcardSegment extends _PathSegment {
  const _WildcardSegment();
}

final class _FilterSegment extends _PathSegment {
  const _FilterSegment({
    required this.field,
    required this.equals,
    required this.value,
  });

  final String field;
  final bool equals;
  final String value;
}
