# Pekodex Dart (`dart`)

Official pure-Dart runtime for the [**Pekodex v1**](https://github.com/pekodex/spec) declarative manga scraping engine — designed for Flutter apps, Dart backends, and CLI tooling.

## Features

- Pure Dart (`package:pekodex`) with zero Flutter SDK dependency — runs on Android, iOS, macOS, Windows, Linux, and server-side Dart.
- Full Pekodex v1 parity with [`pekodex/go`](https://github.com/pekodex/go): recursive `extends` preset inheritance, JSONPath, HTML/CSS selectors (`::text`, `::attr(...)`, `::html`), template expressions, transforms, per-host rate limiting, WAF detection, `strictJsonContentType`, automatic chapter pagination, and pluggable `PekodexHttpClient` (e.g. Dio or `package:http`).
- Includes manifest validator, live tester, site inspector/prober, doc generator, and MCP server utilities.

## Usage

```yaml
dependencies:
  pekodex:
    git:
      url: https://github.com/pekodex/dart.git
```

```dart
import 'package:pekodex/pekodex.dart';

final manifest = await PekodexManifestLoader.loadFile('sources/mangaball.json');
final source = PekodexSource(manifest: manifest, defaultLanguage: 'pt-BR');
final popular = await source.popular(page: 1);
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
