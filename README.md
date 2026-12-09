# Pekodex Dart (`pekodex`)

Official pure-Dart runtime for the [**Pekodex v1**](https://github.com/pekodex/spec) declarative manga scraping engine — designed for Flutter apps, Dart backends, and CLI tooling.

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

## Ecosystem

- [`pekodex/spec`](https://github.com/pekodex/spec) — JSON Schema & Golden Conformance Suite
- [`pekodex/sources`](https://github.com/pekodex/sources) — Source manifests & presets
- [`pekodex/go`](https://github.com/pekodex/go) — Official Go runtime, CLI & MCP server

## License

MIT — see [`LICENSE`](./LICENSE).
