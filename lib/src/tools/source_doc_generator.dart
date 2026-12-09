import 'dart:io';

import 'package:pekodex/src/manifest/manifest_loader.dart';
import 'package:pekodex/src/manifest/source_manifest.dart';
import 'package:pekodex/src/tools/live_tester.dart';

/// Generates concise Markdown documentation for a Pekodex source manifest.
final class PekodexSourceDocGenerator {
  const PekodexSourceDocGenerator._();

  static String generateMarkdown(
    SourceManifest manifest, {
    LiveTestReport? liveReport,
  }) {
    final buf = StringBuffer()
      ..writeln('# ${manifest.name} (`${manifest.id}`)')
      ..writeln()
      ..writeln('- **Base URL:** `${manifest.baseUrl}`');

    if (manifest.mirrors.isNotEmpty) {
      buf.writeln(
        '- **Mirrors:** ${manifest.mirrors.map((m) => '`$m`').join(', ')}',
      );
    }

    buf
      ..writeln('- **Idiomas:** ${manifest.languages.join(', ')}')
      ..writeln('- **Classificação:** `${manifest.contentWarning}`')
      ..writeln('- **Rate limit:** ${manifest.http.rateLimitPerSecond} req/s')
      ..writeln();

    buf
      ..writeln('## Operações suportadas')
      ..writeln()
      ..writeln('| Operação | Método | Tipo | Paginação |')
      ..writeln('| --- | --- | --- | --- |');

    for (final entry in manifest.operations.entries) {
      final op = entry.value;
      final method = op.delegateTo != null
          ? 'delegate → `${op.delegateTo}`'
          : op.method;
      final respType = op.delegateTo != null ? '-' : op.responseType;
      final pag = op.pagination?.enabled == true
          ? 'auto (max ${op.pagination!.maxPages})'
          : (op.hasNextPage != null || op.hasNextSelector != null
                ? 'manual'
                : '-');
      buf.writeln('| `${entry.key}` | $method | `$respType` | $pag |');
    }

    if (manifest.imageHeaders.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('## Headers de imagem')
        ..writeln();
      for (final rule in manifest.imageHeaders) {
        final hosts = rule.hostSuffixes.isEmpty
            ? '*'
            : rule.hostSuffixes.join(', ');
        final hdrs = rule.headers.entries
            .map((e) => '`${e.key}: ${e.value}`')
            .join(', ');
        buf.writeln('- **$hosts**: $hdrs');
      }
    }

    if (manifest.filters.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('## Filtros declarados')
        ..writeln();
      for (final f in manifest.filters) {
        buf.writeln('- `${f.id}` (${f.type}): ${f.label}');
      }
    }

    if (liveReport != null) {
      buf
        ..writeln()
        ..writeln('## Última verificação ao vivo')
        ..writeln()
        ..writeln(
          'Status geral: **${liveReport.passed ? "PASSOU" : "FALHOU"}**',
        )
        ..writeln()
        ..writeln('| Etapa | Status | Tempo | Resumo |')
        ..writeln('| --- | --- | --- | --- |');
      for (final step in liveReport.steps) {
        final status = step.ok ? 'OK' : 'FAIL';
        final detail = step.ok ? (step.summary ?? '-') : (step.error ?? 'Erro');
        buf.writeln(
          '| `${step.step}` | $status | ${step.elapsedMs}ms | $detail |',
        );
      }
    }

    return buf.toString();
  }

  static String generateForFile(
    String manifestPath, {
    String? outputPath,
    String? presetsDirectory,
    LiveTestReport? liveReport,
  }) {
    final manifest = PekodexManifestLoader.loadFile(
      manifestPath,
      presetsDirectory: presetsDirectory,
    );
    final markdown = generateMarkdown(manifest, liveReport: liveReport);
    if (outputPath != null && outputPath.isNotEmpty) {
      final outFile = File(outputPath);
      outFile.parent.createSync(recursive: true);
      outFile.writeAsStringSync(markdown);
    }
    return markdown;
  }
}
