## 0.2.0

- Added `externalIds` (`Map<String, String>`) to `PekodexManga` for cross-source catalog deduplication (extracted from object paths such as `$.attributes.links` or `externalIds.<namespace>` map entries).
- Added origin-aware URL resolution for multi-mirror sources and improved NovelCool compatibility.

## 0.1.0

- Initial release of `pekodex`, the official pure-Dart runtime for the Pekodex v1 declarative scraping specification.
- Added `PekodexManifestLoader` with recursive `extends` preset inheritance and deep-merging.
- Added `PekodexSource` supporting `popular`, `latest`, `search`, `details`, `chapters` (with automatic pagination and `ensure` prerequisites), and `pages` operations.
- Added JSONPath, HTML/CSS selector extraction (`::text`, `::attr(...)`, `::html`), template expressions, transforms, per-host rate limiting, WAF detection, `strictJsonContentType`, and `preferHttp1` support.
- Added normalized manga metadata models including `MangaStatus`, `ContentRating`, `MangaDemographic`, `originalLanguage`, and `availableLanguages`.
- Added pluggable `PekodexHttpClient` interface with `DefaultPekodexHttpClient` implementation.
- Added authoring and verification utilities (`PekodexManifestValidator`, `PekodexLiveTester`, `PekodexSiteInspector`, `PekodexSiteProber`, `PekodexSourceDocGenerator`, and `PekodexMcpServer`).
- Exposed the `peko` CLI executable (`bin/pekodex.dart`).
