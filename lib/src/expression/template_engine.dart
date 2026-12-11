import 'dart:convert';

import 'package:pekodex/src/expression/json_path.dart';

/// Sentinel indicating a query parameter or body entry should be omitted.
final class PekodexOmit {
  const PekodexOmit._();
  static const PekodexOmit value = PekodexOmit._();
}

/// Deterministic, safe template and expression evaluator for Pekodex manifests.
///
/// Supports:
/// - Interpolation: `"Hello {{name}}"` or standalone `"{{page}}"`
/// - Property lookup & JSONPath: `manga.memo.id`, `$.pagination.page`, `siteLang`
/// - Pipes: `| trim`, `| default('x')`, `| defaultIfBlank(query, 'lastupdate')`,
///   `| omitIfBlank`, `| lower`, `| upper`, `| stripZero`, `| urlEncode`, `| join(',')`
/// - Functions: `join(a, ',')`, `contains(a, b)`, `stripZero(x)`, `trim(x)`,
///   `lower(x)`, `upper(x)`, `len(x)`, `coalesce(a, b, ...)`, `empty(x)`, `notEmpty(x)`
/// - Operators: ternary `cond ? a : b`, `||`, `&&`, `!`, `==`, `!=`, `<`, `<=`, `>`, `>=`,
///   `in`, `not in`, `+`
final class PekodexTemplateEngine {
  const PekodexTemplateEngine._();

  static final RegExp _mustachePattern = RegExp(r'\{\{(.*?)\}\}');
  static final RegExp _validIdentPattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
  static final Map<String, RegExp> _regexCache = {};

  static RegExp _cachedRegExp(String pattern) =>
      _regexCache.putIfAbsent(pattern, () => RegExp(pattern));

  /// Renders a string containing zero or more `{{...}}` placeholders.
  ///
  /// If the entire [template] is a single `{{expr}}` block, returns the raw evaluated
  /// value (which may be a `String`, `num`, `bool`, `List`, `null`, or [PekodexOmit.value]).
  static Object? render(
    String template,
    Map<String, Object?> context, {
    Object? root,
  }) {
    final trimmed = template.trim();
    final matches = _mustachePattern
        .allMatches(trimmed)
        .toList(growable: false);
    if (matches.isEmpty) return template;

    // Single full-expression template preserves typed output (including PekodexOmit / null)
    if (matches.length == 1 &&
        matches.first.start == 0 &&
        matches.first.end == trimmed.length) {
      return evalExpression(matches.first.group(1)!, context, root: root);
    }

    final buffer = StringBuffer();
    var cursor = 0;
    for (final match in matches) {
      buffer.write(trimmed.substring(cursor, match.start));
      final val = evalExpression(match.group(1)!, context, root: root);
      if (val is PekodexOmit) return PekodexOmit.value;
      if (val != null) buffer.write(val);
      cursor = match.end;
    }
    buffer.write(trimmed.substring(cursor));
    return buffer.toString();
  }

  /// Evaluates a boolean predicate expression (e.g. `$.pagination.page < $.pagination.total_pages`).
  static bool evalBool(
    String expression,
    Map<String, Object?> context, {
    Object? root,
  }) {
    final val = evalExpression(expression, context, root: root);
    return isTruthy(val);
  }

  /// Evaluates a standalone expression (without `{{ }}`).
  static Object? evalExpression(
    String expression,
    Map<String, Object?> context, {
    Object? root,
  }) {
    final expr = expression.trim();
    if (expr.isEmpty) return null;

    // Split top-level pipes `|` (ignoring `||` logical OR)
    final pipeParts = _splitTopLevelPipes(expr);
    var value = _evalTernary(pipeParts.first.trim(), context, root);

    for (var i = 1; i < pipeParts.length; i++) {
      value = _applyPipe(value, pipeParts[i].trim(), context, root);
      if (value is PekodexOmit) return PekodexOmit.value;
    }
    return value;
  }

  static Object? _evalTernary(
    String expr,
    Map<String, Object?> context,
    Object? root,
  ) {
    final qIdx = _findTopLevelChar(expr, '?');
    if (qIdx != -1) {
      final cIdx = _findMatchingColon(expr, qIdx + 1);
      if (cIdx != -1) {
        final cond = _evalOr(expr.substring(0, qIdx).trim(), context, root);
        if (isTruthy(cond)) {
          return _evalTernary(
            expr.substring(qIdx + 1, cIdx).trim(),
            context,
            root,
          );
        }
        return _evalTernary(expr.substring(cIdx + 1).trim(), context, root);
      }
    }
    return _evalOr(expr, context, root);
  }

  static Object? _evalOr(
    String expr,
    Map<String, Object?> context,
    Object? root,
  ) {
    final parts = _splitTopLevelOperator(expr, '||');
    if (parts.length > 1) {
      for (final part in parts) {
        final v = _evalAnd(part.trim(), context, root);
        if (isTruthy(v)) return true;
      }
      return false;
    }
    return _evalAnd(expr, context, root);
  }

  static Object? _evalAnd(
    String expr,
    Map<String, Object?> context,
    Object? root,
  ) {
    final parts = _splitTopLevelOperator(expr, '&&');
    if (parts.length > 1) {
      for (final part in parts) {
        final v = _evalComparison(part.trim(), context, root);
        if (!isTruthy(v)) return false;
      }
      return true;
    }
    return _evalComparison(expr, context, root);
  }

  static Object? _evalComparison(
    String expr,
    Map<String, Object?> context,
    Object? root,
  ) {
    for (final op in const [
      '==',
      '!=',
      '<=',
      '>=',
      '<',
      '>',
      ' not in ',
      ' in ',
    ]) {
      final idx = _findTopLevelSubstring(expr, op);
      if (idx != -1) {
        final left = _evalAdditive(
          expr.substring(0, idx).trim(),
          context,
          root,
        );
        final right = _evalAdditive(
          expr.substring(idx + op.length).trim(),
          context,
          root,
        );
        return _compare(left, right, op.trim());
      }
    }
    return _evalAdditive(expr, context, root);
  }

  static Object? _evalAdditive(
    String expr,
    Map<String, Object?> context,
    Object? root,
  ) {
    final plusParts = _splitTopLevelOperator(expr, '+');
    if (plusParts.length > 1) {
      final evaluated = [
        for (final p in plusParts) _evalAdditive(p.trim(), context, root),
      ];
      final allNums = evaluated.every((v) => v is num);
      if (allNums) {
        num sum = 0;
        for (final v in evaluated) {
          sum += v as num;
        }
        return sum;
      }
      return evaluated.map((v) => v?.toString() ?? '').join();
    }
    final minusParts = _splitTopLevelOperator(expr, ' - ');
    if (minusParts.length > 1) {
      final evaluated = [
        for (final p in minusParts)
          _evalMultiplicative(p.trim(), context, root),
      ];
      final first = _toNum(evaluated.first);
      if (first != null) {
        num acc = first;
        for (var i = 1; i < evaluated.length; i++) {
          acc -= _toNum(evaluated[i]) ?? 0;
        }
        return acc;
      }
    }
    return _evalMultiplicative(expr, context, root);
  }

  static Object? _evalMultiplicative(
    String expr,
    Map<String, Object?> context,
    Object? root,
  ) {
    final mulParts = _splitTopLevelOperator(expr, ' * ');
    if (mulParts.length > 1) {
      num acc = 1;
      for (final p in mulParts) {
        acc *= _toNum(_evalUnary(p.trim(), context, root)) ?? 0;
      }
      return acc;
    }
    return _evalUnary(expr, context, root);
  }

  static Object? _evalUnary(
    String expr,
    Map<String, Object?> context,
    Object? root,
  ) {
    if (expr.startsWith('!') && !expr.startsWith('!=')) {
      return !isTruthy(_evalUnary(expr.substring(1).trim(), context, root));
    }
    return _evalPrimary(expr, context, root);
  }

  static Object? _evalPrimary(
    String expr,
    Map<String, Object?> context,
    Object? root,
  ) {
    if (expr.isEmpty) return null;

    // Parenthesized expression
    if (expr.startsWith('(') &&
        expr.endsWith(')') &&
        _isSingleParenGroup(expr)) {
      return evalExpression(
        expr.substring(1, expr.length - 1),
        context,
        root: root,
      );
    }

    // String literal
    if ((expr.startsWith("'") && expr.endsWith("'")) ||
        (expr.startsWith('"') && expr.endsWith('"'))) {
      return _unescapeString(expr.substring(1, expr.length - 1));
    }

    // Keywords
    switch (expr) {
      case 'true':
        return true;
      case 'false':
        return false;
      case 'null':
        return null;
      case 'omit':
        return PekodexOmit.value;
    }

    // Numeric literal
    final asInt = int.tryParse(expr);
    if (asInt != null) return asInt;
    final asDouble = double.tryParse(expr);
    if (asDouble != null) return asDouble;

    // Function call: fn(arg1, arg2)
    final parenIdx = expr.indexOf('(');
    if (parenIdx > 0 && expr.endsWith(')')) {
      final fnName = expr.substring(0, parenIdx).trim();
      if (_isValidIdentifier(fnName)) {
        final argsStr = expr.substring(parenIdx + 1, expr.length - 1);
        final args = _splitTopLevelArgs(argsStr)
            .map((a) => evalExpression(a, context, root: root))
            .toList(growable: false);
        return _callFunction(fnName, args);
      }
    }

    // JSONPath lookup against root
    if (expr.startsWith(r'$')) {
      return PekodexJsonPath.evaluate(root ?? context, expr);
    }

    // Dotted variable lookup in context
    return lookupPath(context, expr);
  }

  static Object? _applyPipe(
    Object? value,
    String pipeExpr,
    Map<String, Object?> context,
    Object? root,
  ) {
    String name = pipeExpr;
    List<Object?> args = const [];
    final parenIdx = pipeExpr.indexOf('(');
    if (parenIdx > 0 && pipeExpr.endsWith(')')) {
      name = pipeExpr.substring(0, parenIdx).trim();
      final argsStr = pipeExpr.substring(parenIdx + 1, pipeExpr.length - 1);
      args = _splitTopLevelArgs(argsStr)
          .map((a) => evalExpression(a, context, root: root))
          .toList(growable: false);
    }

    switch (name) {
      case 'trim':
        return value?.toString().trim();
      case 'lower':
      case 'lowercase':
        return value?.toString().toLowerCase();
      case 'upper':
      case 'uppercase':
        return value?.toString().toUpperCase();
      case 'stripZero':
        return stripTrailingZero(value);
      case 'urlEncode':
        return value == null ? null : Uri.encodeComponent(value.toString());
      case 'join':
        final sep = args.isNotEmpty ? args.first?.toString() ?? ',' : ',';
        if (value is List) {
          return value
              .where((e) => e != null && e.toString().isNotEmpty)
              .join(sep);
        }
        return value?.toString() ?? '';
      case 'default':
        if (_isBlank(value)) {
          return args.isNotEmpty ? args.first : null;
        }
        return value;
      case 'defaultIfBlank':
        // {{sortBy | defaultIfBlank(query, 'lastupdate')}}
        // If current value is blank AND first arg is blank, use second arg; otherwise keep current value (or omit)
        if (!_isBlank(value)) return value;
        final guard = args.isNotEmpty ? args[0] : null;
        final fallback = args.length > 1 ? args[1] : null;
        return _isBlank(guard) ? fallback : PekodexOmit.value;
      case 'omitIfBlank':
        return _isBlank(value) ? PekodexOmit.value : value;
      case 'first':
        if (value is List) return value.isEmpty ? null : value.first;
        return value;
      case 'regexReplace':
        if (value == null || args.isEmpty) return value;
        final pattern = args[0]?.toString() ?? '';
        if (pattern.isEmpty) return value;
        final replacement = args.length > 1 ? (args[1]?.toString() ?? '') : '';
        try {
          return value.toString().replaceAll(_cachedRegExp(pattern), replacement);
        } on FormatException {
          return value;
        }
      case 'json':
        return jsonEncode(value);
      default:
        return value;
    }
  }

  static Object? _callFunction(String name, List<Object?> args) {
    switch (name) {
      case 'join':
        final list = args.isNotEmpty ? args[0] : null;
        final sep = args.length > 1 ? args[1]?.toString() ?? ',' : ',';
        if (list is List) {
          return list
              .where((e) => e != null && e.toString().isNotEmpty)
              .join(sep);
        }
        return list?.toString() ?? '';
      case 'contains':
        if (args.length < 2) return false;
        final haystack = args[0];
        final needle = args[1];
        if (haystack is List) return haystack.contains(needle);
        if (haystack == null || needle == null) return false;
        final needleStr = needle.toString();
        if (needleStr.isEmpty) return false;
        return haystack.toString().contains(needleStr);
      case 'stripZero':
        return args.isEmpty ? '' : stripTrailingZero(args[0]);
      case 'trim':
        return args.isEmpty ? '' : (args[0]?.toString().trim() ?? '');
      case 'lower':
        return args.isEmpty ? '' : (args[0]?.toString().toLowerCase() ?? '');
      case 'upper':
        return args.isEmpty ? '' : (args[0]?.toString().toUpperCase() ?? '');
      case 'len':
        if (args.isEmpty || args[0] == null) return 0;
        final v = args[0];
        if (v is List) return v.length;
        if (v is Map) return v.length;
        return v.toString().length;
      case 'coalesce':
        for (final a in args) {
          if (!_isBlank(a)) return a;
        }
        return null;
      case 'empty':
        return args.isEmpty || _isBlank(args[0]);
      case 'notEmpty':
        return args.isNotEmpty && !_isBlank(args[0]);
      default:
        return null;
    }
  }

  /// Looks up a dotted path like `manga.memo.id` inside [context].
  static Object? lookupPath(Map<String, Object?> context, String path) {
    final parts = path.split('.');
    Object? current = context;
    for (final part in parts) {
      if (current is Map && current.containsKey(part)) {
        current = current[part];
      } else {
        return null;
      }
    }
    return current;
  }

  static bool isTruthy(Object? value) {
    if (value == null || value is PekodexOmit) return false;
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) return value.trim().isNotEmpty;
    if (value is List) return value.isNotEmpty;
    if (value is Map) return value.isNotEmpty;
    return true;
  }

  static bool _isBlank(Object? value) {
    if (value == null || value is PekodexOmit) return true;
    if (value is String) return value.trim().isEmpty;
    if (value is List) return value.isEmpty;
    if (value is Map) return value.isEmpty;
    return false;
  }

  static String stripTrailingZero(Object? value) {
    if (value == null) return '';
    final str = value.toString();
    if (str.endsWith('.0')) return str.substring(0, str.length - 2);
    return str;
  }

  static bool _compare(Object? left, Object? right, String op) {
    switch (op) {
      case '==':
        return _valuesEqual(left, right);
      case '!=':
        return !_valuesEqual(left, right);
      case '<':
      case '<=':
      case '>':
      case '>=':
        final l = _toNum(left);
        final r = _toNum(right);
        if (l == null || r == null) return false;
        return switch (op) {
          '<' => l < r,
          '<=' => l <= r,
          '>' => l > r,
          '>=' => l >= r,
          _ => false,
        };
      case 'in':
        return _containsIn(left, right);
      case 'not in':
        return !_containsIn(left, right);
      default:
        return false;
    }
  }

  static bool _valuesEqual(Object? a, Object? b) {
    if (a == b) return true;
    final na = _toNum(a);
    final nb = _toNum(b);
    if (na != null && nb != null) return na == nb;
    if (a != null && b != null) return a.toString() == b.toString();
    return false;
  }

  static bool _containsIn(Object? item, Object? collection) {
    if (item == null || collection == null) return false;
    if (collection is List) {
      final itemStr = item.toString().toLowerCase();
      return collection.any((e) => e?.toString().toLowerCase() == itemStr);
    }
    if (collection is String) {
      return collection.contains(item.toString());
    }
    return false;
  }

  static num? _toNum(Object? v) {
    if (v is num) return v;
    if (v is String) return num.tryParse(v.trim());
    return null;
  }

  static List<String> _splitTopLevelPipes(String expr) {
    final parts = <String>[];
    var depth = 0;
    String? quote;
    var start = 0;
    for (var i = 0; i < expr.length; i++) {
      final ch = expr[i];
      if (quote != null) {
        if (ch == quote && (i == 0 || expr[i - 1] != r'\')) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(' || ch == '[') {
        depth++;
      } else if (ch == ')' || ch == ']') {
        depth--;
      } else if (ch == '|' && depth == 0) {
        final prevPipe = i > 0 && expr[i - 1] == '|';
        final nextPipe = i + 1 < expr.length && expr[i + 1] == '|';
        if (!prevPipe && !nextPipe) {
          parts.add(expr.substring(start, i));
          start = i + 1;
        }
      }
    }
    parts.add(expr.substring(start));
    return parts;
  }

  static List<String> _splitTopLevelOperator(String expr, String op) {
    final parts = <String>[];
    var depth = 0;
    String? quote;
    var start = 0;
    for (var i = 0; i <= expr.length - op.length; i++) {
      final ch = expr[i];
      if (quote != null) {
        if (ch == quote && (i == 0 || expr[i - 1] != r'\')) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(' || ch == '[') {
        depth++;
      } else if (ch == ')' || ch == ']') {
        depth--;
      } else if (depth == 0 && expr.startsWith(op, i)) {
        parts.add(expr.substring(start, i));
        i += op.length - 1;
        start = i + 1;
      }
    }
    parts.add(expr.substring(start));
    return parts;
  }

  static List<String> _splitTopLevelArgs(String argsStr) {
    if (argsStr.trim().isEmpty) return const [];
    final parts = <String>[];
    var depth = 0;
    String? quote;
    var start = 0;
    for (var i = 0; i < argsStr.length; i++) {
      final ch = argsStr[i];
      if (quote != null) {
        if (ch == quote && (i == 0 || argsStr[i - 1] != r'\')) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(' || ch == '[') {
        depth++;
      } else if (ch == ')' || ch == ']') {
        depth--;
      } else if (ch == ',' && depth == 0) {
        parts.add(argsStr.substring(start, i).trim());
        start = i + 1;
      }
    }
    parts.add(argsStr.substring(start).trim());
    return parts;
  }

  static int _findTopLevelChar(String expr, String target) {
    var depth = 0;
    String? quote;
    for (var i = 0; i < expr.length; i++) {
      final ch = expr[i];
      if (quote != null) {
        if (ch == quote && (i == 0 || expr[i - 1] != r'\')) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(' || ch == '[') {
        depth++;
      } else if (ch == ')' || ch == ']') {
        depth--;
      } else if (ch == target && depth == 0) {
        return i;
      }
    }
    return -1;
  }

  static int _findMatchingColon(String expr, int start) {
    var depth = 0;
    var ternaryDepth = 0;
    String? quote;
    for (var i = start; i < expr.length; i++) {
      final ch = expr[i];
      if (quote != null) {
        if (ch == quote && (i == 0 || expr[i - 1] != r'\')) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(' || ch == '[') {
        depth++;
      } else if (ch == ')' || ch == ']') {
        depth--;
      } else if (depth == 0) {
        if (ch == '?') {
          ternaryDepth++;
        } else if (ch == ':') {
          if (ternaryDepth == 0) return i;
          ternaryDepth--;
        }
      }
    }
    return -1;
  }

  static int _findTopLevelSubstring(String expr, String needle) {
    var depth = 0;
    String? quote;
    for (var i = 0; i <= expr.length - needle.length; i++) {
      final ch = expr[i];
      if (quote != null) {
        if (ch == quote && (i == 0 || expr[i - 1] != r'\')) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(' || ch == '[') {
        depth++;
      } else if (ch == ')' || ch == ']') {
        depth--;
      } else if (depth == 0 && expr.startsWith(needle, i)) {
        // Avoid matching `<` or `>` inside `<=`, `>=`
        if ((needle == '<' || needle == '>') &&
            i + 1 < expr.length &&
            expr[i + 1] == '=') {
          continue;
        }
        return i;
      }
    }
    return -1;
  }

  static bool _isSingleParenGroup(String expr) {
    var depth = 0;
    String? quote;
    for (var i = 0; i < expr.length; i++) {
      final ch = expr[i];
      if (quote != null) {
        if (ch == quote && (i == 0 || expr[i - 1] != r'\')) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') {
        quote = ch;
      } else if (ch == '(') {
        depth++;
      } else if (ch == ')') {
        depth--;
        if (depth == 0 && i < expr.length - 1) return false;
      }
    }
    return depth == 0;
  }

  static bool _isValidIdentifier(String s) => _validIdentPattern.hasMatch(s);

  static String _unescapeString(String s) {
    return s
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\t', '\t')
        .replaceAll(r'\"', '"')
        .replaceAll(r"\'", "'")
        .replaceAll(r'\\', r'\');
  }
}
