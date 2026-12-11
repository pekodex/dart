## 0.4.0

- Added universal multilingual date parser (`PekodexDateParser`) backing `PekodexTransforms.parseDate`, supporting ISO-8601, Unix epochs (numeric and string), numeric slash/dot/dash/CJK dates with configurable `dateOrder` (`dmy` / `mdy`), localized month names across English, Portuguese, Spanish, French, German, Italian, and Russian, optional trailing times, and multilingual relative time expressions.
- Added `regex` transform alias for `regexExtract` so manifests declaring `"op": "regex"` extract capture groups consistently.
- Added `spec/v1/client_contract.json` `dateParsing` vector tests and Steward client contract rules.

## 0.3.0

- Added `PekodexCacheHint` manifest parsing (`operations.<op>.cache`) and `RequestMetadata` / `canonicalCacheKey` (`v1|<sourceId>|<operation>|<METHOD>|<normalizedUrl>|<bodyHash>`) generation matching the Pekodex v1 client contract.
- Added composable `SingleflightPekodexHttpClient` (concurrent read-only request coalescing) and `CachingPekodexHttpClient` (in-memory TTL, stale-while-revalidate, and conditional HTTP 304 ETag/Last-Modified revalidation).
- Added single-parse HTML/JSON response handling, memoized JSONPath/HTML/template expressions, 8 KB prefix-bounded WAF scanning, incremental chapter pagination stop, mirror failover, and `Retry-After` rate-limit backoff.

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
