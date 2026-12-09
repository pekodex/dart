import 'package:pekodex/src/engine/pekodex_source.dart';
import 'package:pekodex/src/http/pekodex_http_client.dart';
import 'package:pekodex/src/manifest/manifest_loader.dart';
import 'package:pekodex/src/manifest/manifest_validator.dart';
import 'package:pekodex/src/manifest/source_manifest.dart';
import 'package:pekodex/src/models/pekodex_chapter.dart';
import 'package:pekodex/src/models/pekodex_manga.dart';
import 'package:pekodex/src/models/pekodex_page.dart';

class LiveStepReport {
  const LiveStepReport({
    required this.step,
    required this.ok,
    required this.elapsedMs,
    this.summary,
    this.error,
    this.details = const {},
  });

  final String step;
  final bool ok;
  final int elapsedMs;
  final String? summary;
  final String? error;
  final Map<String, Object?> details;

  Map<String, Object?> toJson() => {
    'step': step,
    'ok': ok,
    'elapsedMs': elapsedMs,
    if (summary != null) 'summary': summary,
    if (error != null) 'error': error,
    if (details.isNotEmpty) 'details': details,
  };
}

class LiveTestReport {
  const LiveTestReport({
    required this.sourceId,
    required this.sourceName,
    required this.baseUrl,
    required this.passed,
    required this.steps,
  });

  final String sourceId;
  final String sourceName;
  final String baseUrl;
  final bool passed;
  final List<LiveStepReport> steps;

  Map<String, Object?> toJson() => {
    'sourceId': sourceId,
    'sourceName': sourceName,
    'baseUrl': baseUrl,
    'passed': passed,
    'steps': steps.map((s) => s.toJson()).toList(growable: false),
  };
}

/// Runs a chained live verification pipeline against a Pekodex manifest:
/// `validate` -> `popular/latest` -> `details` -> `chapters` -> `pages` -> `image HEAD`.
final class PekodexLiveTester {
  const PekodexLiveTester._();

  static Future<LiveTestReport> testFile(
    String filePath, {
    String? presetsDirectory,
    String? language,
    PekodexHttpClient? httpClient,
    bool checkImageHead = true,
  }) async {
    final validation = PekodexManifestValidator.validateFile(
      filePath,
      presetsDirectory: presetsDirectory,
    );
    if (!validation.isValid) {
      return LiveTestReport(
        sourceId: validation.sourceId ?? 'unknown',
        sourceName: filePath,
        baseUrl: '',
        passed: false,
        steps: [
          LiveStepReport(
            step: 'validate',
            ok: false,
            elapsedMs: 0,
            error: validation.errors.map((e) => e.toString()).join('; '),
          ),
        ],
      );
    }

    final manifest = PekodexManifestLoader.loadFile(
      filePath,
      presetsDirectory: presetsDirectory,
    );
    return testManifest(
      manifest,
      language: language,
      httpClient: httpClient,
      checkImageHead: checkImageHead,
    );
  }

  static Future<LiveTestReport> testManifest(
    SourceManifest manifest, {
    String? language,
    PekodexHttpClient? httpClient,
    bool checkImageHead = true,
  }) async {
    final client = httpClient ?? DefaultPekodexHttpClient();
    final ownsClient = httpClient == null;
    final source = PekodexSource(
      manifest: manifest,
      httpClient: client,
      defaultLanguage: language,
    );

    final steps = <LiveStepReport>[];
    PekodexManga? sampleManga;
    PekodexChapter? sampleChapter;
    PekodexPage? samplePage;

    try {
      // 1. Listing (popular -> latest fallback)
      final listOp = source.manifest.operations.containsKey('popular')
          ? 'popular'
          : (source.manifest.operations.containsKey('latest')
                ? 'latest'
                : null);

      if (listOp != null) {
        final sw = Stopwatch()..start();
        try {
          final page = listOp == 'popular'
              ? await source.popular(page: 1, language: language)
              : await source.latest(page: 1, language: language);
          sw.stop();
          final ok = page.items.isNotEmpty;
          if (ok) sampleManga = page.items.first;
          steps.add(
            LiveStepReport(
              step: listOp,
              ok: ok,
              elapsedMs: sw.elapsedMilliseconds,
              summary:
                  '${page.items.length} item(s), hasNextPage=${page.hasNextPage}',
              error: ok ? null : 'Listing returned 0 items.',
              details: {
                'count': page.items.length,
                'hasNextPage': page.hasNextPage,
                if (sampleManga != null) 'sampleTitle': sampleManga.title,
                if (sampleManga != null) 'sampleUrl': sampleManga.url,
              },
            ),
          );
        } on Object catch (e) {
          sw.stop();
          steps.add(
            LiveStepReport(
              step: listOp,
              ok: false,
              elapsedMs: sw.elapsedMilliseconds,
              error: e.toString(),
            ),
          );
        }
      }

      // 2. Details
      if (sampleManga != null) {
        final sw = Stopwatch()..start();
        try {
          final detailed = await source.details(
            sampleManga,
            language: language,
          );
          sw.stop();
          sampleManga = detailed;
          final ok = detailed.title.trim().isNotEmpty;
          steps.add(
            LiveStepReport(
              step: 'details',
              ok: ok,
              elapsedMs: sw.elapsedMilliseconds,
              summary:
                  'title="${detailed.title}", status=${detailed.status.name}, genres=${detailed.genres.length}',
              error: ok ? null : 'Details returned empty title.',
              details: {
                'title': detailed.title,
                'status': detailed.status.name,
                'genresCount': detailed.genres.length,
                'hasSynopsis': (detailed.synopsis ?? '').isNotEmpty,
                'hasCover': (detailed.thumbnailUrl ?? '').isNotEmpty,
              },
            ),
          );
        } on Object catch (e) {
          sw.stop();
          steps.add(
            LiveStepReport(
              step: 'details',
              ok: false,
              elapsedMs: sw.elapsedMilliseconds,
              error: e.toString(),
            ),
          );
        }
      }

      // 3. Chapters
      if (sampleManga != null) {
        final sw = Stopwatch()..start();
        try {
          final chapters = await source.chapters(
            sampleManga,
            language: language,
          );
          sw.stop();
          final ok = chapters.isNotEmpty;
          if (ok) sampleChapter = chapters.first;
          steps.add(
            LiveStepReport(
              step: 'chapters',
              ok: ok,
              elapsedMs: sw.elapsedMilliseconds,
              summary: '${chapters.length} chapter(s)',
              error: ok ? null : 'Chapters returned 0 items.',
              details: {
                'count': chapters.length,
                if (sampleChapter != null) 'sampleName': sampleChapter.name,
                if (sampleChapter != null) 'sampleUrl': sampleChapter.url,
              },
            ),
          );
        } on Object catch (e) {
          sw.stop();
          steps.add(
            LiveStepReport(
              step: 'chapters',
              ok: false,
              elapsedMs: sw.elapsedMilliseconds,
              error: e.toString(),
            ),
          );
        }
      }

      // 4. Pages
      if (sampleChapter != null) {
        final sw = Stopwatch()..start();
        try {
          final pages = await source.pages(sampleChapter, language: language);
          sw.stop();
          final ok = pages.isNotEmpty;
          if (ok) samplePage = pages.first;
          steps.add(
            LiveStepReport(
              step: 'pages',
              ok: ok,
              elapsedMs: sw.elapsedMilliseconds,
              summary: '${pages.length} page(s)',
              error: ok ? null : 'Pages returned 0 items.',
              details: {
                'count': pages.length,
                if (samplePage != null) 'sampleImageUrl': samplePage.imageUrl,
                if (samplePage != null) 'imageHeaders': samplePage.headers,
              },
            ),
          );
        } on Object catch (e) {
          sw.stop();
          steps.add(
            LiveStepReport(
              step: 'pages',
              ok: false,
              elapsedMs: sw.elapsedMilliseconds,
              error: e.toString(),
            ),
          );
        }
      }

      // 5. Image HEAD check with imageHeadersFor
      if (checkImageHead && samplePage != null) {
        final sw = Stopwatch()..start();
        try {
          final imgResp = await client.send(
            PekodexHttpRequest(
              method: 'HEAD',
              uri: Uri.parse(samplePage.imageUrl),
              headers: {
                'User-Agent': 'KiwiManga-Pekodex/0.1',
                ...samplePage.headers,
              },
            ),
          );
          sw.stop();
          final ok = imgResp.statusCode >= 200 && imgResp.statusCode < 400;
          steps.add(
            LiveStepReport(
              step: 'imageHead',
              ok: ok,
              elapsedMs: sw.elapsedMilliseconds,
              summary: 'HTTP ${imgResp.statusCode}',
              error: ok
                  ? null
                  : 'Image request returned HTTP ${imgResp.statusCode} (check imageHeaders/Referer).',
              details: {
                'statusCode': imgResp.statusCode,
                'imageUrl': samplePage.imageUrl,
              },
            ),
          );
        } on Object catch (e) {
          sw.stop();
          steps.add(
            LiveStepReport(
              step: 'imageHead',
              ok: false,
              elapsedMs: sw.elapsedMilliseconds,
              error: e.toString(),
            ),
          );
        }
      }

      final allPassed = steps.isNotEmpty && steps.every((s) => s.ok);
      return LiveTestReport(
        sourceId: source.id,
        sourceName: source.name,
        baseUrl: source.baseUrl,
        passed: allPassed,
        steps: steps,
      );
    } finally {
      if (ownsClient) client.close();
    }
  }
}
