/// Universal, deterministic date parser for Pekodex manifests.
///
/// Supports ISO-8601 timestamps, Unix epochs (seconds or milliseconds, numeric
/// or string), numeric slash/dot/dash dates, localized month names (English,
/// Portuguese, Spanish, French, German, Italian, Russian), and multilingual
/// relative time expressions.
final class PekodexDateParser {
  const PekodexDateParser._();

  static final RegExp _isoZoneRe = RegExp(r'(Z|[+-]\d{2}:?\d{2})$');
  static final RegExp _ymdPrefixRe = RegExp(r'^(\d{4})-(\d{2})-(\d{2})');
  static final RegExp _digitsOnlyRe = RegExp(r'^\d{9,13}$');
  static final RegExp _cjkDateRe = RegExp(
    r'^(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
  );
  static final RegExp _ymdNumericRe = RegExp(
    r'^(\d{4})[./-](\d{1,2})[./-](\d{1,2})(?:[T\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
  );
  static final RegExp _dmyOrMdyNumericRe = RegExp(
    r'^(\d{1,2})[./-](\d{1,2})[./-](\d{4})(?:[T\s]+(\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
  );
  static final RegExp _trailingTimeRe = RegExp(
    r'(?:[T\s,]+)(\d{1,2}):(\d{2})(?::(\d{2}))?(?:\s*(am|pm))?$',
    caseSensitive: false,
  );
  static final RegExp _ordinalSuffixRe = RegExp(
    r'^(\d{1,2})(?:st|nd|rd|th|er|e|o|º|°)$',
    caseSensitive: false,
  );
  static final RegExp _whitespaceRe = RegExp(r'\s+');
  static final RegExp _relativeNumberRe = RegExp(r'\b(\d+)\b');

  /// Parses [raw] into a UTC [DateTime], or returns `null` if unparseable.
  ///
  /// [dateOrder] controls disambiguation of ambiguous numeric dates such as
  /// `03/04/2025` (`'dmy'` by default; pass `'mdy'` for US-style dates).
  /// [now] may be injected for deterministic testing of relative dates.
  static DateTime? parse(
    Object? raw, {
    String tz = 'UTC',
    String dateOrder = 'dmy',
    DateTime? now,
  }) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toUtc();
    if (raw is num) return _fromEpoch(raw.toInt());

    final str = raw.toString().trim();
    if (str.isEmpty) return null;

    // 1. Pure numeric string Unix epoch (seconds or milliseconds)
    if (_digitsOnlyRe.hasMatch(str)) {
      final epoch = int.tryParse(str);
      if (epoch != null) return _fromEpoch(epoch);
    }

    // 2. Direct ISO-8601 (append Z for ISO_LOCAL_DATE_TIME when tz == UTC)
    // Skip bare YYYY-MM-DD here so _ymdNumericRe validates calendar overflow
    // (DateTime.tryParse silently rolls "2025-02-30" over to March 2).
    if (str.contains('T') || _isoZoneRe.hasMatch(str)) {
      final hasZone = _isoZoneRe.hasMatch(str);
      final isoCandidate =
          (!hasZone && tz.toUpperCase() == 'UTC' && str.contains('T'))
          ? '${str}Z'
          : str;
      final iso = DateTime.tryParse(isoCandidate);
      if (iso != null) {
        final datePrefix = _ymdPrefixRe.firstMatch(str);
        if (datePrefix != null) {
          final y = int.parse(datePrefix.group(1)!);
          final m = int.parse(datePrefix.group(2)!);
          final d = int.parse(datePrefix.group(3)!);
          final localCheck = DateTime.utc(y, m, d);
          if (localCheck.year != y ||
              localCheck.month != m ||
              localCheck.day != d) {
            return null;
          }
        }
        return iso.toUtc();
      }
    }

    final referenceNow = (now ?? DateTime.now()).toUtc();

    // 3. Relative keywords and multilingual relative offsets
    final relative = _parseRelative(str, referenceNow);
    if (relative != null) return relative;

    // 4. CJK numeric dates: "2025年05月19日"
    final cjk = _cjkDateRe.firstMatch(str);
    if (cjk != null) {
      return _buildValidatedUtc(
        int.parse(cjk.group(1)!),
        int.parse(cjk.group(2)!),
        int.parse(cjk.group(3)!),
        hour: int.tryParse(cjk.group(4) ?? '') ?? 0,
        minute: int.tryParse(cjk.group(5) ?? '') ?? 0,
        second: int.tryParse(cjk.group(6) ?? '') ?? 0,
      );
    }

    // 5. Numeric YMD: "2025/05/19", "2025.05.19", "2025-5-9 14:30:00"
    final ymd = _ymdNumericRe.firstMatch(str);
    if (ymd != null) {
      return _buildValidatedUtc(
        int.parse(ymd.group(1)!),
        int.parse(ymd.group(2)!),
        int.parse(ymd.group(3)!),
        hour: int.tryParse(ymd.group(4) ?? '') ?? 0,
        minute: int.tryParse(ymd.group(5) ?? '') ?? 0,
        second: int.tryParse(ymd.group(6) ?? '') ?? 0,
      );
    }

    // 6. Numeric DMY or MDY: "29/03/2019", "03/29/2019", "29.03.2019"
    final dmy = _dmyOrMdyNumericRe.firstMatch(str);
    if (dmy != null) {
      final first = int.parse(dmy.group(1)!);
      final second = int.parse(dmy.group(2)!);
      final year = int.parse(dmy.group(3)!);
      final hour = int.tryParse(dmy.group(4) ?? '') ?? 0;
      final minute = int.tryParse(dmy.group(5) ?? '') ?? 0;
      final secondVal = int.tryParse(dmy.group(6) ?? '') ?? 0;

      final preferMdy = dateOrder.toLowerCase().trim() == 'mdy';
      final int day;
      final int month;
      if (first > 12 && second <= 12) {
        day = first;
        month = second;
      } else if (second > 12 && first <= 12) {
        month = first;
        day = second;
      } else if (preferMdy) {
        month = first;
        day = second;
      } else {
        day = first;
        month = second;
      }

      return _buildValidatedUtc(
        year,
        month,
        day,
        hour: hour,
        minute: minute,
        second: secondVal,
      );
    }

    // 7. Localized month-name dates (EN, PT, ES, FR, DE, IT, RU)
    return _parseLocalizedMonthDate(str);
  }

  static DateTime? _fromEpoch(int intVal) {
    if (intVal <= 0) return null;
    // Heuristic: > 10^12 is milliseconds, otherwise seconds
    final ms = intVal > 1000000000000 ? intVal : intVal * 1000;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  static DateTime? _parseLocalizedMonthDate(String raw) {
    var working = raw.trim();
    var hour = 0;
    var minute = 0;
    var second = 0;

    final timeMatch = _trailingTimeRe.firstMatch(working);
    if (timeMatch != null) {
      hour = int.parse(timeMatch.group(1)!);
      minute = int.parse(timeMatch.group(2)!);
      second = int.tryParse(timeMatch.group(3) ?? '') ?? 0;
      final meridiem = timeMatch.group(4)?.toLowerCase();
      if (meridiem == 'pm' && hour < 12) hour += 12;
      if (meridiem == 'am' && hour == 12) hour = 0;
      working = working.substring(0, timeMatch.start).trim();
    }

    final normalized = _normalizeDateTokens(working);
    if (normalized.isEmpty) return null;

    final tokens = normalized.split(' ');
    if (tokens.length != 3) return null;

    // Try Month-Day-Year (e.g. "nov 13 2025", "mar 29 2019")
    final m0 = _monthNumber(tokens[0]);
    if (m0 != null) {
      final day = _parseDayToken(tokens[1]);
      final year = _parseYearToken(tokens[2]);
      if (day != null && year != null) {
        return _buildValidatedUtc(
          year,
          m0,
          day,
          hour: hour,
          minute: minute,
          second: second,
        );
      }
    }

    // Try Day-Month-Year (e.g. "29 marzo 2019", "29 марта 2019", "02 jan 2006")
    final m1 = _monthNumber(tokens[1]);
    if (m1 != null) {
      final day = _parseDayToken(tokens[0]);
      final year = _parseYearToken(tokens[2]);
      if (day != null && year != null) {
        return _buildValidatedUtc(
          year,
          m1,
          day,
          hour: hour,
          minute: minute,
          second: second,
        );
      }

      // Try Year-Month-Day (e.g. "2019 mar 29")
      final yearFirst = _parseYearToken(tokens[0]);
      final dayLast = _parseDayToken(tokens[2]);
      if (yearFirst != null && dayLast != null) {
        return _buildValidatedUtc(
          yearFirst,
          m1,
          dayLast,
          hour: hour,
          minute: minute,
          second: second,
        );
      }
    }

    return null;
  }

  static DateTime? _parseRelative(String raw, DateTime now) {
    final normalized = _stripAccents(
      raw.toLowerCase().trim(),
    ).replaceAll(RegExp(r'[,!?.]+$'), '').replaceAll(_whitespaceRe, ' ').trim();

    if (normalized.isEmpty) return null;

    // Keyword relative dates
    if (_justNowKeywords.contains(normalized)) return now;
    if (_todayKeywords.contains(normalized)) {
      return DateTime.utc(now.year, now.month, now.day);
    }
    if (_yesterdayKeywords.contains(normalized)) {
      final y = now.subtract(const Duration(days: 1));
      return DateTime.utc(y.year, y.month, y.day);
    }

    // Must contain a relative indicator (ago, atras, ha, hace, il y a, vor, fa, назад)
    // or compact form like "2h ago", "5m ago".
    final hasMarker = _relativeMarkers.any(normalized.contains);
    if (!hasMarker) return null;

    final spaced = normalized.replaceAllMapped(
      RegExp(r'(\d+)([a-zа-яё]+)'),
      (m) => '${m.group(1)} ${m.group(2)}',
    );
    final numberMatch = _relativeNumberRe.firstMatch(spaced);
    final amount = numberMatch != null
        ? int.tryParse(numberMatch.group(1)!)
        : (_singularArticleRe.hasMatch(spaced) ? 1 : null);
    if (amount == null || amount < 0) return null;

    final unit = _detectRelativeUnit(spaced);
    if (unit == null) return null;

    return switch (unit) {
      _RelativeUnit.second => now.subtract(Duration(seconds: amount)),
      _RelativeUnit.minute => now.subtract(Duration(minutes: amount)),
      _RelativeUnit.hour => now.subtract(Duration(hours: amount)),
      _RelativeUnit.day => now.subtract(Duration(days: amount)),
      _RelativeUnit.week => now.subtract(Duration(days: amount * 7)),
      _RelativeUnit.month => now.subtract(Duration(days: amount * 30)),
      _RelativeUnit.year => now.subtract(Duration(days: amount * 365)),
    };
  }

  static _RelativeUnit? _detectRelativeUnit(String spaced) {
    final tokens = spaced.split(_whitespaceRe);
    // Prefer multi-character units anywhere in the phrase, and only match
    // single-letter shorthand units (s, m, h, d, w, y, ч) when immediately
    // following a numeric token (so French "il y a 2 semaines" doesn't match "y").
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      if (token.length == 1) continue;
      final unit = _relativeUnits[token];
      if (unit != null) return unit;
    }
    for (var i = 1; i < tokens.length; i++) {
      final token = tokens[i];
      if (token.length != 1) continue;
      if (int.tryParse(tokens[i - 1]) == null) continue;
      final unit = _relativeUnits[token];
      if (unit != null) return unit;
    }
    return null;
  }

  static String _normalizeDateTokens(String raw) {
    var s = _stripAccents(raw.toLowerCase().trim());
    // Replace punctuation separators with spaces
    s = s
        .replaceAll(',', ' ')
        .replaceAll('.', ' ')
        .replaceAll('-', ' ')
        .replaceAll('/', ' ')
        .replaceAll("'", ' ');
    s = s.replaceAll(_whitespaceRe, ' ').trim();
    if (s.isEmpty) return '';

    final parts = s.split(' ');
    final filtered = <String>[];
    for (final part in parts) {
      if (part.isEmpty || _connectorStopwords.contains(part)) continue;
      filtered.add(part);
    }
    return filtered.join(' ');
  }

  static int? _parseDayToken(String token) {
    final direct = int.tryParse(token);
    if (direct != null && direct >= 1 && direct <= 31) return direct;
    final ord = _ordinalSuffixRe.firstMatch(token);
    if (ord != null) {
      final val = int.tryParse(ord.group(1)!);
      if (val != null && val >= 1 && val <= 31) return val;
    }
    return null;
  }

  static int? _parseYearToken(String token) {
    if (token.length != 4) return null;
    final val = int.tryParse(token);
    if (val != null && val >= 1900 && val <= 2199) return val;
    return null;
  }

  static int? _monthNumber(String token) => _monthAliases[token];

  static DateTime? _buildValidatedUtc(
    int year,
    int month,
    int day, {
    int hour = 0,
    int minute = 0,
    int second = 0,
  }) {
    if (year < 1900 || year > 2199) return null;
    if (month < 1 || month > 12) return null;
    if (day < 1 || day > 31) return null;
    if (hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59 ||
        second < 0 ||
        second > 59) {
      return null;
    }
    final dt = DateTime.utc(year, month, day, hour, minute, second);
    // Reject calendar overflow (e.g. Feb 30 -> Mar 2)
    if (dt.year != year || dt.month != month || dt.day != day) return null;
    return dt;
  }

  static String _stripAccents(String value) {
    final buffer = StringBuffer();
    for (var i = 0; i < value.length; i++) {
      final ch = value[i];
      buffer.write(_accentMap[ch] ?? ch);
    }
    return buffer.toString();
  }

  static const Map<String, String> _accentMap = {
    'á': 'a',
    'à': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'ç': 'c',
    'é': 'e',
    'è': 'e',
    'ê': 'e',
    'ë': 'e',
    'í': 'i',
    'ì': 'i',
    'î': 'i',
    'ï': 'i',
    'ñ': 'n',
    'ó': 'o',
    'ò': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ú': 'u',
    'ù': 'u',
    'û': 'u',
    'ü': 'u',
    'ё': 'е',
  };

  static const Set<String> _connectorStopwords = {
    'de',
    'del',
    'd',
    'du',
    'of',
    'г',
    'года',
  };

  static const Map<String, int> _monthAliases = {
    // January (EN, PT, ES, FR, DE, IT, RU)
    'jan': 1,
    'january': 1,
    'janeiro': 1,
    'ene': 1,
    'enero': 1,
    'janv': 1,
    'janvier': 1,
    'gen': 1,
    'gennaio': 1,
    'januar': 1,
    'янв': 1,
    'январь': 1,
    'января': 1,
    // February
    'feb': 2,
    'february': 2,
    'fev': 2,
    'fevereiro': 2,
    'febrero': 2,
    'fevr': 2,
    'fevrier': 2,
    'febb': 2,
    'febbraio': 2,
    'februar': 2,
    'фев': 2,
    'февр': 2,
    'февраль': 2,
    'февраля': 2,
    // March
    'mar': 3,
    'march': 3,
    'marco': 3,
    'marzo': 3,
    'mars': 3,
    'marz': 3,
    'maerz': 3,
    'мар': 3,
    'март': 3,
    'марта': 3,
    // April
    'apr': 4,
    'april': 4,
    'abr': 4,
    'abril': 4,
    'avr': 4,
    'avril': 4,
    'aprile': 4,
    'апр': 4,
    'апрель': 4,
    'апреля': 4,
    // May
    'may': 5,
    'mai': 5,
    'maio': 5,
    'mayo': 5,
    'mag': 5,
    'maggio': 5,
    'май': 5,
    'мая': 5,
    // June
    'jun': 6,
    'june': 6,
    'junho': 6,
    'junio': 6,
    'juin': 6,
    'giu': 6,
    'giugno': 6,
    'juni': 6,
    'июн': 6,
    'июнь': 6,
    'июня': 6,
    // July
    'jul': 7,
    'july': 7,
    'julho': 7,
    'julio': 7,
    'juil': 7,
    'juillet': 7,
    'lug': 7,
    'luglio': 7,
    'juli': 7,
    'июл': 7,
    'июль': 7,
    'июля': 7,
    // August
    'aug': 8,
    'august': 8,
    'ago': 8,
    'agosto': 8,
    'aout': 8,
    'авг': 8,
    'август': 8,
    'августа': 8,
    // September
    'sep': 9,
    'sept': 9,
    'september': 9,
    'set': 9,
    'sett': 9,
    'setembro': 9,
    'septiembre': 9,
    'septembre': 9,
    'settembre': 9,
    'сен': 9,
    'сент': 9,
    'сентябрь': 9,
    'сентября': 9,
    // October
    'oct': 10,
    'october': 10,
    'out': 10,
    'outubro': 10,
    'octubre': 10,
    'octobre': 10,
    'ott': 10,
    'ottobre': 10,
    'okt': 10,
    'oktober': 10,
    'окт': 10,
    'октябрь': 10,
    'октября': 10,
    // November
    'nov': 11,
    'november': 11,
    'novembro': 11,
    'noviembre': 11,
    'novembre': 11,
    'ноя': 11,
    'нояб': 11,
    'ноябрь': 11,
    'ноября': 11,
    // December
    'dec': 12,
    'december': 12,
    'dez': 12,
    'dezembro': 12,
    'diciembre': 12,
    'dic': 12,
    'dicembre': 12,
    'decembre': 12,
    'dezember': 12,
    'дек': 12,
    'декабрь': 12,
    'декабря': 12,
  };

  static const Set<String> _justNowKeywords = {
    'just now',
    'now',
    'agora',
    'agora mesmo',
    'ahora',
    'ahora mismo',
    'maintenant',
    "a l'instant",
    'gerade eben',
    'jetzt',
    'adesso',
    'ora',
    'только что',
    'сейчас',
  };

  static const Set<String> _todayKeywords = {
    'today',
    'hoje',
    'hoy',
    "aujourd'hui",
    'heute',
    'oggi',
    'сегодня',
  };

  static const Set<String> _yesterdayKeywords = {
    'yesterday',
    'ontem',
    'ayer',
    'hier',
    'gestern',
    'ieri',
    'вчера',
  };

  static const List<String> _relativeMarkers = [
    'ago',
    'atras',
    'ha ',
    'hace ',
    'il y a ',
    'vor ',
    ' fa',
    'назад',
  ];

  static final RegExp _singularArticleRe = RegExp(
    r'\b(a|an|un|una|um|uma|une|ein|eine|einem|einer)\b',
  );

  static const Map<String, _RelativeUnit> _relativeUnits = {
    // Seconds
    's': _RelativeUnit.second,
    'sec': _RelativeUnit.second,
    'secs': _RelativeUnit.second,
    'second': _RelativeUnit.second,
    'seconds': _RelativeUnit.second,
    'seg': _RelativeUnit.second,
    'segundo': _RelativeUnit.second,
    'segundos': _RelativeUnit.second,
    'seconde': _RelativeUnit.second,
    'secondes': _RelativeUnit.second,
    'sekunde': _RelativeUnit.second,
    'sekunden': _RelativeUnit.second,
    'secondo': _RelativeUnit.second,
    'secondi': _RelativeUnit.second,
    'сек': _RelativeUnit.second,
    'секунду': _RelativeUnit.second,
    'секунды': _RelativeUnit.second,
    'секунд': _RelativeUnit.second,
    // Minutes
    'm': _RelativeUnit.minute,
    'min': _RelativeUnit.minute,
    'mins': _RelativeUnit.minute,
    'minute': _RelativeUnit.minute,
    'minutes': _RelativeUnit.minute,
    'minuto': _RelativeUnit.minute,
    'minutos': _RelativeUnit.minute,
    'minuten': _RelativeUnit.minute,
    'minuti': _RelativeUnit.minute,
    'мин': _RelativeUnit.minute,
    'минуту': _RelativeUnit.minute,
    'минуты': _RelativeUnit.minute,
    'минут': _RelativeUnit.minute,
    // Hours
    'h': _RelativeUnit.hour,
    'hr': _RelativeUnit.hour,
    'hrs': _RelativeUnit.hour,
    'hour': _RelativeUnit.hour,
    'hours': _RelativeUnit.hour,
    'hora': _RelativeUnit.hour,
    'horas': _RelativeUnit.hour,
    'heure': _RelativeUnit.hour,
    'heures': _RelativeUnit.hour,
    'stunde': _RelativeUnit.hour,
    'stunden': _RelativeUnit.hour,
    'ora': _RelativeUnit.hour,
    'ore': _RelativeUnit.hour,
    'ч': _RelativeUnit.hour,
    'час': _RelativeUnit.hour,
    'часа': _RelativeUnit.hour,
    'часов': _RelativeUnit.hour,
    // Days
    'd': _RelativeUnit.day,
    'day': _RelativeUnit.day,
    'days': _RelativeUnit.day,
    'dia': _RelativeUnit.day,
    'dias': _RelativeUnit.day,
    'jour': _RelativeUnit.day,
    'jours': _RelativeUnit.day,
    'tag': _RelativeUnit.day,
    'tage': _RelativeUnit.day,
    'tagen': _RelativeUnit.day,
    'giorno': _RelativeUnit.day,
    'giorni': _RelativeUnit.day,
    'день': _RelativeUnit.day,
    'дня': _RelativeUnit.day,
    'дней': _RelativeUnit.day,
    // Weeks
    'w': _RelativeUnit.week,
    'wk': _RelativeUnit.week,
    'wks': _RelativeUnit.week,
    'week': _RelativeUnit.week,
    'weeks': _RelativeUnit.week,
    'semana': _RelativeUnit.week,
    'semanas': _RelativeUnit.week,
    'semaine': _RelativeUnit.week,
    'semaines': _RelativeUnit.week,
    'woche': _RelativeUnit.week,
    'wochen': _RelativeUnit.week,
    'settimana': _RelativeUnit.week,
    'settimane': _RelativeUnit.week,
    'неделю': _RelativeUnit.week,
    'недели': _RelativeUnit.week,
    'недель': _RelativeUnit.week,
    // Months
    'mo': _RelativeUnit.month,
    'mos': _RelativeUnit.month,
    'month': _RelativeUnit.month,
    'months': _RelativeUnit.month,
    'mes': _RelativeUnit.month,
    'meses': _RelativeUnit.month,
    'mois': _RelativeUnit.month,
    'monat': _RelativeUnit.month,
    'monate': _RelativeUnit.month,
    'monaten': _RelativeUnit.month,
    'mese': _RelativeUnit.month,
    'mesi': _RelativeUnit.month,
    'месяц': _RelativeUnit.month,
    'месяца': _RelativeUnit.month,
    'месяцев': _RelativeUnit.month,
    // Years
    'y': _RelativeUnit.year,
    'yr': _RelativeUnit.year,
    'yrs': _RelativeUnit.year,
    'year': _RelativeUnit.year,
    'years': _RelativeUnit.year,
    'ano': _RelativeUnit.year,
    'anos': _RelativeUnit.year,
    'an': _RelativeUnit.year,
    'ans': _RelativeUnit.year,
    'jahr': _RelativeUnit.year,
    'jahre': _RelativeUnit.year,
    'jahren': _RelativeUnit.year,
    'anno': _RelativeUnit.year,
    'anni': _RelativeUnit.year,
    'год': _RelativeUnit.year,
    'года': _RelativeUnit.year,
    'лет': _RelativeUnit.year,
  };
}

enum _RelativeUnit { second, minute, hour, day, week, month, year }
