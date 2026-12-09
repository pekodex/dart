import 'dart:convert';
import 'dart:io';

import 'package:pekodex/src/engine/pekodex_source.dart';
import 'package:pekodex/src/errors/pekodex_exception.dart';
import 'package:pekodex/src/http/pekodex_http_client.dart';
import 'package:pekodex/src/manifest/manifest_loader.dart';
import 'package:pekodex/src/manifest/source_manifest.dart';

/// Central registry managing loaded presets and declarative [PekodexSource] instances.
class PekodexRegistry {
  PekodexRegistry({PekodexHttpClient? httpClient}) : _httpClient = httpClient;

  final PekodexHttpClient? _httpClient;
  final Map<String, Map<String, dynamic>> _presets = {};
  final Map<String, PekodexSource> _sources = {};

  /// Registers a reusable base preset (e.g. `presets/madara.json`) in memory.
  void registerPresetJson(String presetRef, String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw PekodexManifestException(
        'Preset "$presetRef" must be a JSON object.',
      );
    }
    _presets[presetRef] = decoded;
    if (presetRef.endsWith('.json')) {
      _presets[presetRef.substring(0, presetRef.length - 5)] = decoded;
    }
  }

  /// Registers a source from a raw JSON string, resolving any `"extends"` against
  /// registered presets.
  PekodexSource registerSourceJson(
    String rawJson, {
    String? defaultLanguage,
    Map<String, Object?> defaultPreferences = const {},
  }) {
    final manifest = PekodexManifestLoader.parseString(
      rawJson,
      resolvePreset: _resolvePreset,
    );
    return registerManifest(
      manifest,
      defaultLanguage: defaultLanguage,
      defaultPreferences: defaultPreferences,
    );
  }

  /// Registers an already parsed [SourceManifest].
  PekodexSource registerManifest(
    SourceManifest manifest, {
    String? defaultLanguage,
    Map<String, Object?> defaultPreferences = const {},
  }) {
    final source = PekodexSource(
      manifest: manifest,
      httpClient: _httpClient,
      defaultLanguage: defaultLanguage,
      defaultPreferences: defaultPreferences,
    );
    _sources[manifest.id] = source;
    return source;
  }

  /// Loads all `.json` presets from [presetsDir] (if present) and all `.json` source
  /// manifests from [sourcesDir].
  void loadDirectory(String sourcesDir, {String? presetsDir}) {
    final resolvedPresets = presetsDir ?? '$sourcesDir/presets';
    final presetDirectory = Directory(resolvedPresets);
    if (presetDirectory.existsSync()) {
      for (final entity in presetDirectory.listSync().whereType<File>()) {
        if (!entity.path.endsWith('.json')) continue;
        final name = entity.uri.pathSegments.last;
        registerPresetJson('presets/$name', entity.readAsStringSync());
        registerPresetJson(name, entity.readAsStringSync());
      }
    }

    final dir = Directory(sourcesDir);
    if (!dir.existsSync()) {
      throw PekodexManifestException(
        'Sources directory not found: $sourcesDir',
      );
    }
    for (final entity in dir.listSync().whereType<File>()) {
      if (!entity.path.endsWith('.json')) continue;
      registerSourceJson(entity.readAsStringSync());
    }
  }

  PekodexSource? get(String sourceId) => _sources[sourceId];

  PekodexSource require(String sourceId) {
    final source = _sources[sourceId];
    if (source == null) {
      throw PekodexManifestException(
        'Source not registered: "$sourceId".',
        sourceId: sourceId,
      );
    }
    return source;
  }

  List<PekodexSource> get sources => List.unmodifiable(_sources.values);
  List<String> get sourceIds => List.unmodifiable(_sources.keys);

  /// Finds matching image headers across all registered sources for [imageUrl].
  Map<String, String> imageHeadersFor(String imageUrl) {
    for (final source in _sources.values) {
      final headers = source.imageHeadersFor(imageUrl);
      if (headers.isNotEmpty) return headers;
    }
    return const {};
  }

  void close() {
    for (final source in _sources.values) {
      source.close();
    }
    _httpClient?.close();
  }

  Map<String, dynamic>? _resolvePreset(String ref) {
    return _presets[ref] ??
        _presets['presets/$ref'] ??
        _presets['$ref.json'] ??
        _presets['presets/$ref.json'];
  }
}
