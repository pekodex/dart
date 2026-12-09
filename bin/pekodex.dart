import 'dart:convert';
import 'dart:io';

import 'package:pekodex/pekodex.dart';

const _prettyJson = JsonEncoder.withIndent('  ');

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.first == '--help' || args.first == '-h') {
    _printUsage();
    exit(0);
  }

  final command = args.first;
  final rest = args.sublist(1);

  switch (command) {
    case 'validate':
      exit(_runValidate(rest));
    case 'generate':
      exit(_runGenerate(rest));
    case 'inspect':
      exit(await _runInspect(rest));
    case 'probe':
      exit(await _runProbe(rest));
    case 'test-live':
      exit(await _runTestLive(rest));
    case 'doc':
      exit(_runDoc(rest));
    case 'mcp':
      await PekodexMcpServer().serveStdio();
      exit(0);
    default:
      stderr.writeln('Unknown command: $command');
      _printUsage();
      exit(64);
  }
}

void _printUsage() {
  stdout.writeln('''
peko — Declarative manga source CLI & MCP Server

Usage:
  peko validate <file_or_dir...> [--presets <dir>]
      Validate one or more Pekodex v1 source manifests (files or directories).

  peko generate [options]
      Generate lean manifests extending theme presets from data/sources-health.json.
      --health <path>        Path to sources-health.json (default: data/sources-health.json)
      --out <dir>            Output directory (default: sources/generated)
      --themes <csv>         Comma-separated themes (default: madara,mangathemesia)
      --safe-only            Exclude NSFW sources
      --up-only              Include only "up" sources (exclude "up_protected")

  peko inspect <url> [--header "Key: Value"]
      Inspect a site URL: detect WAF, fingerprint CMS theme, discover APIs and candidate DOM containers.

  peko probe <url> --selector "<css>" | --jsonpath "<path>" [options]
      Test a CSS selector or JSONPath live and return match count + sample values.
      --method <verb>        HTTP method (default: GET)
      --limit <n>            Max sample values (default: 5)
      --header "Key: Value"  Optional HTTP header (repeatable)

  peko test-live <manifest.json> [options]
      Run chained live verification: popular/latest -> details -> chapters -> pages -> image HEAD.
      --lang <code>          Override language
      --presets <dir>        Presets directory
      --no-image-head        Skip HTTP HEAD check on first page image
      --write-doc <path>     Write Markdown doc including live test results
      --json                 Output raw JSON report

  peko doc <manifest.json> [--out <path>] [--presets <dir>]
      Generate Markdown documentation for a manifest.

  peko mcp
      Start the stdio MCP server exposing inspect_site, probe_selector,
      validate_manifest, test_manifest_live, and generate_source_doc.
''');
}

int _runValidate(List<String> args) {
  String? presetsDir;
  final targets = <String>[];

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--presets' && i + 1 < args.length) {
      presetsDir = args[++i];
    } else if (!arg.startsWith('-')) {
      targets.add(arg);
    }
  }

  if (targets.isEmpty) {
    targets.add('sources');
  }

  final files = <File>[];
  for (final target in targets) {
    final type = FileSystemEntity.typeSync(target);
    if (type == FileSystemEntityType.file) {
      files.add(File(target));
    } else if (type == FileSystemEntityType.directory) {
      for (final entity in Directory(target).listSync(recursive: true)) {
        if (entity is File && entity.path.endsWith('.json')) {
          files.add(entity);
        }
      }
    } else {
      stderr.writeln('Path not found: $target');
      return 1;
    }
  }

  files.sort((a, b) => a.path.compareTo(b.path));
  if (files.isEmpty) {
    stderr.writeln('No JSON manifest files found.');
    return 1;
  }

  var passed = 0;
  var failed = 0;
  var warningCount = 0;

  for (final file in files) {
    final result = PekodexManifestValidator.validateFile(
      file.path,
      presetsDirectory: presetsDir,
    );
    warningCount += result.warnings.length;
    if (result.isValid) {
      passed++;
      for (final w in result.warnings) {
        stdout.writeln('WARN  ${file.path} -> $w');
      }
    } else {
      failed++;
      stderr.writeln('FAIL  ${file.path}');
      for (final issue in result.issues) {
        stderr.writeln('      $issue');
      }
    }
  }

  stdout.writeln(
    'Validated ${files.length} manifest(s): $passed passed, $failed failed, $warningCount warning(s).',
  );
  return failed == 0 ? 0 : 1;
}

int _runGenerate(List<String> args) {
  var healthPath = 'data/sources-health.json';
  var outDir = 'sources/generated';
  var themes = {'madara', 'mangathemesia'};
  var includeNsfw = true;
  var includeProtected = true;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--health' && i + 1 < args.length) {
      healthPath = args[++i];
    } else if (arg == '--out' && i + 1 < args.length) {
      outDir = args[++i];
    } else if (arg == '--themes' && i + 1 < args.length) {
      themes = args[++i]
          .split(',')
          .map((s) => s.trim().toLowerCase())
          .where((s) => s.isNotEmpty)
          .toSet();
    } else if (arg == '--safe-only') {
      includeNsfw = false;
    } else if (arg == '--up-only') {
      includeProtected = false;
    }
  }

  try {
    final report = PekodexMultisrcGenerator.generate(
      MultisrcGenerateOptions(
        healthFilePath: healthPath,
        outputDir: outDir,
        themes: themes,
        includeNsfw: includeNsfw,
        includeProtected: includeProtected,
      ),
    );

    stdout.writeln(
      'Scanned ${report.totalScanned} extension(s) from $healthPath',
    );
    stdout.writeln(
      'Generated ${report.totalGenerated} manifest(s) in $outDir:',
    );
    for (final entry in report.generatedByTheme.entries) {
      stdout.writeln('  - ${entry.key}: ${entry.value}');
    }
    return 0;
  } on Object catch (e) {
    stderr.writeln('Generation failed: $e');
    return 1;
  }
}

Future<int> _runInspect(List<String> args) async {
  String? url;
  final headers = <String, String>{};

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--header' && i + 1 < args.length) {
      _parseHeader(args[++i], headers);
    } else if (!arg.startsWith('-') && url == null) {
      url = arg;
    }
  }

  if (url == null || url.isEmpty) {
    stderr.writeln('Usage: peko inspect <url> [--header "Key: Value"]');
    return 64;
  }

  try {
    final report = await PekodexSiteInspector.inspect(url, headers: headers);
    stdout.writeln(_prettyJson.convert(report.toJson()));
    return 0;
  } on Object catch (e) {
    stderr.writeln('Inspect failed: $e');
    return 1;
  }
}

Future<int> _runProbe(List<String> args) async {
  String? url;
  String? expression;
  var responseType = 'html';
  var method = 'GET';
  var limit = 5;
  final headers = <String, String>{};

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--selector' && i + 1 < args.length) {
      expression = args[++i];
      responseType = 'html';
    } else if (arg == '--jsonpath' && i + 1 < args.length) {
      expression = args[++i];
      responseType = 'json';
    } else if (arg == '--method' && i + 1 < args.length) {
      method = args[++i].toUpperCase();
    } else if (arg == '--limit' && i + 1 < args.length) {
      limit = int.tryParse(args[++i]) ?? 5;
    } else if (arg == '--header' && i + 1 < args.length) {
      _parseHeader(args[++i], headers);
    } else if (!arg.startsWith('-') && url == null) {
      url = arg;
    }
  }

  if (url == null || expression == null || expression.isEmpty) {
    stderr.writeln(
      'Usage: peko probe <url> --selector "<css>" | --jsonpath "<path>" [--limit 5]',
    );
    return 64;
  }

  try {
    final result = await PekodexSiteProber.probeUrl(
      url: url,
      expression: expression,
      responseType: responseType,
      method: method,
      headers: headers,
      limit: limit,
    );
    stdout.writeln(_prettyJson.convert(result.toJson()));
    return 0;
  } on Object catch (e) {
    stderr.writeln('Probe failed: $e');
    return 1;
  }
}

Future<int> _runTestLive(List<String> args) async {
  String? manifestPath;
  String? language;
  String? presetsDir;
  String? writeDocPath;
  var checkImageHead = true;
  var asJson = false;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--lang' && i + 1 < args.length) {
      language = args[++i];
    } else if (arg == '--presets' && i + 1 < args.length) {
      presetsDir = args[++i];
    } else if (arg == '--write-doc' && i + 1 < args.length) {
      writeDocPath = args[++i];
    } else if (arg == '--no-image-head') {
      checkImageHead = false;
    } else if (arg == '--json') {
      asJson = true;
    } else if (!arg.startsWith('-') && manifestPath == null) {
      manifestPath = arg;
    }
  }

  if (manifestPath == null || manifestPath.isEmpty) {
    stderr.writeln(
      'Usage: peko test-live <manifest.json> [--lang pt-BR] [--json]',
    );
    return 64;
  }

  final report = await PekodexLiveTester.testFile(
    manifestPath,
    presetsDirectory: presetsDir,
    language: language,
    checkImageHead: checkImageHead,
  );

  if (writeDocPath != null && writeDocPath.isNotEmpty) {
    PekodexSourceDocGenerator.generateForFile(
      manifestPath,
      outputPath: writeDocPath,
      presetsDirectory: presetsDir,
      liveReport: report,
    );
  }

  if (asJson) {
    stdout.writeln(_prettyJson.convert(report.toJson()));
  } else {
    stdout.writeln(
      '${report.sourceName} (${report.sourceId}) — ${report.baseUrl}',
    );
    for (final step in report.steps) {
      final tag = step.ok ? 'PASS' : 'FAIL';
      final msg = step.ok ? (step.summary ?? '') : (step.error ?? '');
      stdout.writeln(
        '  [$tag] ${step.step.padRight(10)} (${step.elapsedMs}ms) $msg',
      );
    }
    stdout.writeln('Result: ${report.passed ? "PASSED" : "FAILED"}');
  }

  return report.passed ? 0 : 1;
}

int _runDoc(List<String> args) {
  String? manifestPath;
  String? outputPath;
  String? presetsDir;

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--out' && i + 1 < args.length) {
      outputPath = args[++i];
    } else if (arg == '--presets' && i + 1 < args.length) {
      presetsDir = args[++i];
    } else if (!arg.startsWith('-') && manifestPath == null) {
      manifestPath = arg;
    }
  }

  if (manifestPath == null || manifestPath.isEmpty) {
    stderr.writeln('Usage: peko doc <manifest.json> [--out <path>]');
    return 64;
  }

  try {
    final md = PekodexSourceDocGenerator.generateForFile(
      manifestPath,
      outputPath: outputPath,
      presetsDirectory: presetsDir,
    );
    if (outputPath != null) {
      stdout.writeln('Documentation written to $outputPath');
    } else {
      stdout.writeln(md);
    }
    return 0;
  } on Object catch (e) {
    stderr.writeln('Doc generation failed: $e');
    return 1;
  }
}

void _parseHeader(String raw, Map<String, String> out) {
  final idx = raw.indexOf(':');
  if (idx <= 0) return;
  final k = raw.substring(0, idx).trim();
  final v = raw.substring(idx + 1).trim();
  if (k.isNotEmpty) out[k] = v;
}
