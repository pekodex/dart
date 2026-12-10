<!-- pekodex:header:start -->
<div align="center">
  <img src="assets/logo.png" alt="Pekodex Dart" width="140" />

  <h1>Pekodex Dart</h1>

  <p><strong>Official pure-Dart runtime, CLI, and MCP server for the Pekodex v1 declarative manga scraping engine.</strong></p>

  <p>
    <a href="https://pub.dev/packages/pekodex"><img src="https://img.shields.io/pub/v/pekodex?style=flat-square&logo=dart&color=0175C2" alt="pub package" /></a>
    <a href="https://github.com/pekodex/dart/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/pekodex/dart/ci.yml?branch=main&style=flat-square&label=CI" alt="CI" /></a>
    <a href="https://github.com/pekodex/spec"><img src="https://img.shields.io/badge/Pekodex-v1-2EA44F?style=flat-square" alt="Pekodex v1" /></a>
    <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" /></a>
  </p>

  <p>
    <a href="https://github.com/pekodex/spec">Spec</a> ·
    <a href="https://github.com/pekodex/sources">Sources</a> ·
    <a href="https://github.com/pekodex/go">Go</a> ·
    <a href="https://github.com/pekodex/dart"><strong>Dart</strong></a>
  </p>
</div>
<!-- pekodex:header:end -->

## Features

- Pure Dart (`package:pekodex`) with zero Flutter SDK dependency — runs on Android, iOS, macOS, Windows, Linux, and server-side Dart.
- Full Pekodex v1 parity with [`pekodex/go`](https://github.com/pekodex/go): recursive `extends` preset inheritance, JSONPath, HTML/CSS selectors (`::text`, `::attr(...)`, `::html`), template expressions, transforms, per-host rate limiting, WAF detection, `strictJsonContentType`, `preferHttp1`, automatic chapter pagination, and pluggable `PekodexHttpClient` (e.g. Dio or `package:http`).
- Normalized metadata models including `MangaStatus`, `ContentRating`, `MangaDemographic`, `originalLanguage`, and `availableLanguages`.
- Includes manifest validator, live tester, site inspector/prober, doc generator, CLI (`peko`), and MCP server utilities.

## Installation

```bash
dart pub add pekodex
```

Or add it manually to your `pubspec.yaml`:

```yaml
dependencies:
  pekodex: ^0.1.0
```

## Usage

```dart
import 'package:pekodex/pekodex.dart';

Future<void> main() async {
  final manifest = PekodexManifestLoader.loadFile('sources/mangaball.json');
  final source = PekodexSource(manifest: manifest, defaultLanguage: 'pt-BR');
  try {
    final popular = await source.popular(page: 1);
    for (final manga in popular.items) {
      print('${manga.title} -> ${manga.url}');
    }
  } finally {
    source.close();
  }
}
```

See [`example/pekodex_example.dart`](./example/pekodex_example.dart) for a complete runnable example.

## CLI

Activate globally to use the `peko` command-line tool:

```bash
dart pub global activate pekodex
peko --help
```

## Testing & Conformance

```bash
dart pub get
dart analyze
PEKODEX_SPEC_DIR=../spec dart test --exclude-tags live
```

<!-- pekodex:footer:start -->
## Ecosystem

| Repository | Description |
| --- | --- |
| [`pekodex/spec`](https://github.com/pekodex/spec) | Language-agnostic specification, JSON Schema & Golden Conformance Suite |
| [`pekodex/sources`](https://github.com/pekodex/sources) | Official catalog of declarative source manifests, presets & AI tooling |
| [`pekodex/go`](https://github.com/pekodex/go) | Official Go runtime, single-binary `pekodex` CLI & MCP server |
| [`pekodex/dart`](https://github.com/pekodex/dart) | Official pure-Dart runtime, `peko` CLI & MCP server for Flutter and Dart |

## License

MIT — see [`LICENSE`](./LICENSE).

<div align="center">
  <sub>Part of the <a href="https://github.com/pekodex"><strong>Pekodex</strong></a> ecosystem · Built for Kiwi Mangá</sub>
</div>
<!-- pekodex:footer:end -->
