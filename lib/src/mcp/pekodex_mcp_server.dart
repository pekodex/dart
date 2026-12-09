import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pekodex/src/http/pekodex_http_client.dart';
import 'package:pekodex/src/manifest/manifest_loader.dart';
import 'package:pekodex/src/manifest/manifest_validator.dart';
import 'package:pekodex/src/tools/live_tester.dart';
import 'package:pekodex/src/tools/site_inspector.dart';
import 'package:pekodex/src/tools/site_prober.dart';
import 'package:pekodex/src/tools/source_doc_generator.dart';

/// Pure-Dart stdio MCP server exposing Pekodex's deterministic inspection, probing,
/// validation, live testing, and documentation tools to AI clients.
class PekodexMcpServer {
  PekodexMcpServer({
    this.httpClient,
    this.defaultPresetsDirectory = 'sources/presets',
  });

  final PekodexHttpClient? httpClient;
  final String defaultPresetsDirectory;

  static const _prettyJson = JsonEncoder.withIndent('  ');

  /// Runs the JSON-RPC 2.0 loop over stdin/stdout until EOF.
  Future<void> serveStdio({
    Stream<String>? inputLines,
    StringSink? output,
  }) async {
    final lines =
        inputLines ??
        stdin.transform(utf8.decoder).transform(const LineSplitter());
    final out = output ?? stdout;

    await for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      Map<String, dynamic> message;
      try {
        final decoded = jsonDecode(line);
        if (decoded is! Map<String, dynamic>) continue;
        message = decoded;
      } on FormatException catch (e) {
        out.writeln(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': null,
            'error': {'code': -32700, 'message': 'Parse error: ${e.message}'},
          }),
        );
        continue;
      }

      final response = await handleRequest(message);
      if (response != null) {
        out.writeln(jsonEncode(response));
      }
    }
  }

  /// Handles a single JSON-RPC 2.0 MCP message and returns the response map
  /// (or `null` for notifications).
  Future<Map<String, dynamic>?> handleRequest(
    Map<String, dynamic> message,
  ) async {
    final method = message['method']?.toString() ?? '';
    final id = message['id'];
    final params = (message['params'] as Map<String, dynamic>?) ?? const {};

    // Notifications (no id) require no response.
    if (id == null && method.startsWith('notifications/')) {
      return null;
    }

    try {
      final Object result = switch (method) {
        'initialize' => {
          'protocolVersion': '2024-11-05',
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': 'peko', 'version': '0.1.0'},
        },
        'ping' => <String, Object?>{},
        'tools/list' => {'tools': _toolDefinitions()},
        'tools/call' => await _callTool(
          params['name']?.toString() ?? '',
          (params['arguments'] as Map<String, dynamic>?) ?? const {},
        ),
        _ => throw _McpRpcError(-32601, 'Method not found: $method'),
      };

      if (id == null) return null;
      return {'jsonrpc': '2.0', 'id': id, 'result': result};
    } on _McpRpcError catch (e) {
      if (id == null) return null;
      return {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': e.code, 'message': e.message},
      };
    } on Object catch (e) {
      if (id == null) return null;
      return {
        'jsonrpc': '2.0',
        'id': id,
        'error': {'code': -32603, 'message': e.toString()},
      };
    }
  }

  Future<Map<String, Object?>> _callTool(
    String name,
    Map<String, dynamic> args,
  ) async {
    try {
      return switch (name) {
        'inspect_site' => await _toolInspectSite(args),
        'probe_selector' => await _toolProbeSelector(args),
        'validate_manifest' => _toolValidateManifest(args),
        'test_manifest_live' => await _toolTestManifestLive(args),
        'generate_source_doc' => _toolGenerateSourceDoc(args),
        _ => _errorContent('Unknown tool: $name'),
      };
    } on Object catch (e) {
      return _errorContent(e.toString());
    }
  }

  Future<Map<String, Object?>> _toolInspectSite(
    Map<String, dynamic> args,
  ) async {
    final url = args['url']?.toString().trim() ?? '';
    if (url.isEmpty) return _errorContent('Missing required argument "url".');
    final headers = _stringMap(args['headers']);
    final report = await PekodexSiteInspector.inspect(
      url,
      httpClient: httpClient,
      headers: headers,
    );
    return _textContent(_prettyJson.convert(report.toJson()));
  }

  Future<Map<String, Object?>> _toolProbeSelector(
    Map<String, dynamic> args,
  ) async {
    final url = args['url']?.toString().trim() ?? '';
    final expression = args['expression']?.toString().trim() ?? '';
    if (url.isEmpty || expression.isEmpty) {
      return _errorContent(
        'Missing required arguments "url" and "expression".',
      );
    }
    final result = await PekodexSiteProber.probeUrl(
      url: url,
      expression: expression,
      responseType: args['responseType']?.toString() ?? 'html',
      method: args['method']?.toString() ?? 'GET',
      headers: _stringMap(args['headers']),
      limit: (args['limit'] as num?)?.toInt() ?? 5,
      httpClient: httpClient,
    );
    return _textContent(_prettyJson.convert(result.toJson()));
  }

  Map<String, Object?> _toolValidateManifest(Map<String, dynamic> args) {
    final path = args['path']?.toString().trim();
    final manifestJson = args['manifestJson']?.toString().trim();
    final presetsDir =
        args['presetsDirectory']?.toString().trim() ?? defaultPresetsDirectory;

    final PekodexValidationResult result;
    if (path != null && path.isNotEmpty) {
      result = PekodexManifestValidator.validateFile(
        path,
        presetsDirectory: presetsDir,
      );
    } else if (manifestJson != null && manifestJson.isNotEmpty) {
      final decoded = jsonDecode(manifestJson) as Map<String, dynamic>;
      result = PekodexManifestValidator.validateMap(
        decoded,
        resolvePreset: (ref) => _resolvePresetFromDisk(ref, presetsDir),
      );
    } else {
      return _errorContent('Provide either "path" or "manifestJson".');
    }

    return _textContent(
      _prettyJson.convert({
        'isValid': result.isValid,
        'sourceId': result.sourceId,
        'errors': result.errors
            .map((e) => e.toString())
            .toList(growable: false),
        'warnings': result.warnings
            .map((w) => w.toString())
            .toList(growable: false),
      }),
      isError: !result.isValid,
    );
  }

  Future<Map<String, Object?>> _toolTestManifestLive(
    Map<String, dynamic> args,
  ) async {
    final path = args['path']?.toString().trim();
    final manifestJson = args['manifestJson']?.toString().trim();
    final language = args['language']?.toString().trim();
    final presetsDir =
        args['presetsDirectory']?.toString().trim() ?? defaultPresetsDirectory;
    final checkImageHead = args['checkImageHead'] != false;

    final LiveTestReport report;
    if (path != null && path.isNotEmpty) {
      report = await PekodexLiveTester.testFile(
        path,
        presetsDirectory: presetsDir,
        language: (language != null && language.isNotEmpty) ? language : null,
        httpClient: httpClient,
        checkImageHead: checkImageHead,
      );
    } else if (manifestJson != null && manifestJson.isNotEmpty) {
      final manifest = PekodexManifestLoader.parseString(
        manifestJson,
        resolvePreset: (ref) => _resolvePresetFromDisk(ref, presetsDir),
      );
      report = await PekodexLiveTester.testManifest(
        manifest,
        language: (language != null && language.isNotEmpty) ? language : null,
        httpClient: httpClient,
        checkImageHead: checkImageHead,
      );
    } else {
      return _errorContent('Provide either "path" or "manifestJson".');
    }

    return _textContent(
      _prettyJson.convert(report.toJson()),
      isError: !report.passed,
    );
  }

  Map<String, Object?> _toolGenerateSourceDoc(Map<String, dynamic> args) {
    final manifestPath = args['manifestPath']?.toString().trim() ?? '';
    if (manifestPath.isEmpty) {
      return _errorContent('Missing required argument "manifestPath".');
    }
    final outputPath = args['outputPath']?.toString().trim();
    final presetsDir =
        args['presetsDirectory']?.toString().trim() ?? defaultPresetsDirectory;

    final md = PekodexSourceDocGenerator.generateForFile(
      manifestPath,
      outputPath: (outputPath != null && outputPath.isNotEmpty)
          ? outputPath
          : null,
      presetsDirectory: presetsDir,
    );
    return _textContent(md);
  }

  Map<String, dynamic>? _resolvePresetFromDisk(String ref, String presetsDir) {
    final candidates = <String>[
      ref,
      if (!ref.endsWith('.json')) '$ref.json',
      '$presetsDir/$ref',
      if (!ref.endsWith('.json')) '$presetsDir/$ref.json',
      'sources/$ref',
      if (!ref.endsWith('.json')) 'sources/$ref.json',
    ];
    for (final c in candidates) {
      final f = File(c);
      if (f.existsSync()) {
        final decoded = jsonDecode(f.readAsStringSync());
        if (decoded is Map<String, dynamic>) return decoded;
      }
    }
    return null;
  }

  static Map<String, String> _stringMap(Object? raw) {
    if (raw is! Map) return const {};
    return {for (final e in raw.entries) e.key.toString(): e.value.toString()};
  }

  static Map<String, Object?> _textContent(
    String text, {
    bool isError = false,
  }) => {
    'content': [
      {'type': 'text', 'text': text},
    ],
    if (isError) 'isError': true,
  };

  static Map<String, Object?> _errorContent(String message) =>
      _textContent(message, isError: true);

  static List<Map<String, Object?>> _toolDefinitions() => const [
    {
      'name': 'inspect_site',
      'description':
          'Inspect a manga site URL: detect WAF/Cloudflare, fingerprint known CMS themes (Madara, MangaThemesia, ZeistManga, Keyoapp), find embedded JSON/API endpoints, and summarize candidate repeating DOM containers and pagination links.',
      'inputSchema': {
        'type': 'object',
        'required': ['url'],
        'properties': {
          'url': {
            'type': 'string',
            'description': 'Target site URL to inspect.',
          },
          'headers': {
            'type': 'object',
            'description': 'Optional extra HTTP headers.',
          },
        },
      },
    },
    {
      'name': 'probe_selector',
      'description':
          'Test a CSS selector (HTML, supports @attr / ::text / ::ownText / || fallbacks) or JSONPath (JSON) against a live URL and return match counts plus sample extracted values.',
      'inputSchema': {
        'type': 'object',
        'required': ['url', 'expression'],
        'properties': {
          'url': {'type': 'string'},
          'expression': {
            'type': 'string',
            'description': 'CSS selector or JSONPath expression.',
          },
          'responseType': {
            'type': 'string',
            'enum': ['html', 'json'],
            'default': 'html',
          },
          'method': {'type': 'string', 'default': 'GET'},
          'headers': {'type': 'object'},
          'limit': {'type': 'integer', 'default': 5},
        },
      },
    },
    {
      'name': 'validate_manifest',
      'description':
          'Validate a Pekodex v1 source manifest (by file path or raw JSON string) against schema v1 rules, extends inheritance, references, pagination bounds, and template syntax.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'path': {
            'type': 'string',
            'description': 'Path to manifest JSON file.',
          },
          'manifestJson': {
            'type': 'string',
            'description': 'Raw manifest JSON string.',
          },
          'presetsDirectory': {'type': 'string', 'default': 'sources/presets'},
        },
      },
    },
    {
      'name': 'test_manifest_live',
      'description':
          'Run a full chained live test on a Pekodex manifest: popular/latest -> details -> chapters -> pages -> HTTP HEAD check on the first page image using imageHeadersFor().',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'path': {'type': 'string'},
          'manifestJson': {'type': 'string'},
          'language': {'type': 'string'},
          'presetsDirectory': {'type': 'string', 'default': 'sources/presets'},
          'checkImageHead': {'type': 'boolean', 'default': true},
        },
      },
    },
    {
      'name': 'generate_source_doc',
      'description':
          'Generate Markdown documentation for a Pekodex source manifest (and optionally write it to disk).',
      'inputSchema': {
        'type': 'object',
        'required': ['manifestPath'],
        'properties': {
          'manifestPath': {'type': 'string'},
          'outputPath': {'type': 'string'},
          'presetsDirectory': {'type': 'string', 'default': 'sources/presets'},
        },
      },
    },
  ];
}

class _McpRpcError implements Exception {
  const _McpRpcError(this.code, this.message);
  final int code;
  final String message;
}
