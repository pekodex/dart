import 'package:pekodex/pekodex.dart';
import 'package:test/test.dart';

String _ymd(DateTime dt) {
  final utc = dt.toUtc();
  final m = utc.month.toString().padLeft(2, '0');
  final d = utc.day.toString().padLeft(2, '0');
  return '${utc.year}-$m-$d';
}

void main() {
  group('PekodexDateParser localized month names', () {
    final cases = <String, (String input, String expected)>{
      'english short month comma': ('Nov 13, 2025', '2025-11-13'),
      'english short month zero padded': ('Dec 01, 2025', '2025-12-01'),
      'english full month comma': ('January 5, 2024', '2024-01-05'),
      'english day month year': ('2 Jan 2006', '2006-01-02'),
      'english day dash month year': ('02-Jan-2006', '2006-01-02'),
      'english ordinal suffix': ('May 21st, 2025', '2025-05-21'),
      'spanish abbreviated month with dot': ('mar. 29, 2019', '2019-03-29'),
      'spanish full month with de': ('29 de marzo de 2019', '2019-03-29'),
      'spanish enero': ('15 de enero del 2023', '2023-01-15'),
      'portuguese accented month': ('29 março 2019', '2019-03-29'),
      'portuguese abbreviated with de': ('19 de mai. de 2025', '2025-05-19'),
      'portuguese fevereiro': ('08 de fevereiro de 2024', '2024-02-08'),
      'portuguese outubro': ('out. 12, 2025', '2025-10-12'),
      'french accented month': ('29 août 2019', '2019-08-29'),
      'french fevrier': ('14 février 2024', '2024-02-14'),
      'french decembre': ('1er décembre 2025', '2025-12-01'),
      'italian abbreviated month': ('29 set. 2019', '2019-09-29'),
      'italian maggio': ('10 maggio 2024', '2024-05-10'),
      'italian ottobre': ('ott. 3, 2023', '2023-10-03'),
      'german umlaut month': ('29 März 2019', '2019-03-29'),
      'german oktober': ('03. Oktober 2024', '2024-10-03'),
      'german dezember': ('dez. 24, 2020', '2020-12-24'),
      'russian genitive month': ('29 марта 2019', '2019-03-29'),
      'russian abbreviated month with dot': ('29 дек. 2019', '2019-12-29'),
      'russian with year suffix': ('19 мая 2025 г.', '2025-05-19'),
      'russian august genitive': ('5 августа 2024', '2024-08-05'),
      'year month day': ('2025 May 19', '2025-05-19'),
    };

    for (final entry in cases.entries) {
      test(entry.key, () {
        final parsed = PekodexDateParser.parse(entry.value.$1);
        expect(parsed, isNotNull, reason: 'input: ${entry.value.$1}');
        expect(_ymd(parsed!), equals(entry.value.$2));
      });
    }

    test('parses localized month date with trailing time', () {
      final parsed = PekodexDateParser.parse('Nov 13, 2025 14:35:10');
      expect(parsed, equals(DateTime.utc(2025, 11, 13, 14, 35, 10)));

      final pm = PekodexDateParser.parse('May 19, 2025 2:15 PM');
      expect(pm, equals(DateTime.utc(2025, 5, 19, 14, 15)));
    });
  });

  group('PekodexDateParser numeric, ISO, CJK, and epoch formats', () {
    test('parses ISO-8601 and Unix epochs (num and string)', () {
      expect(
        PekodexDateParser.parse('2026-11-10T14:30:00'),
        equals(DateTime.utc(2026, 11, 10, 14, 30)),
      );
      expect(
        PekodexDateParser.parse(1747612800),
        equals(DateTime.utc(2025, 5, 19)),
      );
      expect(
        PekodexDateParser.parse('1747612800'),
        equals(DateTime.utc(2025, 5, 19)),
      );
      expect(
        PekodexDateParser.parse('1747612800000'),
        equals(DateTime.utc(2025, 5, 19)),
      );
    });

    test('parses slash, dot, dash, and CJK numeric dates', () {
      expect(_ymd(PekodexDateParser.parse('2025/05/19')!), '2025-05-19');
      expect(_ymd(PekodexDateParser.parse('29.03.2019')!), '2019-03-29');
      expect(_ymd(PekodexDateParser.parse('29/03/2019')!), '2019-03-29');
      expect(_ymd(PekodexDateParser.parse('03/29/2019')!), '2019-03-29');
      expect(_ymd(PekodexDateParser.parse('2025年5月19日')!), '2025-05-19');
    });

    test('disambiguates numeric dates with dateOrder option', () {
      expect(
        _ymd(PekodexDateParser.parse('03/04/2025', dateOrder: 'dmy')!),
        '2025-04-03',
      );
      expect(
        _ymd(PekodexDateParser.parse('03/04/2025', dateOrder: 'mdy')!),
        '2025-03-04',
      );
    });

    test('rejects invalid calendar dates and garbage strings', () {
      expect(PekodexDateParser.parse('2025-02-30'), isNull);
      expect(PekodexDateParser.parse('31/02/2025'), isNull);
      expect(PekodexDateParser.parse('Feb 30, 2025'), isNull);
      expect(PekodexDateParser.parse('Desconhecido'), isNull);
      expect(PekodexDateParser.parse(''), isNull);
      expect(PekodexDateParser.parse(null), isNull);
    });
  });

  group('PekodexDateParser multilingual relative dates', () {
    final now = DateTime.utc(2026, 6, 15, 12, 0, 0);

    test('parses relative keywords across languages', () {
      expect(
        PekodexDateParser.parse('today', now: now),
        equals(DateTime.utc(2026, 6, 15)),
      );
      expect(
        PekodexDateParser.parse('hoje', now: now),
        equals(DateTime.utc(2026, 6, 15)),
      );
      expect(
        PekodexDateParser.parse('сегодня', now: now),
        equals(DateTime.utc(2026, 6, 15)),
      );
      expect(
        PekodexDateParser.parse('yesterday', now: now),
        equals(DateTime.utc(2026, 6, 14)),
      );
      expect(
        PekodexDateParser.parse('ontem', now: now),
        equals(DateTime.utc(2026, 6, 14)),
      );
      expect(
        PekodexDateParser.parse('gestern', now: now),
        equals(DateTime.utc(2026, 6, 14)),
      );
      expect(
        PekodexDateParser.parse('вчера', now: now),
        equals(DateTime.utc(2026, 6, 14)),
      );
      expect(PekodexDateParser.parse('agora', now: now), equals(now));
    });

    test('parses relative offsets in EN, PT, ES, FR, DE, IT, RU', () {
      expect(
        PekodexDateParser.parse('2 hours ago', now: now),
        equals(now.subtract(const Duration(hours: 2))),
      );
      expect(
        PekodexDateParser.parse('5m ago', now: now),
        equals(now.subtract(const Duration(minutes: 5))),
      );
      expect(
        PekodexDateParser.parse('há 3 horas', now: now),
        equals(now.subtract(const Duration(hours: 3))),
      );
      expect(
        PekodexDateParser.parse('2 dias atrás', now: now),
        equals(now.subtract(const Duration(days: 2))),
      );
      expect(
        PekodexDateParser.parse('hace 4 días', now: now),
        equals(now.subtract(const Duration(days: 4))),
      );
      expect(
        PekodexDateParser.parse('il y a 2 semaines', now: now),
        equals(now.subtract(const Duration(days: 14))),
      );
      expect(
        PekodexDateParser.parse('vor 3 Stunden', now: now),
        equals(now.subtract(const Duration(hours: 3))),
      );
      expect(
        PekodexDateParser.parse('5 giorni fa', now: now),
        equals(now.subtract(const Duration(days: 5))),
      );
      expect(
        PekodexDateParser.parse('2 часа назад', now: now),
        equals(now.subtract(const Duration(hours: 2))),
      );
    });
  });

  group('PekodexTransforms integration', () {
    test('supports parseDate with dateOrder and regex alias', () {
      final date = PekodexTransforms.applyAll(' 03/04/2025 ', const [
        {'op': 'trim'},
        {'op': 'parseDate', 'dateOrder': 'mdy'},
      ]);
      expect(date, equals(DateTime.utc(2025, 3, 4)));

      final id = PekodexTransforms.applyAll(
        'https://br.novelcool.com/chapter/Cap-tulo-196/13511972/',
        const [
          {
            'op': 'regex',
            'pattern': r'/([0-9]+)(?:-\d+-\d+)?(?:\.html|/)?$',
            'group': 1,
          },
        ],
      );
      expect(id, equals('13511972'));
    });
  });
}
