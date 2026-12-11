import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

/// Extracts elements, text, and attributes from HTML documents/fragments using CSS selectors.
///
/// Selector syntax extensions:
/// - `css.selector` -> trimmed text content of first match
/// - `css.selector::text` -> trimmed text content
/// - `css.selector::ownText` -> direct text nodes of the element (excluding children)
/// - `css.selector::html` -> inner HTML
/// - `css.selector@attr` -> attribute value (e.g., `a@href`, `img@data-src`)
/// - `@attr` / `::text` / `::html` -> applies directly to the current element
/// - `exprA || exprB` -> fallback chain returning the first non-empty value
final class PekodexHtmlExtractor {
  const PekodexHtmlExtractor._();

  static Document parseDocument(String html) => html_parser.parse(html);

  /// Selects all matching child elements under [node] (a [Document] or [Element]).
  static List<Element> selectElements(Object node, String selector) {
    final trimmed = selector.trim();
    if (trimmed.isEmpty) return const [];

    // Support fallback selectors separated by `||`
    for (final candidate in _splitFallbacks(trimmed)) {
      final matches = _querySelectorAll(node, candidate);
      if (matches.isNotEmpty) return matches;
    }
    return const [];
  }

  /// Extracts a single string value from [node] using [expression].
  static String? extractValue(Object node, String expression) {
    for (final candidate in _splitFallbacks(expression)) {
      final value = _extractSingle(node, candidate);
      if (value != null && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return null;
  }

  /// Extracts a list of string values from all matched elements under [node].
  static List<String> extractValues(Object node, String expression) {
    for (final candidate in _splitFallbacks(expression)) {
      final parsed = _parseExpression(candidate);
      final elements = parsed.selector.isEmpty
          ? (node is Element ? <Element>[node] : const <Element>[])
          : _querySelectorAll(node, parsed.selector);
      if (elements.isEmpty) continue;

      final results = <String>[];
      for (final el in elements) {
        final v = _readFromElement(el, parsed.mode, parsed.attribute);
        if (v != null && v.trim().isNotEmpty) {
          results.add(v.trim());
        }
      }
      if (results.isNotEmpty) return results;
    }
    return const [];
  }

  /// Returns true if [selector] matches at least one element under [node].
  static bool exists(Object node, String selector) {
    return selectElements(node, selector).isNotEmpty;
  }

  static String? _extractSingle(Object node, String expression) {
    final parsed = _parseExpression(expression);
    final Element? target;
    if (parsed.selector.isEmpty) {
      target = node is Element
          ? node
          : (node is Document ? node.documentElement : null);
    } else {
      target = _querySelector(node, parsed.selector);
    }
    if (target == null) return null;
    return _readFromElement(target, parsed.mode, parsed.attribute);
  }

  static String? _readFromElement(
    Element element,
    _ReadMode mode,
    String? attribute,
  ) {
    return switch (mode) {
      _ReadMode.text => element.text,
      _ReadMode.ownText =>
        element.nodes.whereType<Text>().map((t) => t.text).join(' '),
      _ReadMode.html => element.innerHtml,
      _ReadMode.attribute =>
        attribute == null ? null : element.attributes[attribute],
    };
  }

  static Element? _querySelector(Object node, String selector) {
    try {
      if (node is Document) return node.querySelector(selector);
      if (node is Element) return node.querySelector(selector);
    } on Object {
      return null;
    }
    return null;
  }

  static List<Element> _querySelectorAll(Object node, String selector) {
    try {
      if (node is Document) return node.querySelectorAll(selector);
      if (node is Element) return node.querySelectorAll(selector);
    } on Object {
      return const [];
    }
    return const [];
  }

  static final Map<String, List<String>> _fallbackCache = {};
  static final Map<String, _ParsedHtmlExpr> _exprCache = {};

  static List<String> _splitFallbacks(String expression) {
    return _fallbackCache.putIfAbsent(
      expression,
      () => expression
          .split('||')
          .map((part) => part.trim())
          .where((part) => part.isNotEmpty)
          .toList(growable: false),
    );
  }

  static _ParsedHtmlExpr _parseExpression(String raw) {
    return _exprCache.putIfAbsent(raw, () => _parseExpressionUncached(raw));
  }

  static _ParsedHtmlExpr _parseExpressionUncached(String raw) {
    final expr = raw.trim();
    if (expr.endsWith('::ownText')) {
      return _ParsedHtmlExpr(
        expr.substring(0, expr.length - 9).trim(),
        _ReadMode.ownText,
        null,
      );
    }
    if (expr.endsWith('::text')) {
      return _ParsedHtmlExpr(
        expr.substring(0, expr.length - 6).trim(),
        _ReadMode.text,
        null,
      );
    }
    if (expr.endsWith('::html')) {
      return _ParsedHtmlExpr(
        expr.substring(0, expr.length - 6).trim(),
        _ReadMode.html,
        null,
      );
    }

    // Check trailing `@attr` outside attribute brackets `[...]`
    final atIndex = _lastTopLevelAt(expr);
    if (atIndex != -1) {
      final selector = expr.substring(0, atIndex).trim();
      final attr = expr.substring(atIndex + 1).trim();
      if (attr.isNotEmpty) {
        return _ParsedHtmlExpr(selector, _ReadMode.attribute, attr);
      }
    }

    return _ParsedHtmlExpr(expr, _ReadMode.text, null);
  }

  static int _lastTopLevelAt(String expr) {
    var bracketDepth = 0;
    for (var i = expr.length - 1; i >= 0; i--) {
      final ch = expr[i];
      if (ch == ']') {
        bracketDepth++;
      } else if (ch == '[') {
        bracketDepth--;
      } else if (ch == '@' && bracketDepth == 0) {
        return i;
      }
    }
    return -1;
  }
}

enum _ReadMode { text, ownText, html, attribute }

final class _ParsedHtmlExpr {
  const _ParsedHtmlExpr(this.selector, this.mode, this.attribute);
  final String selector;
  final _ReadMode mode;
  final String? attribute;
}
