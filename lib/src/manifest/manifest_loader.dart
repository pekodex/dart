import 'dart:convert';
import 'dart:io';

import 'package:pekodex/src/errors/pekodex_exception.dart';
import 'package:pekodex/src/manifest/source_manifest.dart';

/// Resolver callback used to fetch base preset JSON maps when a manifest declares `"extends"`.
typedef PresetResolver = Map<String, dynamic>? Function(String presetRef);

/// Loads and validates [SourceManifest] instances with recursive `extends` preset inheritance.
final class PekodexManifestLoader {
  const PekodexManifestLoader._();

  /// Parses a manifest from a JSON string, optionally resolving `"extends"` via [resolvePreset].
  static SourceManifest parseString(
    String rawJson, {
    PresetResolver? resolvePreset,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      throw PekodexManifestException(
        'Invalid JSON manifest: ${e.message}',
        cause: e,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const PekodexManifestException(
        'Root of manifest JSON must be an object.',
      );
    }
    return parseMap(decoded, resolvePreset: resolvePreset);
  }

  /// Parses a manifest from a decoded JSON map, merging any `"extends"` base presets.
  static SourceManifest parseMap(
    Map<String, dynamic> raw, {
    PresetResolver? resolvePreset,
  }) {
    final resolved = _resolveInheritance(raw, resolvePreset, <String>{});
    return SourceManifest.fromJson(resolved);
  }

  /// Loads a manifest from a local file, automatically resolving relative `"extends"` paths
  /// against the file's directory or [presetsDirectory].
  static SourceManifest loadFile(String filePath, {String? presetsDirectory}) {
    final file = File(filePath);
    if (!file.existsSync()) {
      throw PekodexManifestException('Manifest file not found: $filePath');
    }
    final parentDir = file.parent.path;
    return parseString(
      file.readAsStringSync(),
      resolvePreset: (ref) => _loadPresetFile(ref, parentDir, presetsDirectory),
    );
  }

  static Map<String, dynamic>? _loadPresetFile(
    String ref,
    String relativeDir,
    String? presetsDirectory,
  ) {
    final candidates = <String>[
      '$relativeDir/$ref',
      if (!ref.endsWith('.json')) '$relativeDir/$ref.json',
      if (presetsDirectory != null) '$presetsDirectory/$ref',
      if (presetsDirectory != null && !ref.endsWith('.json'))
        '$presetsDirectory/$ref.json',
    ];
    for (final path in candidates) {
      final f = File(path);
      if (f.existsSync()) {
        final decoded = jsonDecode(f.readAsStringSync());
        if (decoded is Map<String, dynamic>) return decoded;
      }
    }
    return null;
  }

  static Map<String, dynamic> _resolveInheritance(
    Map<String, dynamic> child,
    PresetResolver? resolvePreset,
    Set<String> visited,
  ) {
    final parentRef = child['extends']?.toString().trim();
    if (parentRef == null || parentRef.isEmpty) {
      return child;
    }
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

    final resolvedBase = _resolveInheritance(baseRaw, resolvePreset, visited);
    final merged = deepMerge(resolvedBase, child);
    merged.remove('extends');
    return merged;
  }

  /// Deep-merges two JSON maps. Maps merge recursively; lists and scalars in [override] replace [base].
  static Map<String, dynamic> deepMerge(
    Map<String, dynamic> base,
    Map<String, dynamic> override,
  ) {
    final out = <String, dynamic>{...base};
    for (final entry in override.entries) {
      final key = entry.key;
      final newVal = entry.value;
      final oldVal = out[key];
      if (oldVal is Map<String, dynamic> && newVal is Map<String, dynamic>) {
        out[key] = deepMerge(oldVal, newVal);
      } else {
        out[key] = newVal;
      }
    }
    return out;
  }
}
