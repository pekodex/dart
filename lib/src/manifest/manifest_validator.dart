import 'dart:convert';
import 'dart:io';

import 'package:pekodex/src/errors/pekodex_exception.dart';
import 'package:pekodex/src/manifest/manifest_loader.dart';

enum PekodexValidationSeverity { error, warning }

class PekodexValidationIssue {
  const PekodexValidationIssue({
    required this.severity,
    required this.path,
    required this.message,
  });

  final PekodexValidationSeverity severity;
  final String path;
  final String message;

  @override
  String toString() => '[${severity.name.toUpperCase()}] $path: $message';
}

class PekodexValidationResult {
  const PekodexValidationResult({
    required this.issues,
    this.sourcePath,
    this.sourceId,
  });

  final String? sourcePath;
  final String? sourceId;
  final List<PekodexValidationIssue> issues;

  List<PekodexValidationIssue> get errors => issues
      .where((i) => i.severity == PekodexValidationSeverity.error)
      .toList(growable: false);

  List<PekodexValidationIssue> get warnings => issues
      .where((i) => i.severity == PekodexValidationSeverity.warning)
      .toList(growable: false);

  bool get isValid => errors.isEmpty;
}

/// Validates Pekodex v1 source manifests (schema fields, `extends` resolution,
/// operation contracts, references, pagination bounds, and template syntax).
final class PekodexManifestValidator {
  const PekodexManifestValidator._();

  static final RegExp _idPattern = RegExp(r'^[a-z0-9][a-z0-9._-]*$');
  static const Set<String> _validMethods = {
    'GET',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
  };
  static const Set<String> _validResponseTypes = {'json', 'html'};
  static const Set<String> _validContentWarnings = {'SAFE', 'MIXED', 'NSFW'};
  static const Set<String> _validBodyTypes = {'none', 'json', 'form', 'text'};
  static const List<String> _requiredCoreOps = ['details', 'chapters', 'pages'];
  static const List<String> _listingOps = ['popular', 'latest', 'search'];

  /// Validates a manifest JSON file from disk, resolving relative `extends` presets.
  static PekodexValidationResult validateFile(
    String filePath, {
    String? presetsDirectory,
  }) {
    final file = File(filePath);
    if (!file.existsSync()) {
      return PekodexValidationResult(
        sourcePath: filePath,
        issues: [
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: r'$',
            message: 'File not found: $filePath',
          ),
        ],
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(file.readAsStringSync());
    } on FormatException catch (e) {
      return PekodexValidationResult(
        sourcePath: filePath,
        issues: [
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: r'$',
            message: 'Invalid JSON syntax: ${e.message}',
          ),
        ],
      );
    }

    if (decoded is! Map<String, dynamic>) {
      return PekodexValidationResult(
        sourcePath: filePath,
        issues: const [
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: r'$',
            message: 'Root of manifest JSON must be an object.',
          ),
        ],
      );
    }

    final parentDir = file.parent.path;
    return validateMap(
      decoded,
      sourcePath: filePath,
      resolvePreset: (ref) {
        final candidates = <String>[
          '$parentDir/$ref',
          if (!ref.endsWith('.json')) '$parentDir/$ref.json',
          if (presetsDirectory != null) '$presetsDirectory/$ref',
          if (presetsDirectory != null && !ref.endsWith('.json'))
            '$presetsDirectory/$ref.json',
        ];
        for (final path in candidates) {
          final f = File(path);
          if (f.existsSync()) {
            final presetDecoded = jsonDecode(f.readAsStringSync());
            if (presetDecoded is Map<String, dynamic>) return presetDecoded;
          }
        }
        return null;
      },
    );
  }

  /// Validates an in-memory decoded JSON map (including `extends` inheritance if present).
  static PekodexValidationResult validateMap(
    Map<String, dynamic> raw, {
    PresetResolver? resolvePreset,
    String? sourcePath,
  }) {
    final issues = <PekodexValidationIssue>[];
    final rawId = raw['id']?.toString().trim();

    // 1. Resolve inheritance (`extends`) and verify parseability
    Map<String, dynamic> resolved;
    try {
      resolved = _resolveInheritanceMap(raw, resolvePreset, <String>{});
    } on PekodexManifestException catch (e) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: 'extends',
          message: e.message,
        ),
      );
      return PekodexValidationResult(
        sourcePath: sourcePath,
        sourceId: rawId,
        issues: issues,
      );
    }

    final id = resolved['id']?.toString().trim() ?? '';
    final name = resolved['name']?.toString().trim() ?? '';
    final baseUrl = resolved['baseUrl']?.toString().trim() ?? '';
    final schemaVersion = resolved['schemaVersion'];

    // 2. Top-level required fields
    if (schemaVersion is! int || schemaVersion != 1) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: 'schemaVersion',
          message: 'Expected integer schemaVersion 1, got "$schemaVersion".',
        ),
      );
    }

    if (id.isEmpty) {
      issues.add(
        const PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: 'id',
          message: 'Missing required field "id".',
        ),
      );
    } else if (!_idPattern.hasMatch(id)) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: 'id',
          message:
              'Invalid id "$id". Expected lowercase slug matching ${_idPattern.pattern}.',
        ),
      );
    }

    if (name.isEmpty) {
      issues.add(
        const PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: 'name',
          message: 'Missing required field "name".',
        ),
      );
    }

    if (!_isValidHttpUrl(baseUrl)) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: 'baseUrl',
          message:
              'Invalid or missing baseUrl "$baseUrl" (expected http:// or https:// URI).',
        ),
      );
    }

    if (resolved['mirrors'] != null) {
      if (resolved['mirrors'] is! List) {
        issues.add(
          const PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: 'mirrors',
            message: 'Expected "mirrors" to be an array of URLs.',
          ),
        );
      } else {
        final mirrors = resolved['mirrors'] as List;
        for (var i = 0; i < mirrors.length; i++) {
          final m = mirrors[i]?.toString().trim() ?? '';
          if (!_isValidHttpUrl(m)) {
            issues.add(
              PekodexValidationIssue(
                severity: PekodexValidationSeverity.error,
                path: 'mirrors[$i]',
                message: 'Invalid mirror URL "$m".',
              ),
            );
          }
        }
      }
    }

    final cw = resolved['contentWarning']?.toString();
    if (cw != null && !_validContentWarnings.contains(cw)) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: 'contentWarning',
          message:
              'Invalid contentWarning "$cw". Expected one of $_validContentWarnings.',
        ),
      );
    }

    // 3. Validate webUrls template syntax
    if (resolved['webUrls'] is Map) {
      for (final entry in (resolved['webUrls'] as Map).entries) {
        _checkTemplateBalance(entry.value, 'webUrls.${entry.key}', issues);
      }
    }

    // 4. Validate operations
    final rawOps = resolved['operations'];
    if (rawOps is! Map<String, dynamic> || rawOps.isEmpty) {
      issues.add(
        const PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: 'operations',
          message:
              'Manifest must declare at least one operation in "operations".',
        ),
      );
    } else {
      for (final reqOp in _requiredCoreOps) {
        if (!rawOps.containsKey(reqOp)) {
          issues.add(
            PekodexValidationIssue(
              severity: PekodexValidationSeverity.error,
              path: 'operations.$reqOp',
              message: 'Missing required core operation "$reqOp".',
            ),
          );
        }
      }

      final hasAnyListing = _listingOps.any(rawOps.containsKey);
      if (!hasAnyListing) {
        issues.add(
          const PekodexValidationIssue(
            severity: PekodexValidationSeverity.warning,
            path: 'operations',
            message:
                'Manifest defines none of popular/latest/search listing operations.',
          ),
        );
      }

      for (final entry in rawOps.entries) {
        final opName = entry.key;
        final opRaw = entry.value;
        final opPath = 'operations.$opName';

        if (opRaw is! Map<String, dynamic>) {
          issues.add(
            PekodexValidationIssue(
              severity: PekodexValidationSeverity.error,
              path: opPath,
              message: 'Operation "$opName" must be a JSON object.',
            ),
          );
          continue;
        }

        _validateOperation(opName, opRaw, rawOps, issues);
      }
    }

    // 5. Final parse smoke test through SourceManifest.fromJson
    if (issues.every((i) => i.severity != PekodexValidationSeverity.error)) {
      try {
        PekodexManifestLoader.parseMap(raw, resolvePreset: resolvePreset);
      } on PekodexManifestException catch (e) {
        issues.add(
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: r'$',
            message: 'Loader parse failed: ${e.message}',
          ),
        );
      }
    }

    return PekodexValidationResult(
      sourcePath: sourcePath,
      sourceId: id.isEmpty ? rawId : id,
      issues: issues,
    );
  }

  static void _validateOperation(
    String opName,
    Map<String, dynamic> op,
    Map<String, dynamic> allOps,
    List<PekodexValidationIssue> issues,
  ) {
    final opPath = 'operations.$opName';
    final delegateTo = op['delegateTo']?.toString().trim();
    if (delegateTo != null && delegateTo.isNotEmpty) {
      if (delegateTo == opName) {
        issues.add(
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: '$opPath.delegateTo',
            message: 'Operation "$opName" cannot delegate to itself.',
          ),
        );
      } else if (!allOps.containsKey(delegateTo)) {
        issues.add(
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: '$opPath.delegateTo',
            message: 'Delegated target operation "$delegateTo" does not exist.',
          ),
        );
      }
      return;
    }

    final method = (op['method']?.toString() ?? 'GET').toUpperCase();
    if (!_validMethods.contains(method)) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: '$opPath.method',
          message: 'Unsupported HTTP method "$method".',
        ),
      );
    }

    final path = op['path']?.toString().trim() ?? '';
    if (path.isEmpty) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: '$opPath.path',
          message: 'Operation "$opName" is missing a non-empty "path".',
        ),
      );
    } else {
      _checkTemplateBalance(path, '$opPath.path', issues);
    }

    final responseType = (op['responseType']?.toString() ?? 'json')
        .toLowerCase();
    if (!_validResponseTypes.contains(responseType)) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: '$opPath.responseType',
          message:
              'Invalid responseType "$responseType" (expected "json" or "html").',
        ),
      );
    }

    final bodyType = op['bodyType']?.toString().toLowerCase();
    if (bodyType != null && !_validBodyTypes.contains(bodyType)) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: '$opPath.bodyType',
          message: 'Invalid bodyType "$bodyType".',
        ),
      );
    }

    final map = op['map'];
    if (map is! Map || map.isEmpty) {
      issues.add(
        PekodexValidationIssue(
          severity: PekodexValidationSeverity.error,
          path: '$opPath.map',
          message: 'Operation "$opName" must define a non-empty "map" object.',
        ),
      );
    } else {
      _checkTemplateBalance(map, '$opPath.map', issues);
    }

    if (op['query'] != null) {
      _checkTemplateBalance(op['query'], '$opPath.query', issues);
    }
    if (op['headers'] != null) {
      _checkTemplateBalance(op['headers'], '$opPath.headers', issues);
    }
    if (op['body'] != null) {
      _checkTemplateBalance(op['body'], '$opPath.body', issues);
    }
    if (op['items'] != null) {
      _checkTemplateBalance(op['items'], '$opPath.items', issues);
    }

    // Validate `ensure`
    if (op['ensure'] is List) {
      final list = op['ensure'] as List;
      for (var i = 0; i < list.length; i++) {
        final step = list[i];
        if (step is! Map) {
          issues.add(
            PekodexValidationIssue(
              severity: PekodexValidationSeverity.error,
              path: '$opPath.ensure[$i]',
              message: 'Each ensure step must be an object.',
            ),
          );
          continue;
        }
        final ifMissing = step['ifMissing']?.toString().trim() ?? '';
        final run = step['run']?.toString().trim() ?? '';
        if (ifMissing.isEmpty) {
          issues.add(
            PekodexValidationIssue(
              severity: PekodexValidationSeverity.error,
              path: '$opPath.ensure[$i].ifMissing',
              message: 'Missing "ifMissing" path.',
            ),
          );
        }
        if (run.isEmpty || !allOps.containsKey(run)) {
          issues.add(
            PekodexValidationIssue(
              severity: PekodexValidationSeverity.error,
              path: '$opPath.ensure[$i].run',
              message: 'Referenced ensure operation "$run" does not exist.',
            ),
          );
        }
      }
    }

    // Validate `pagination`
    if (op['pagination'] is Map) {
      final pag = op['pagination'] as Map;
      final maxPages = pag['maxPages'];
      if (maxPages != null &&
          (maxPages is! num || maxPages < 1 || maxPages > 200)) {
        issues.add(
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: '$opPath.pagination.maxPages',
            message: 'maxPages must be an integer between 1 and 200.',
          ),
        );
      }
      final startPage = pag['startPage'];
      if (startPage != null && (startPage is! num || startPage < 0)) {
        issues.add(
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: '$opPath.pagination.startPage',
            message: 'startPage must be >= 0.',
          ),
        );
      }
      final pageSize = pag['pageSize'];
      if (pageSize != null && (pageSize is! num || pageSize < 0)) {
        issues.add(
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: '$opPath.pagination.pageSize',
            message: 'pageSize must be >= 0.',
          ),
        );
      }
      final enabled = pag['enabled'] != false;
      final hasContinuation = [
        pag['hasNextPage'],
        pag['hasNextSelector'],
        pag['nextUrlSelector'],
        pag['nextUrlPath'],
        op['hasNextPage'],
        op['hasNextSelector'],
      ].any((v) => v != null && v.toString().trim().isNotEmpty);
      if (enabled && !hasContinuation) {
        issues.add(
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.warning,
            path: '$opPath.pagination',
            message:
                'Pagination is enabled but no hasNextPage/hasNextSelector/nextUrlSelector/nextUrlPath is configured.',
          ),
        );
      }
    }
  }

  static void _checkTemplateBalance(
    Object? value,
    String path,
    List<PekodexValidationIssue> issues,
  ) {
    if (value is String) {
      final opens = '{{'.allMatches(value).length;
      final closes = '}}'.allMatches(value).length;
      if (opens != closes) {
        issues.add(
          PekodexValidationIssue(
            severity: PekodexValidationSeverity.error,
            path: path,
            message: 'Unbalanced template braces "{{ ... }}" in "$value".',
          ),
        );
      }
    } else if (value is Map) {
      for (final entry in value.entries) {
        _checkTemplateBalance(entry.value, '$path.${entry.key}', issues);
      }
    } else if (value is List) {
      for (var i = 0; i < value.length; i++) {
        _checkTemplateBalance(value[i], '$path[$i]', issues);
      }
    }
  }

  static bool _isValidHttpUrl(String value) {
    if (value.isEmpty) return false;
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static Map<String, dynamic> _resolveInheritanceMap(
    Map<String, dynamic> child,
    PresetResolver? resolvePreset,
    Set<String> visited,
  ) {
    final parentRef = child['extends']?.toString().trim();
    if (parentRef == null || parentRef.isEmpty) return child;
    if (!visited.add(parentRef)) {
      throw PekodexManifestException(
        'Circular "extends" reference detected: $parentRef',
      );
    }
    if (resolvePreset == null) {
      throw PekodexManifestException(
        'Manifest declares "extends": "$parentRef", but no PresetResolver was provided.',
      );
    }
    final baseRaw = resolvePreset(parentRef);
    if (baseRaw == null) {
      throw PekodexManifestException(
        'Referenced preset not found: "$parentRef".',
      );
    }
    final resolvedBase = _resolveInheritanceMap(
      baseRaw,
      resolvePreset,
      visited,
    );
    final merged = PekodexManifestLoader.deepMerge(resolvedBase, child);
    merged.remove('extends');
    return merged;
  }
}
