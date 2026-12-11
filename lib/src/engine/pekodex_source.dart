import 'dart:async';
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:pekodex/src/errors/pekodex_exception.dart';
import 'package:pekodex/src/expression/html_extractor.dart';
import 'package:pekodex/src/expression/json_path.dart';
import 'package:pekodex/src/expression/template_engine.dart';
import 'package:pekodex/src/expression/transforms.dart';
import 'package:pekodex/src/http/pekodex_http_client.dart';
import 'package:pekodex/src/http/rate_limiter.dart';
import 'package:pekodex/src/manifest/source_manifest.dart';
import 'package:pekodex/src/models/content_rating.dart';
import 'package:pekodex/src/models/manga_demographic.dart';
import 'package:pekodex/src/models/manga_status.dart';
import 'package:pekodex/src/models/pekodex_chapter.dart';
import 'package:pekodex/src/models/pekodex_filter.dart';
import 'package:pekodex/src/models/pekodex_manga.dart';
import 'package:pekodex/src/models/pekodex_page.dart';

/// Executes scraping operations defined in a [SourceManifest].
class PekodexSource {
  PekodexSource({
    required this.manifest,
    PekodexHttpClient? httpClient,
    this.defaultLanguage,
    this.defaultPreferences = const {},
    this.observer,
  }) : _httpClient =
           httpClient ??
           DefaultPekodexHttpClient(
             timeout: Duration(seconds: manifest.http.timeoutSeconds),
             rateLimiter: manifest.http.rateLimitPerSecond > 0
                 ? PekodexRateLimiter(
                     requestsPerSecond: manifest.http.rateLimitPerSecond,
                     onWait: observer?.onRateLimitWait,
                   )
                 : null,
             observer: observer,
           ),
       _ownsHttpClient = httpClient == null;

  final SourceManifest manifest;
  final PekodexHttpClient _httpClient;
  final bool _ownsHttpClient;
  final String? defaultLanguage;
  final Map<String, Object?> defaultPreferences;
  final PekodexObserver? observer;

  String get id => manifest.id;
  String get name => manifest.name;
  String get baseUrl => manifest.baseUrl;
  List<String> get supportedLanguages => manifest.languages;
  List<PekodexFilterDefinition> get filters => manifest.filters;

  /// Fetches the popular manga listing.
  Future<PekodexMangasPage> popular({
    int page = 1,
    String? language,
    Map<String, Object?> preferences = const {},
    PekodexCancelToken? cancelToken,
  }) {
    return _runMangaListOperation(
      'popular',
      query: '',
      options: PekodexSearchOptions(
        page: page,
        language: language,
        preferences: preferences,
      ),
      cancelToken: cancelToken,
    );
  }

  /// Fetches the latest updated manga listing.
  Future<PekodexMangasPage> latest({
    int page = 1,
    String? language,
    Map<String, Object?> preferences = const {},
    PekodexCancelToken? cancelToken,
  }) {
    return _runMangaListOperation(
      'latest',
      query: '',
      options: PekodexSearchOptions(
        page: page,
        language: language,
        preferences: preferences,
      ),
      cancelToken: cancelToken,
    );
  }

  /// Searches the source using [query] and optional declarative [options].
  Future<PekodexMangasPage> search(
    String query, {
    PekodexSearchOptions options = const PekodexSearchOptions(),
    PekodexCancelToken? cancelToken,
  }) {
    return _runMangaListOperation(
      'search',
      query: query,
      options: options,
      cancelToken: cancelToken,
    );
  }

  /// Fetches full metadata details for [manga].
  Future<PekodexManga> details(
    PekodexManga manga, {
    String? language,
    Map<String, Object?> preferences = const {},
    PekodexCancelToken? cancelToken,
  }) async {
    final op = _requireOperation('details');
    final lang = _resolveLanguage(language ?? manga.language);
    final ctx = _baseContext(
      language: lang,
      preferences: preferences,
      extra: {'manga': manga.toContextMap()},
    );

    final reqUri = _buildUri(op.path, op.query, ctx);
    final response = await _sendOperationRequest(
      op,
      operationName: 'details',
      language: lang,
      uri: reqUri,
      ctx: ctx,
      cancelToken: cancelToken,
    );
    final reqOrigin = _requestOrigin(response.finalUri);
    final parsed = _ParsedBody(response.body);
    final extracted = _extractSingleObject(
      op,
      parsed,
      ctx,
      baseUrl: reqOrigin,
    );
    if (extracted == null) {
      throw PekodexExtractionException(
        'Details extraction returned empty result for "${manga.url}".',
      );
    }

    return _buildManga(extracted, language: lang, fallback: manga);
  }

  /// Convenience helper to fetch manga details directly by [url] or [id].
  Future<PekodexManga> detailsByUrl(
    String url, {
    String? id,
    String? language,
    Map<String, Object?> preferences = const {},
    PekodexCancelToken? cancelToken,
  }) {
    return details(
      PekodexManga(
        url: url,
        id: id,
        title: '',
        sourceId: manifest.id,
        language: language,
        memo: {'id': ?id},
      ),
      language: language,
      preferences: preferences,
      cancelToken: cancelToken,
    );
  }

  /// Fetches chapters for [manga], automatically running any `ensure` prerequisites
  /// (for example, resolving `manga.memo.id` via `details` if missing).
  ///
  /// Supports incremental pagination via [stopWhen] (halts fetching further pages
  /// as soon as a chapter matches, e.g. an already-known chapter URL), [maxPages]
  /// (caps pages fetched below the manifest default), and [onPage] (streams each
  /// page's chapters as soon as they arrive).
  Future<List<PekodexChapter>> chapters(
    PekodexManga manga, {
    String? language,
    Set<String> scanlatorBlacklist = const {},
    Map<String, Object?> preferences = const {},
    bool Function(PekodexChapter chapter)? stopWhen,
    int? maxPages,
    void Function(List<PekodexChapter> pageChapters, int pageIndex)? onPage,
    PekodexCancelToken? cancelToken,
  }) async {
    final op = _requireOperation('chapters');
    final lang = _resolveLanguage(language ?? manga.language);
    var resolvedManga = manga;

    // Run `ensure` steps if required fields are missing
    for (final step in op.ensure) {
      cancelToken?.throwIfCancelled();
      final checkCtx = _baseContext(
        language: lang,
        preferences: preferences,
        extra: {'manga': resolvedManga.toContextMap()},
      );
      final existing = PekodexTemplateEngine.lookupPath(
        checkCtx,
        step.ifMissing,
      );
      final missing =
          existing == null || (existing is String && existing.trim().isEmpty);
      if (missing && step.run == 'details') {
        resolvedManga = await details(
          resolvedManga,
          language: lang,
          preferences: preferences,
          cancelToken: cancelToken,
        );
      }
    }

    final normalizedBlacklist = scanlatorBlacklist
        .map((s) => s.trim().toLowerCase())
        .where((s) => s.isNotEmpty)
        .toSet();

    final pag = op.pagination;
    var effectiveMaxPages = (pag != null && pag.enabled)
        ? pag.maxPages.clamp(1, 200)
        : 1;
    if (maxPages != null && maxPages > 0 && maxPages < effectiveMaxPages) {
      effectiveMaxPages = maxPages;
    }
    var page = pag?.startPage ?? 1;
    String? nextUrl;

    final result = <PekodexChapter>[];
    final seenUrls = <String>{};

    for (var fetched = 0; fetched < effectiveMaxPages; fetched++) {
      cancelToken?.throwIfCancelled();
      final offset = (pag != null && pag.pageSize > 0)
          ? (page - pag.startPage) * pag.pageSize
          : 0;
      final ctx = _baseContext(
        language: lang,
        preferences: preferences,
        extra: {
          'manga': resolvedManga.toContextMap(),
          'page': page,
          'offset': offset,
          'nextUrl': nextUrl ?? '',
        },
      );

      final reqUri = nextUrl != null
          ? _resolveTargetUri(nextUrl)
          : _buildUri(op.path, op.query, ctx);
      final response = await _sendOperationRequest(
        op,
        operationName: 'chapters',
        language: lang,
        uri: reqUri,
        ctx: ctx,
        cancelToken: cancelToken,
      );
      final reqOrigin = _requestOrigin(response.finalUri);
      final parsed = _ParsedBody(response.body);
      final rawItems = _extractItemList(op, parsed, ctx, baseUrl: reqOrigin);

      final pageChapters = <PekodexChapter>[];
      var addedThisPage = 0;
      var stopTriggered = false;
      for (final fields in rawItems) {
        final chapter = _buildChapter(fields, language: lang);
        if (chapter == null) continue;
        if (!seenUrls.add(chapter.url)) continue;
        if (normalizedBlacklist.isNotEmpty &&
            chapter.scanlator != null &&
            normalizedBlacklist.contains(
              chapter.scanlator!.trim().toLowerCase(),
            )) {
          continue;
        }
        if (stopWhen != null && stopWhen(chapter)) {
          stopTriggered = true;
          break;
        }
        result.add(chapter);
        pageChapters.add(chapter);
        addedThisPage++;
      }

      if (onPage != null && pageChapters.isNotEmpty) {
        onPage(List.unmodifiable(pageChapters), fetched);
      }

      if (stopTriggered) break;
      if (pag == null || !pag.enabled) break;
      if (rawItems.isEmpty || addedThisPage == 0) break;

      final nextLink = _resolveNextPageUrl(
        op,
        pag,
        parsed,
        baseUrl: reqOrigin,
      );
      if (nextLink != null) {
        if (nextLink.isEmpty || nextLink == nextUrl) break;
        nextUrl = nextLink;
        page++;
        continue;
      }

      final hasNext = _evaluatePaginationHasNext(op, pag, parsed, ctx);
      if (!hasNext) break;
      page++;
    }

    return op.reverseItems ? result.reversed.toList(growable: false) : result;
  }

  /// Fetches the ordered list of page image URLs for [chapter].
  Future<List<PekodexPage>> pages(
    PekodexChapter chapter, {
    String? language,
    Map<String, Object?> preferences = const {},
    PekodexCancelToken? cancelToken,
  }) async {
    final op = _requireOperation('pages');
    final lang = _resolveLanguage(language ?? chapter.language);

    final pag = op.pagination;
    final maxPages = (pag != null && pag.enabled)
        ? pag.maxPages.clamp(1, 200)
        : 1;
    var page = pag?.startPage ?? 1;
    String? nextUrl;

    final visitedRequestUrls = <String>{};
    final seenImages = <String>{};
    final result = <PekodexPage>[];
    Map<String, Object?>? lastCtx;

    for (var fetched = 0; fetched < maxPages; fetched++) {
      cancelToken?.throwIfCancelled();
      final offset = (pag != null && pag.pageSize > 0)
          ? (page - pag.startPage) * pag.pageSize
          : 0;
      final ctx = _baseContext(
        language: lang,
        preferences: preferences,
        extra: {
          'chapter': chapter.toContextMap(),
          'page': page,
          'offset': offset,
          'nextUrl': nextUrl ?? '',
        },
      );
      lastCtx = ctx;

      final reqUri = nextUrl != null
          ? _resolveTargetUri(nextUrl)
          : _buildUri(op.path, op.query, ctx);
      final response = await _sendOperationRequest(
        op,
        operationName: 'pages',
        language: lang,
        uri: reqUri,
        ctx: ctx,
        cancelToken: cancelToken,
      );
      visitedRequestUrls.add(reqUri.toString());
      final reqOrigin = _requestOrigin(response.finalUri);
      final parsed = _ParsedBody(response.body);
      final rawItems = _extractItemList(op, parsed, ctx, baseUrl: reqOrigin);

      var addedThisPage = 0;
      for (final fields in rawItems) {
        final imageUrl = fields['imageUrl']?.toString().trim() ?? '';
        if (imageUrl.isEmpty || !seenImages.add(imageUrl)) continue;
        result.add(
          PekodexPage(
            index: result.length,
            imageUrl: imageUrl,
            headers: imageHeadersFor(imageUrl),
          ),
        );
        addedThisPage++;
      }

      if (pag == null || !pag.enabled) break;
      if (rawItems.isEmpty || addedThisPage == 0) break;

      final nextLink = _resolveNextPageUrl(
        op,
        pag,
        parsed,
        baseUrl: reqOrigin,
      );
      if (nextLink != null) {
        if (nextLink.isEmpty ||
            nextLink == nextUrl ||
            visitedRequestUrls.contains(nextLink)) {
          break;
        }
        nextUrl = nextLink;
        page++;
        continue;
      }

      final hasNext = _evaluatePaginationHasNext(op, pag, parsed, ctx);
      if (!hasNext) break;
      page++;
    }

    final ordered = op.reverseItems
        ? [
            for (var i = 0; i < result.length; i++)
              PekodexPage(
                index: i,
                imageUrl: result[result.length - 1 - i].imageUrl,
                headers: result[result.length - 1 - i].headers,
              ),
          ]
        : result;

    if (op.afterFireAndForget != null && lastCtx != null) {
      unawaited(
        _fireAndForget(
          op.afterFireAndForget!,
          lastCtx,
          operationName: 'pages',
          language: lang,
        ),
      );
    }

    return ordered;
  }

  /// Convenience helper to fetch pages directly by [chapterUrl] / chapter ID.
  Future<List<PekodexPage>> pagesByUrl(
    String chapterUrl, {
    String? language,
    Map<String, Object?> preferences = const {},
    PekodexCancelToken? cancelToken,
  }) {
    return pages(
      PekodexChapter(
        url: chapterUrl,
        name: '',
        sourceId: manifest.id,
        language: language,
      ),
      language: language,
      preferences: preferences,
      cancelToken: cancelToken,
    );
  }

  /// Returns HTTP headers required to download/render [imageUrl] for this source.
  Map<String, String> imageHeadersFor(String imageUrl) {
    final uri = Uri.tryParse(imageUrl);
    final host = uri?.host ?? '';
    final headers = <String, String>{};
    for (final rule in manifest.imageHeaders) {
      if (rule.matchesHost(host)) {
        headers.addAll(rule.headers);
      }
    }
    return headers;
  }

  /// Builds the public web URL for [manga] if `webUrls.manga` is defined.
  String? mangaWebUrl(PekodexManga manga) {
    final tpl = manifest.webUrls.manga;
    if (tpl == null || tpl.isEmpty) return null;
    final rendered = PekodexTemplateEngine.render(
      tpl,
      _baseContext(
        language: _resolveLanguage(manga.language),
        extra: {'manga': manga.toContextMap()},
      ),
    );
    return rendered is String && rendered.isNotEmpty ? rendered : null;
  }

  /// Builds the public web URL for [chapter] if `webUrls.chapter` is defined.
  String? chapterWebUrl(PekodexChapter chapter) {
    final tpl = manifest.webUrls.chapter;
    if (tpl == null || tpl.isEmpty) return null;
    final rendered = PekodexTemplateEngine.render(
      tpl,
      _baseContext(
        language: _resolveLanguage(chapter.language),
        extra: {'chapter': chapter.toContextMap()},
      ),
    );
    return rendered is String && rendered.isNotEmpty ? rendered : null;
  }

  void close() {
    if (_ownsHttpClient) _httpClient.close();
  }

  Future<PekodexMangasPage> _runMangaListOperation(
    String operationName, {
    required String query,
    required PekodexSearchOptions options,
    PekodexCancelToken? cancelToken,
  }) async {
    var op = _requireOperation(operationName);
    final declaredCache = op.cache;
    final extraVars = <String, Object?>{};

    // Follow `delegateTo` (e.g., popular -> search with overrideVars)
    if (op.delegateTo != null && op.delegateTo!.isNotEmpty) {
      extraVars.addAll(op.overrideVars);
      op = _requireOperation(op.delegateTo!);
    }

    final lang = _resolveLanguage(options.language);
    final filtersMap = _buildFiltersContext(options);

    final ctx = _baseContext(
      language: lang,
      preferences: options.preferences,
      extra: {
        'page': options.page,
        'cursor': options.cursor ?? '',
        'query': query,
        'sortBy': extraVars['sortBy'] ?? options.sortBy,
        'sortOrder': extraVars['sortOrder'] ?? options.sortOrder,
        'filters': filtersMap,
        ...extraVars,
      },
    );

    final reqUri = _buildUri(op.path, op.query, ctx);
    final response = await _sendOperationRequest(
      op,
      operationName: operationName,
      language: lang,
      uri: reqUri,
      ctx: ctx,
      cacheHintOverride: declaredCache ?? op.cache,
      cancelToken: cancelToken,
    );
    final reqOrigin = _requestOrigin(response.finalUri);
    final parsed = _ParsedBody(response.body);
    final rawItems = _extractItemList(op, parsed, ctx, baseUrl: reqOrigin);

    final mangas = <PekodexManga>[];
    for (final fields in rawItems) {
      final url = fields['url']?.toString().trim() ?? '';
      final title = fields['title']?.toString().trim() ?? '';
      if (url.isEmpty || title.isEmpty) continue;
      mangas.add(_buildManga(fields, language: lang));
    }

    final hasNext = _evaluateHasNextPage(op, parsed, ctx);
    final nextCursor = _extractNextCursor(op, parsed);

    return PekodexMangasPage(
      items: op.reverseItems ? mangas.reversed.toList(growable: false) : mangas,
      hasNextPage: hasNext,
      page: options.page,
      nextCursor: nextCursor,
    );
  }

  Map<String, Object?> _buildFiltersContext(PekodexSearchOptions options) {
    final map = <String, Object?>{};
    // Apply manifest defaults first
    for (final def in manifest.filters) {
      if (def.defaultValue != null) {
        map[def.id] = def.defaultValue;
      }
    }
    // Apply runtime overrides
    map.addAll(options.selects);
    map.addAll(options.flags);
    map['includedTags'] = options.includedTags;
    map['excludedTags'] = options.excludedTags;
    return map;
  }

  Map<String, Object?> _baseContext({
    required String language,
    Map<String, Object?> preferences = const {},
    Map<String, Object?> extra = const {},
  }) {
    final prefs = <String, Object?>{
      ...manifest.defaults,
      ...defaultPreferences,
      ...preferences,
    };
    return {
      'baseUrl': manifest.baseUrl,
      'lang': language,
      'siteLang': manifest.resolveSiteLanguages(language),
      'prefs': prefs,
      ...extra,
    };
  }

  String _resolveLanguage(String? language) {
    if (language != null && language.trim().isNotEmpty) return language.trim();
    if (defaultLanguage != null && defaultLanguage!.trim().isNotEmpty) {
      return defaultLanguage!.trim();
    }
    return manifest.languages.first;
  }

  OperationSpec _requireOperation(String name) {
    final op = manifest.operations[name];
    if (op == null) {
      throw PekodexOperationNotSupportedException(manifest.id, name);
    }
    return op;
  }

  Uri _resolveTargetUri(String targetUrl) {
    final fullUrl =
        targetUrl.startsWith('http://') || targetUrl.startsWith('https://')
        ? targetUrl
        : '${manifest.baseUrl}${targetUrl.startsWith('/') ? '' : '/'}$targetUrl';
    return Uri.parse(fullUrl);
  }

  String _requestOrigin(Uri uri) {
    if (uri.hasScheme && uri.host.isNotEmpty) {
      return uri.origin;
    }
    return manifest.baseUrl;
  }

  bool _isOperationReadOnly(OperationSpec op, PekodexCacheHint? cacheHint) {
    if (cacheHint?.readOnly != null) return cacheHint!.readOnly!;
    final m = op.method.trim().toUpperCase();
    return m.isEmpty || m == 'GET' || m == 'HEAD';
  }

  bool _isFailoverError(Object err) {
    if (err is PekodexCancelledException) return false;
    if (err is PekodexWafException) return true;
    if (err is PekodexHttpException) {
      final code = err.statusCode;
      return code == null || code >= 500 || code == 403 || code == 429;
    }
    return false;
  }

  Future<PekodexHttpResponse> _sendOperationRequest(
    OperationSpec op, {
    required String operationName,
    required String language,
    required Uri uri,
    required Map<String, Object?> ctx,
    PekodexCacheHint? cacheHintOverride,
    PekodexCancelToken? cancelToken,
  }) async {
    final headers = <String, String>{
      ...manifest.http.headers,
      for (final entry in op.headers.entries)
        entry.key:
            PekodexTemplateEngine.render(entry.value, ctx)?.toString() ?? '',
    };
    final renderedBody = _renderBody(op.body, ctx);
    final effectiveCacheHint = cacheHintOverride ?? op.cache;
    final bodyType = _parseBodyType(op.bodyType, renderedBody);
    final readOnly = _isOperationReadOnly(op, effectiveCacheHint);

    final baseRequest = PekodexHttpRequest(
      method: op.method,
      uri: uri,
      headers: headers,
      body: renderedBody,
      bodyType: bodyType,
      strictJsonContentType: manifest.http.strictJsonContentType,
      preferHttp1: manifest.http.preferHttp1,
      sourceId: manifest.id,
      operation: operationName,
      language: language,
      isReadOnly: readOnly,
      isTelemetry: false,
      cacheHint: effectiveCacheHint,
      cancelToken: cancelToken,
    );

    final candidates = _buildMirrorCandidateUris(uri);
    Object? lastError;
    StackTrace? lastStack;

    for (var i = 0; i < candidates.length; i++) {
      cancelToken?.throwIfCancelled();
      final candidateUri = candidates[i];
      final req = i == 0
          ? baseRequest
          : baseRequest.copyWith(uri: candidateUri);
      try {
        return await _httpClient.send(req);
      } on Object catch (err, st) {
        lastError = err;
        lastStack = st;
        if (i + 1 < candidates.length && _isFailoverError(err)) {
          observer?.onMirrorSwitch(
            manifest.id,
            _requestOrigin(candidateUri),
            _requestOrigin(candidates[i + 1]),
            err,
          );
          continue;
        }
        rethrow;
      }
    }

    Error.throwWithStackTrace(lastError!, lastStack!);
  }

  List<Uri> _buildMirrorCandidateUris(Uri primaryUri) {
    if (manifest.mirrors.isEmpty) return [primaryUri];
    final primaryBase = manifest.baseUrl;
    final uriStr = primaryUri.toString();
    if (primaryBase.isEmpty || !uriStr.startsWith(primaryBase)) {
      return [primaryUri];
    }
    final suffix = uriStr.substring(primaryBase.length);
    final seen = <String>{uriStr};
    final out = <Uri>[primaryUri];
    for (final mirror in manifest.mirrors) {
      final cleanMirror = mirror.replaceFirst(RegExp(r'/+$'), '');
      if (cleanMirror.isEmpty) continue;
      final candidateStr = '$cleanMirror$suffix';
      if (seen.add(candidateStr)) {
        final parsed = Uri.tryParse(candidateStr);
        if (parsed != null) out.add(parsed);
      }
    }
    return out;
  }

  String? _resolveNextPageUrl(
    OperationSpec op,
    PaginationSpec pag,
    _ParsedBody parsed, {
    String? baseUrl,
  }) {
    final effectiveBase = (baseUrl != null && baseUrl.isNotEmpty)
        ? baseUrl
        : manifest.baseUrl;
    if (pag.nextUrlSelector != null && pag.nextUrlSelector!.isNotEmpty) {
      final doc = parsed.htmlDocument();
      final raw = PekodexHtmlExtractor.extractValue(doc, pag.nextUrlSelector!);
      if (raw == null || raw.trim().isEmpty) return '';
      final trimmed = raw.trim();
      if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        return trimmed;
      }
      return Uri.parse(effectiveBase).resolve(trimmed).toString();
    }
    if (pag.nextUrlPath != null && pag.nextUrlPath!.isNotEmpty) {
      final decoded = parsed.jsonValue();
      final raw = PekodexJsonPath.evaluate(
        decoded,
        pag.nextUrlPath!,
      )?.toString().trim();
      if (raw == null || raw.isEmpty) return '';
      if (raw.startsWith('http://') || raw.startsWith('https://')) {
        return raw;
      }
      return Uri.parse(effectiveBase).resolve(raw).toString();
    }
    return null;
  }

  bool _evaluatePaginationHasNext(
    OperationSpec op,
    PaginationSpec pag,
    _ParsedBody parsed,
    Map<String, Object?> ctx,
  ) {
    final htmlSel = pag.hasNextSelector ?? op.hasNextSelector;
    if (op.responseType == 'html') {
      if (htmlSel != null && htmlSel.isNotEmpty) {
        final doc = parsed.htmlDocument();
        return PekodexHtmlExtractor.exists(doc, htmlSel);
      }
      return false;
    }
    final expr = pag.hasNextPage ?? op.hasNextPage;
    if (expr != null && expr.isNotEmpty) {
      final decoded = parsed.jsonValue();
      return PekodexTemplateEngine.evalBool(expr, ctx, root: decoded);
    }
    return false;
  }

  Future<void> _fireAndForget(
    FireAndForgetSpec spec,
    Map<String, Object?> ctx, {
    required String operationName,
    required String language,
  }) async {
    try {
      final uri = _buildUri(spec.path, spec.query, ctx);
      final headers = <String, String>{
        ...manifest.http.headers,
        for (final entry in spec.headers.entries)
          entry.key:
              PekodexTemplateEngine.render(entry.value, ctx)?.toString() ?? '',
      };
      final renderedBody = _renderBody(spec.body, ctx);
      await _httpClient.send(
        PekodexHttpRequest(
          method: spec.method,
          uri: uri,
          headers: headers,
          body: renderedBody,
          bodyType: _parseBodyType(spec.bodyType, renderedBody),
          strictJsonContentType: manifest.http.strictJsonContentType,
          preferHttp1: manifest.http.preferHttp1,
          sourceId: manifest.id,
          operation: operationName,
          language: language,
          isReadOnly: false,
          isTelemetry: true,
        ),
      );
    } on Object {
      // Fire-and-forget telemetry/view updates must never fail page loading.
    }
  }

  Uri _buildUri(
    String pathTemplate,
    Map<String, Object> queryTemplates,
    Map<String, Object?> ctx,
  ) {
    final renderedPath =
        PekodexTemplateEngine.render(pathTemplate, ctx)?.toString() ??
        pathTemplate;
    final fullUrl =
        renderedPath.startsWith('http://') ||
            renderedPath.startsWith('https://')
        ? renderedPath
        : '${manifest.baseUrl}${renderedPath.startsWith('/') ? '' : '/'}$renderedPath';

    final baseUri = Uri.parse(fullUrl);
    if (queryTemplates.isEmpty) return baseUri;

    final queryParams = <String, dynamic>{...baseUri.queryParametersAll};
    for (final entry in queryTemplates.entries) {
      final rawSpec = entry.value;
      if (rawSpec is List) {
        final renderedList = <String>[];
        for (final item in rawSpec) {
          final v = PekodexTemplateEngine.render(item.toString(), ctx);
          if (v == null || v is PekodexOmit) continue;
          if (v is List) {
            renderedList.addAll(
              v.map((e) => e.toString()).where((s) => s.isNotEmpty),
            );
          } else {
            final s = v.toString();
            if (s.isNotEmpty) renderedList.add(s);
          }
        }
        if (renderedList.isNotEmpty) queryParams[entry.key] = renderedList;
      } else {
        final value = PekodexTemplateEngine.render(rawSpec.toString(), ctx);
        if (value == null || value is PekodexOmit) continue;
        if (value is List) {
          final list = value
              .map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .toList();
          if (list.isNotEmpty) queryParams[entry.key] = list;
        } else {
          queryParams[entry.key] = value.toString();
        }
      }
    }
    return baseUri.replace(
      queryParameters: queryParams.isEmpty ? null : queryParams,
    );
  }

  Object? _renderBody(Object? body, Map<String, Object?> ctx) {
    if (body == null) return null;
    if (body is String) {
      final val = PekodexTemplateEngine.render(body, ctx);
      return val is PekodexOmit ? null : val;
    }
    if (body is Map) {
      final out = <String, Object?>{};
      for (final entry in body.entries) {
        final rendered = _renderBody(entry.value, ctx);
        if (rendered is PekodexOmit || rendered == null) continue;
        out[entry.key.toString()] = rendered;
      }
      return out;
    }
    if (body is List) {
      return [
        for (final item in body)
          if (_renderBody(item, ctx) case final v? when v is! PekodexOmit) v,
      ];
    }
    return body;
  }

  PekodexBodyType _parseBodyType(String raw, Object? body) {
    if (body == null) return PekodexBodyType.none;
    return switch (raw.toLowerCase()) {
      'json' => PekodexBodyType.json,
      'form' => PekodexBodyType.form,
      'text' => PekodexBodyType.text,
      'none' => PekodexBodyType.none,
      _ => PekodexBodyType.json,
    };
  }

  List<Map<String, Object?>> _extractItemList(
    OperationSpec op,
    _ParsedBody parsed,
    Map<String, Object?> ctx, {
    String? baseUrl,
  }) {
    if (op.responseType == 'html') {
      final doc = parsed.htmlDocument();
      final selector = op.items ?? '';
      final elements = PekodexHtmlExtractor.selectElements(doc, selector);
      final out = <Map<String, Object?>>[];
      for (final el in elements) {
        final mapped = _mapHtmlNode(el, op.map, ctx, baseUrl: baseUrl);
        if (op.filter != null &&
            !PekodexTemplateEngine.evalBool(op.filter!, {
              ...ctx,
              ...mapped,
            }, root: mapped)) {
          continue;
        }
        out.add(mapped);
      }
      return out;
    }

    // JSON response
    final decoded = parsed.jsonValue();
    final listCtx = <String, Object?>{...ctx, 'doc': decoded};
    final itemsExpr = op.items != null && op.items!.contains('{{')
        ? PekodexTemplateEngine.render(
            op.items!,
            listCtx,
            root: decoded,
          )?.toString().trim()
        : op.items;
    final items = (itemsExpr != null && itemsExpr.isNotEmpty)
        ? PekodexJsonPath.evaluateList(decoded, itemsExpr)
        : (decoded is List ? decoded : <Object?>[decoded]);

    final out = <Map<String, Object?>>[];
    for (final item in items) {
      if (op.filter != null) {
        final itemCtx = item is Map<String, dynamic>
            ? <String, Object?>{...listCtx, ...item}
            : listCtx;
        if (!PekodexTemplateEngine.evalBool(op.filter!, itemCtx, root: item)) {
          continue;
        }
      }
      out.add(_mapJsonNode(item, op.map, listCtx, baseUrl: baseUrl));
    }
    return out;
  }

  Map<String, Object?>? _extractSingleObject(
    OperationSpec op,
    _ParsedBody parsed,
    Map<String, Object?> ctx, {
    String? baseUrl,
  }) {
    if (op.responseType == 'html') {
      final doc = parsed.htmlDocument();
      final Object target = (op.root != null && op.root!.isNotEmpty)
          ? (PekodexHtmlExtractor.selectElements(doc, op.root!).firstOrNull ??
                doc)
          : doc;
      return _mapHtmlNode(target, op.map, ctx, baseUrl: baseUrl);
    }

    final decoded = parsed.jsonValue();
    final rootNode = (op.root != null && op.root!.isNotEmpty)
        ? PekodexJsonPath.evaluate(decoded, op.root!)
        : decoded;
    if (rootNode == null) return null;
    return _mapJsonNode(rootNode, op.map, ctx, baseUrl: baseUrl);
  }

  Map<String, Object?> _mapJsonNode(
    Object? node,
    Map<String, Object?> mapSpec,
    Map<String, Object?> ctx, {
    String? baseUrl,
  }) {
    final result = <String, Object?>{};
    final itemCtx = <String, Object?>{
      ...ctx,
      if (node is Map)
        for (final e in node.entries) e.key.toString(): e.value,
    };

    for (final entry in mapSpec.entries) {
      result[entry.key] = _resolveJsonField(
        node,
        entry.value,
        itemCtx,
        baseUrl: baseUrl,
      );
    }
    return result;
  }

  Object? _resolveJsonField(
    Object? node,
    Object? spec,
    Map<String, Object?> itemCtx, {
    String? baseUrl,
  }) {
    if (spec == null) return null;
    if (spec is String) {
      return PekodexJsonPath.evaluate(node, spec);
    }
    if (spec is! Map<String, dynamic>) return spec;

    // 1. Coalesce chain
    if (spec['coalesce'] is List) {
      for (final candidate in spec['coalesce'] as List) {
        final v = _resolveJsonField(node, candidate, itemCtx, baseUrl: baseUrl);
        if (v != null && v.toString().trim().isNotEmpty) {
          return _applyFieldPostProcessing(v, spec, baseUrl: baseUrl);
        }
      }
      return spec['default'];
    }

    // 2. Template expression
    if (spec['template'] is String) {
      final rendered = PekodexTemplateEngine.render(
        spec['template'] as String,
        itemCtx,
        root: node,
      );
      return _applyFieldPostProcessing(rendered, spec, baseUrl: baseUrl);
    }

    // 3. Path extraction
    final path = spec['path']?.toString();
    final raw = path != null ? PekodexJsonPath.evaluate(node, path) : null;
    return _applyFieldPostProcessing(raw, spec, baseUrl: baseUrl);
  }

  Map<String, Object?> _mapHtmlNode(
    Object node,
    Map<String, Object?> mapSpec,
    Map<String, Object?> ctx, {
    String? baseUrl,
  }) {
    final result = <String, Object?>{};
    final deferredTemplates = <MapEntry<String, Map<String, dynamic>>>[];

    for (final entry in mapSpec.entries) {
      final spec = entry.value;
      if (spec is Map<String, dynamic> && spec['template'] is String) {
        deferredTemplates.add(MapEntry(entry.key, spec));
        continue;
      }
      result[entry.key] = _resolveHtmlField(node, spec, baseUrl: baseUrl);
    }

    final itemCtx = <String, Object?>{...ctx, ...result};
    for (final entry in deferredTemplates) {
      final rendered = PekodexTemplateEngine.render(
        entry.value['template'] as String,
        itemCtx,
        root: result,
      );
      result[entry.key] = _applyFieldPostProcessing(
        rendered,
        entry.value,
        baseUrl: baseUrl,
      );
    }
    return result;
  }

  Object? _resolveHtmlField(Object node, Object? spec, {String? baseUrl}) {
    if (spec == null) return null;
    if (spec is String) {
      return PekodexHtmlExtractor.extractValue(node, spec);
    }
    if (spec is! Map<String, dynamic>) return spec;

    if (spec['coalesce'] is List) {
      for (final candidate in spec['coalesce'] as List) {
        final v = _resolveHtmlField(node, candidate, baseUrl: baseUrl);
        if (v != null && v.toString().trim().isNotEmpty) {
          return _applyFieldPostProcessing(v, spec, baseUrl: baseUrl);
        }
      }
      return spec['default'];
    }

    final selector = (spec['selector'] ?? spec['path'])?.toString() ?? '';
    final isAll = spec['all'] == true;
    final Object? raw = isAll
        ? PekodexHtmlExtractor.extractValues(node, selector)
        : PekodexHtmlExtractor.extractValue(node, selector);

    return _applyFieldPostProcessing(raw, spec, baseUrl: baseUrl);
  }

  Object? _applyFieldPostProcessing(
    Object? value,
    Map<String, dynamic> spec, {
    String? baseUrl,
  }) {
    final effectiveBase = (baseUrl != null && baseUrl.isNotEmpty)
        ? baseUrl
        : manifest.baseUrl;
    var current = value;
    if (spec['transforms'] is List) {
      final steps = (spec['transforms'] as List)
          .whereType<Map<String, dynamic>>()
          .toList(growable: false);
      current = PekodexTransforms.applyAll(
        current,
        steps,
        baseUrl: effectiveBase,
      );
    }
    if (spec['mapValues'] is Map) {
      current = PekodexTransforms.apply(current, {
        'op': 'mapValues',
        'values': spec['mapValues'],
        if (spec.containsKey('default')) 'default': spec['default'],
      }, baseUrl: effectiveBase);
    }
    if (current == null && spec.containsKey('default')) {
      return spec['default'];
    }
    return current;
  }

  bool _evaluateHasNextPage(
    OperationSpec op,
    _ParsedBody parsed,
    Map<String, Object?> ctx,
  ) {
    if (op.responseType == 'html') {
      if (op.hasNextSelector != null && op.hasNextSelector!.isNotEmpty) {
        final doc = parsed.htmlDocument();
        return PekodexHtmlExtractor.exists(doc, op.hasNextSelector!);
      }
      return false;
    }

    if (op.hasNextPage != null && op.hasNextPage!.isNotEmpty) {
      final decoded = parsed.jsonValue();
      return PekodexTemplateEngine.evalBool(
        op.hasNextPage!,
        ctx,
        root: decoded,
      );
    }
    return false;
  }

  String? _extractNextCursor(OperationSpec op, _ParsedBody parsed) {
    if (op.nextCursor == null || op.nextCursor!.isEmpty) return null;
    if (op.responseType == 'html') {
      final doc = parsed.htmlDocument();
      return PekodexHtmlExtractor.extractValue(doc, op.nextCursor!);
    }
    final decoded = parsed.jsonValue();
    final val = PekodexJsonPath.evaluate(decoded, op.nextCursor!);
    final str = val?.toString().trim();
    return (str == null || str.isEmpty) ? null : str;
  }

  PekodexManga _buildManga(
    Map<String, Object?> fields, {
    required String language,
    PekodexManga? fallback,
  }) {
    final memo = <String, Object?>{...?fallback?.memo};
    final externalIds = <String, String>{...?fallback?.externalIds};
    for (final entry in fields.entries) {
      if (entry.key.startsWith('memo.') && entry.value != null) {
        memo[entry.key.substring(5)] = entry.value;
      } else if (entry.key.startsWith('externalIds.') && entry.value != null) {
        final ns = entry.key
            .substring('externalIds.'.length)
            .trim()
            .toLowerCase();
        final val = _nonEmptyString(entry.value);
        if (ns.isNotEmpty && val != null) {
          externalIds[ns] = val;
        }
      }
    }
    externalIds.addAll(_stringMap(fields['externalIds']));

    final url = _nonEmptyString(fields['url']) ?? fallback?.url ?? '';
    final id =
        _nonEmptyString(fields['id']) ??
        _nonEmptyString(memo['id']) ??
        fallback?.id;
    final title = _nonEmptyString(fields['title']) ?? fallback?.title ?? '';
    final thumbnail =
        _nonEmptyString(fields['thumbnailUrl']) ?? fallback?.thumbnailUrl;
    final synopsis =
        _nonEmptyString(fields['synopsis']) ??
        _nonEmptyString(fields['description']) ??
        fallback?.synopsis;

    final authors = _stringList(fields['authors']);
    final artists = _stringList(fields['artists']);
    final genres = _stringList(fields['genres']);
    final altTitles = _stringList(fields['altTitles']);
    final statusRaw = _nonEmptyString(fields['status']);
    final status = statusRaw != null
        ? MangaStatus.fromNormalized(statusRaw)
        : (fallback?.status ?? MangaStatus.unknown);
    final contentRating =
        ContentRating.fromNormalized(
          _nonEmptyString(fields['contentRating']),
        ) ??
        fallback?.contentRating;
    final demographic =
        MangaDemographic.fromNormalized(
          _nonEmptyString(fields['demographic']),
        ) ??
        fallback?.demographic;
    final originalLanguage =
        _nonEmptyString(fields['originalLanguage']) ??
        fallback?.originalLanguage;
    final availableLanguages = _stringList(fields['availableLanguages']);

    final rating = _toDouble(fields['rating']) ?? fallback?.rating;
    final ratingCount = _toInt(fields['ratingCount']) ?? fallback?.ratingCount;

    final draft = PekodexManga(
      url: url,
      id: id,
      title: title,
      sourceId: manifest.id,
      language: language,
      thumbnailUrl: thumbnail,
      synopsis: synopsis,
      authors: authors.isNotEmpty ? authors : (fallback?.authors ?? const []),
      artists: artists.isNotEmpty ? artists : (fallback?.artists ?? const []),
      genres: genres.isNotEmpty ? genres : (fallback?.genres ?? const []),
      altTitles: altTitles.isNotEmpty
          ? altTitles
          : (fallback?.altTitles ?? const []),
      status: status,
      contentRating: contentRating,
      demographic: demographic,
      originalLanguage: originalLanguage,
      availableLanguages: availableLanguages.isNotEmpty
          ? availableLanguages
          : (fallback?.availableLanguages ?? const []),
      rating: rating,
      ratingCount: ratingCount,
      externalIds: externalIds.isEmpty
          ? const {}
          : Map.unmodifiable(externalIds),
      memo: memo,
    );

    final webUrl = _nonEmptyString(fields['sourceUrl']) ?? mangaWebUrl(draft);
    return webUrl != null ? draft.copyWith(sourceUrl: webUrl) : draft;
  }

  PekodexChapter? _buildChapter(
    Map<String, Object?> fields, {
    required String language,
  }) {
    final url = _nonEmptyString(fields['url']);
    final name = _nonEmptyString(fields['name']);
    if (url == null || name == null) return null;

    final memo = <String, Object?>{};
    for (final entry in fields.entries) {
      if (entry.key.startsWith('memo.') && entry.value != null) {
        memo[entry.key.substring(5)] = entry.value;
      }
    }

    final uploadedAtRaw = fields['dateUpload'] ?? fields['uploadedAt'];
    final uploadedAt = uploadedAtRaw is DateTime
        ? uploadedAtRaw
        : PekodexTransforms.parseDate(uploadedAtRaw);

    final draft = PekodexChapter(
      url: url,
      id: _nonEmptyString(fields['id']) ?? _nonEmptyString(memo['id']),
      name: name,
      sourceId: manifest.id,
      number: _toDouble(fields['chapterNumber'] ?? fields['number']),
      volume: _toDouble(fields['volume']),
      scanlator: _nonEmptyString(fields['scanlator']),
      language: _nonEmptyString(fields['language']) ?? language,
      uploadedAt: uploadedAt,
      memo: memo,
    );

    final webUrl = _nonEmptyString(fields['sourceUrl']) ?? chapterWebUrl(draft);
    if (webUrl == null) return draft;
    return PekodexChapter(
      url: draft.url,
      id: draft.id,
      name: draft.name,
      sourceId: draft.sourceId,
      number: draft.number,
      volume: draft.volume,
      scanlator: draft.scanlator,
      language: draft.language,
      uploadedAt: draft.uploadedAt,
      sourceUrl: webUrl,
      memo: draft.memo,
    );
  }

  static String? _nonEmptyString(Object? v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  static List<String> _stringList(Object? v) {
    if (v == null) return const [];
    if (v is List) {
      return v
          .map((e) => e?.toString().trim() ?? '')
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }
    final s = v.toString().trim();
    return s.isEmpty ? const [] : [s];
  }

  static Map<String, String> _stringMap(Object? v) {
    if (v is! Map) return const {};
    final out = <String, String>{};
    for (final entry in v.entries) {
      final key = entry.key.toString().trim().toLowerCase();
      final val = entry.value?.toString().trim() ?? '';
      if (key.isNotEmpty && val.isNotEmpty) {
        out[key] = val;
      }
    }
    return out;
  }

  static double? _toDouble(Object? v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString().trim());
  }

  static int? _toInt(Object? v) {
    if (v == null) return null;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString().trim());
  }
}

/// Parses an HTTP response body lazily at most once per response so item
/// extraction, pagination checks, and cursor extraction share the same AST/DOM.
final class _ParsedBody {
  _ParsedBody(this._raw);

  final String _raw;
  dom.Document? _doc;
  bool _jsonDecoded = false;
  Object? _jsonValue;

  dom.Document htmlDocument() {
    return _doc ??= PekodexHtmlExtractor.parseDocument(_raw);
  }

  Object? jsonValue() {
    if (_jsonDecoded) return _jsonValue;
    try {
      _jsonValue = jsonDecode(_raw);
      _jsonDecoded = true;
      return _jsonValue;
    } on FormatException catch (e) {
      throw PekodexExtractionException(
        'Expected JSON response but failed to decode: ${e.message}',
        cause: e,
      );
    }
  }
}
