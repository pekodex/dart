import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

class _StubHttpClient implements PekodexHttpClient {
  _StubHttpClient(this._handler);

  final Future<PekodexHttpResponse> Function(PekodexHttpRequest request)
  _handler;
  final List<PekodexHttpRequest> requests = [];

  @override
  Future<PekodexHttpResponse> send(PekodexHttpRequest request) {
    requests.add(request);
    return _handler(request);
  }

  @override
  void close() {}
}

class _RecordingObserver extends PekodexObserver {
  final List<PekodexRequestMetrics> completed = [];
  final List<(String, Duration)> waits = [];
  final List<(String, String, String)> mirrorSwitches = [];

  @override
  void onRequestComplete(PekodexRequestMetrics metrics) {
    completed.add(metrics);
  }

  @override
  void onRateLimitWait(String host, Duration wait) {
    waits.add((host, wait));
  }

  @override
  void onMirrorSwitch(
    String sourceId,
    String fromOrigin,
    String toOrigin,
    Object cause,
  ) {
    mirrorSwitches.add((sourceId, fromOrigin, toOrigin));
  }
}

void main() {
  group('Cross-language client contract (spec/v1/client_contract.json)', () {
    test('canonicalCacheKey matches spec/v1/client_contract.json vectors', () {
      final specRoot = Platform.environment['PEKODEX_SPEC_DIR'] ?? '../spec';
      final contractFile = File('$specRoot/v1/client_contract.json');
      expect(contractFile.existsSync(), isTrue);
      final contract =
          jsonDecode(contractFile.readAsStringSync()) as Map<String, dynamic>;
      final vectors =
          (contract['canonicalCacheKey'] as Map<String, dynamic>)['vectors']
              as List<dynamic>;

      for (final raw in vectors) {
        final v = raw as Map<String, dynamic>;
        final bodyType = switch (v['bodyType']?.toString()) {
          'json' => PekodexBodyType.json,
          'form' => PekodexBodyType.form,
          'text' => PekodexBodyType.text,
          _ => PekodexBodyType.none,
        };
        final req = PekodexHttpRequest(
          method: v['method'] as String,
          uri: Uri.parse(v['url'] as String),
          sourceId: v['sourceId'] as String?,
          operation: v['operation'] as String?,
          bodyType: bodyType,
          body: v['body'],
        );
        final key = req.canonicalCacheKey();
        if (v['expectedKey'] != null) {
          expect(key, equals(v['expectedKey']), reason: v['name'] as String?);
        }
        if (v['name'] == 'readonly_post_json_canonical_keys') {
          final reqReversed = PekodexHttpRequest(
            method: v['method'] as String,
            uri: Uri.parse(v['url'] as String),
            sourceId: v['sourceId'] as String?,
            operation: v['operation'] as String?,
            bodyType: PekodexBodyType.json,
            body: {'lang': 'en', 'title_id': 'abc-123'},
          );
          expect(key, equals(reqReversed.canonicalCacheKey()));
          expect(key.startsWith('v1|mangaball|chapters|POST|'), isTrue);
        }
      }
    });

    test('effectiveReadOnly respects cacheHint.readOnly and isTelemetry', () {
      final readOnlyPost = PekodexHttpRequest(
        method: 'POST',
        uri: Uri.parse('https://mangaball.net/api/v1/chapters'),
        cacheHint: const PekodexCacheHint(ttlSeconds: 300, readOnly: true),
      );
      expect(readOnlyPost.effectiveReadOnly, isTrue);

      final telemetryGet = PekodexHttpRequest(
        method: 'GET',
        uri: Uri.parse('https://example.com/view'),
        isTelemetry: true,
      );
      expect(telemetryGet.effectiveReadOnly, isFalse);

      final mutationPost = PekodexHttpRequest(
        method: 'POST',
        uri: Uri.parse('https://example.com/submit'),
      );
      expect(mutationPost.effectiveReadOnly, isFalse);
    });

    test(
      'parseDate matches spec/v1/client_contract.json dateParsing vectors',
      () {
        final specRoot = Platform.environment['PEKODEX_SPEC_DIR'] ?? '../spec';
        final contractFile = File('$specRoot/v1/client_contract.json');
        expect(contractFile.existsSync(), isTrue);
        final contract =
            jsonDecode(contractFile.readAsStringSync()) as Map<String, dynamic>;
        final vectors =
            (contract['dateParsing'] as Map<String, dynamic>)['vectors']
                as List<dynamic>;

        for (final raw in vectors) {
          final v = raw as Map<String, dynamic>;
          final parsed = PekodexTransforms.parseDate(v['input']);
          expect(parsed, isNotNull, reason: 'vector: ${v['name']}');
          final formatted =
              '${parsed!.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
          expect(
            formatted,
            equals(v['expectedDate']),
            reason: 'vector: ${v['name']}',
          );
        }
      },
    );
  });

  group('SingleflightPekodexHttpClient', () {
    test('coalesces concurrent identical read-only requests', () async {
      var upstreamCalls = 0;
      final completer = Completer<PekodexHttpResponse>();
      final stub = _StubHttpClient((req) {
        upstreamCalls++;
        return completer.future;
      });
      final sf = SingleflightPekodexHttpClient(stub);

      final req1 = PekodexHttpRequest(
        method: 'GET',
        uri: Uri.parse('https://example.com/manga?b=2&a=1'),
        sourceId: 'demo',
        operation: 'search',
      );
      final req2 = PekodexHttpRequest(
        method: 'GET',
        uri: Uri.parse('https://example.com/manga?a=1&b=2'),
        sourceId: 'demo',
        operation: 'search',
      );

      final f1 = sf.send(req1);
      final f2 = sf.send(req2);

      completer.complete(
        PekodexHttpResponse(
          statusCode: 200,
          body: '{"ok":true}',
          headers: const {},
          finalUri: req1.uri,
        ),
      );

      final results = await Future.wait([f1, f2]);
      expect(upstreamCalls, equals(1));
      expect(results[0].body, equals('{"ok":true}'));
      expect(results[1].body, equals('{"ok":true}'));
    });

    test('does not coalesce non-read-only or telemetry requests', () async {
      var upstreamCalls = 0;
      final stub = _StubHttpClient((req) async {
        upstreamCalls++;
        return PekodexHttpResponse(
          statusCode: 200,
          body: 'ok',
          headers: const {},
          finalUri: req.uri,
        );
      });
      final sf = SingleflightPekodexHttpClient(stub);

      final req = PekodexHttpRequest(
        method: 'POST',
        uri: Uri.parse('https://example.com/ping'),
        isTelemetry: true,
      );
      await Future.wait([sf.send(req), sf.send(req)]);
      expect(upstreamCalls, equals(2));
    });
  });

  group('CachingPekodexHttpClient', () {
    test(
      'serves fresh hits, revalidates 304, and falls back to stale',
      () async {
        var now = DateTime.utc(2026, 1, 1, 12, 0, 0);
        var call = 0;
        final stub = _StubHttpClient((req) async {
          call++;
          if (call == 1) {
            return PekodexHttpResponse(
              statusCode: 200,
              body: '{"title":"One Piece"}',
              headers: const {'etag': '"v1"'},
              finalUri: req.uri,
              etag: '"v1"',
            );
          }
          if (call == 2) {
            expect(req.headers['If-None-Match'], equals('"v1"'));
            return PekodexHttpResponse(
              statusCode: 304,
              body: '',
              headers: const {'etag': '"v1"'},
              finalUri: req.uri,
              etag: '"v1"',
              notModified: true,
            );
          }
          throw PekodexHttpException(
            'Upstream down',
            statusCode: 503,
            url: req.uri,
          );
        });

        final client = CachingPekodexHttpClient(stub, now: () => now);
        final req = PekodexHttpRequest(
          method: 'GET',
          uri: Uri.parse('https://example.com/manga/1'),
          sourceId: 'demo',
          operation: 'details',
          cacheHint: const PekodexCacheHint(
            ttlSeconds: 60,
            staleWhileRevalidateSeconds: 300,
          ),
        );

        // 1. Cold miss
        final r1 = await client.send(req);
        expect(r1.fromCache, isFalse);
        expect(r1.body, equals('{"title":"One Piece"}'));
        expect(call, equals(1));

        // 2. Fresh cache hit (30s later)
        now = now.add(const Duration(seconds: 30));
        final r2 = await client.send(req);
        expect(r2.fromCache, isTrue);
        expect(call, equals(1));

        // 3. Expired -> conditional 304 revalidation (70s later)
        now = now.add(const Duration(seconds: 70));
        final r3 = await client.send(req);
        expect(r3.fromCache, isTrue);
        expect(r3.notModified, isTrue);
        expect(r3.body, equals('{"title":"One Piece"}'));
        expect(call, equals(2));

        // 4. Expired again + upstream 503 -> stale fallback
        now = now.add(const Duration(seconds: 70));
        final r4 = await client.send(req);
        expect(r4.fromCache, isTrue);
        expect(r4.body, equals('{"title":"One Piece"}'));
        expect(call, equals(3));
      },
    );
  });

  group('PekodexSource optimizations & resilience', () {
    test(
      'populates semantic metadata, cacheHint, and supports incremental chapters stopWhen/onPage',
      () async {
        final manifest = SourceManifest.fromJson({
          'schemaVersion': 1,
          'id': 'demo',
          'name': 'Demo',
          'baseUrl': 'https://demo.example',
          'languages': ['en'],
          'operations': {
            'chapters': {
              'method': 'GET',
              'path': '/chapters?page={{page}}',
              'responseType': 'json',
              'cache': {
                'ttlSeconds': 180,
                'staleWhileRevalidateSeconds': 600,
                'readOnly': true,
              },
              'items': 'items',
              'pagination': {
                'enabled': true,
                'startPage': 1,
                'maxPages': 10,
                'hasNextPage': '{{hasNext}}',
              },
              'map': {'url': 'url', 'name': 'name'},
            },
          },
        });

        final stub = _StubHttpClient((req) async {
          final page = req.uri.queryParameters['page'];
          if (page == '1') {
            return PekodexHttpResponse(
              statusCode: 200,
              body: jsonEncode({
                'hasNext': true,
                'items': [
                  {'url': '/ch/5', 'name': 'Ch 5'},
                  {'url': '/ch/4', 'name': 'Ch 4'},
                  {'url': '/ch/3', 'name': 'Ch 3'},
                ],
              }),
              headers: const {},
              finalUri: req.uri,
            );
          }
          return PekodexHttpResponse(
            statusCode: 200,
            body: jsonEncode({
              'hasNext': false,
              'items': [
                {'url': '/ch/2', 'name': 'Ch 2'},
                {'url': '/ch/1', 'name': 'Ch 1'},
              ],
            }),
            headers: const {},
            finalUri: req.uri,
          );
        });

        final source = PekodexSource(manifest: manifest, httpClient: stub);
        final streamedPages = <int>[];
        final chapters = await source.chapters(
          const PekodexManga(url: '/m/1', title: 'M', sourceId: 'demo'),
          stopWhen: (ch) => ch.url == '/ch/4',
          onPage: (pageChapters, pageIndex) => streamedPages.add(pageIndex),
        );

        expect(stub.requests.length, equals(1));
        expect(stub.requests.first.sourceId, equals('demo'));
        expect(stub.requests.first.operation, equals('chapters'));
        expect(stub.requests.first.language, equals('en'));
        expect(stub.requests.first.effectiveReadOnly, isTrue);
        expect(stub.requests.first.cacheHint?.ttlSeconds, equals(180));
        expect(chapters.map((c) => c.url).toList(), equals(['/ch/5']));
        expect(streamedPages, equals([0]));
      },
    );

    test(
      'fails over automatically to manifest mirrors and notifies observer',
      () async {
        final manifest = SourceManifest.fromJson({
          'schemaVersion': 1,
          'id': 'mirror-src',
          'name': 'MirrorSrc',
          'baseUrl': 'https://primary.example',
          'mirrors': ['https://backup.example'],
          'languages': ['en'],
          'operations': {
            'details': {
              'method': 'GET',
              'path': '/manga/1',
              'responseType': 'json',
              'map': {'title': 'title', 'url': 'url'},
            },
          },
        });

        final observer = _RecordingObserver();
        final stub = _StubHttpClient((req) async {
          if (req.uri.host == 'primary.example') {
            throw PekodexHttpException(
              'Primary unavailable',
              statusCode: 503,
              url: req.uri,
            );
          }
          return PekodexHttpResponse(
            statusCode: 200,
            body: '{"title":"Recovered","url":"/manga/1"}',
            headers: const {},
            finalUri: req.uri,
          );
        });

        final source = PekodexSource(
          manifest: manifest,
          httpClient: stub,
          observer: observer,
        );
        final manga = await source.detailsByUrl('/manga/1');
        expect(manga.title, equals('Recovered'));
        expect(stub.requests.length, equals(2));
        expect(observer.mirrorSwitches.length, equals(1));
        expect(
          observer.mirrorSwitches.first.$2,
          equals('https://primary.example'),
        );
        expect(
          observer.mirrorSwitches.first.$3,
          equals('https://backup.example'),
        );
      },
    );

    test(
      'cancelToken aborts before request and during rate-limit wait',
      () async {
        final token = PekodexCancelToken()..cancel();
        final stub = _StubHttpClient((req) async {
          fail('Should not invoke HTTP when already cancelled');
        });

        final manifest = SourceManifest.fromJson({
          'schemaVersion': 1,
          'id': 'demo',
          'name': 'Demo',
          'baseUrl': 'https://demo.example',
          'languages': ['en'],
          'operations': {
            'details': {
              'method': 'GET',
              'path': '/m/1',
              'responseType': 'json',
              'map': {'title': 'title'},
            },
          },
        });

        final source = PekodexSource(manifest: manifest, httpClient: stub);
        await expectLater(
          () => source.detailsByUrl('/m/1', cancelToken: token),
          throwsA(isA<PekodexCancelledException>()),
        );

        // Cancel during rate limiter wait
        final limiter = PekodexRateLimiter(requestsPerSecond: 1);
        await limiter.acquire('slow.example');
        final waitToken = PekodexCancelToken();
        final waitFuture = limiter.acquire(
          'slow.example',
          cancelToken: waitToken,
        );
        waitToken.cancel();
        await expectLater(
          () => waitFuture,
          throwsA(isA<PekodexCancelledException>()),
        );
      },
    );

    test(
      'DefaultPekodexHttpClient limits WAF scan to 8KB prefix and handles Retry-After',
      () async {
        final hugeBody =
            '${'a' * 12000}Just a moment... cf-browser-verification';
        final mockHttp = MockClient((req) async {
          if (req.url.path == '/large') {
            return http.Response(hugeBody, 403);
          }
          return http.Response(
            'rate limited',
            429,
            headers: {'retry-after': '1'},
          );
        });

        final observer = _RecordingObserver();
        final limiter = PekodexRateLimiter(
          requestsPerSecond: 100,
          onWait: observer.onRateLimitWait,
        );
        final client = DefaultPekodexHttpClient(
          inner: mockHttp,
          rateLimiter: limiter,
          observer: observer,
        );

        // Marker is past 8KB -> should throw regular PekodexHttpException, not PekodexWafException
        await expectLater(
          () => client.send(
            PekodexHttpRequest(
              method: 'GET',
              uri: Uri.parse('https://example.com/large'),
            ),
          ),
          throwsA(isA<PekodexHttpException>()),
        );

        // 429 with Retry-After records backoff
        await expectLater(
          () => client.send(
            PekodexHttpRequest(
              method: 'GET',
              uri: Uri.parse('https://backoff.example/api'),
            ),
          ),
          throwsA(isA<PekodexHttpException>()),
        );
      },
    );
  });
}
