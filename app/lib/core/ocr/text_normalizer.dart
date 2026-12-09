import '../../domain/strip_metadata.dart';
import 'normalized_ocr_text.dart';
import 'ocr_result.dart';

/// Deterministic, offline text normalizer for raw medicine-strip OCR output.
///
/// Preserves [OcrResult.rawText] and every original line, flags likely
/// packaging noise rather than discarding it, and produces bounded,
/// deduplicated search queries without guessing medicine identity.
class TextNormalizer {
  const TextNormalizer();

  static final RegExp _whitespaceRe = RegExp(r'\s+');
  static final RegExp _edgePunctRe = RegExp(
    r'''^[\s.,;:|/\\\-_#*~()\[\]"'!?]+|[\s.,;:|/\\\-_#*~()\[\]"'!?]+$''',
  );
  static final RegExp _numericConfusionRe = RegExp(r'^[0-9OolI]+(?:\.[0-9OolI]+)?$');
  static final RegExp _hasDigitRe = RegExp(r'[0-9]');
  static final RegExp _alphaWordRe = RegExp(r'[A-Za-z]{2,}');

  static const Set<String> _dosageUnits = {
    'mg',
    'ml',
    'mcg',
    'ug',
    'iu',
    'g',
    'gm',
    'kg',
  };

  static const Set<String> _dosageFormsAndStandards = {
    'tablet',
    'tablets',
    'tab',
    'tabs',
    'capsule',
    'capsules',
    'cap',
    'caps',
    'syrup',
    'suspension',
    'gel',
    'cream',
    'ointment',
    'drops',
    'injection',
    'inj',
    'ip',
    'bp',
    'usp',
  };

  static final RegExp _noiseKeywordsRe = RegExp(
    r'\b('
    r'b\.?\s*no|batch(\s*no)?|lot(\s*no)?|'
    r'exp(\.|iry)?|mfg(\.|d)?|mfd|use\s+before|best\s+before|'
    r'm\.?r\.?p\.?|rs\.?|inr|'
    r'lic(\.|ense)?\s*no|mfg\.?\s*lic|schedule\s+[hgx]|'
    r'prescription\s+drug|not\s+to\s+be\s+sold|'
    r'store\s+(in|at|below)|protect(ed)?\s+from|keep\s+out\s+of\s+reach|'
    r'marketed\s+by|manufactured\s+by|mfg\.?\s*by|for\s+external\s+use'
    r')\b',
    caseSensitive: false,
  );

  static final RegExp _currencyOrDateRe = RegExp(
    r'₹|\b\d{1,2}[/\-]\d{2,4}\b',
  );

  static final RegExp _batchExtractRe = RegExp(
    r'\b(?:b\.?\s*no|batch(?:\s*no)?|lot(?:\s*no)?)\b[:.\s#-]*([A-Za-z0-9][A-Za-z0-9\-/]{1,19})',
    caseSensitive: false,
  );

  static final RegExp _expiryNumericRe = RegExp(
    r'\b(?:exp(?:\.|iry)?(?:\s*date)?|use\s+before|best\s+before)\b[:.\s#-]*(\d{1,2})[/\-](\d{2,4})',
    caseSensitive: false,
  );

  static final RegExp _expiryMonthNameRe = RegExp(
    r'\b(?:exp(?:\.|iry)?(?:\s*date)?|use\s+before|best\s+before)\b[:.\s#-]*(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*[\s/\-,]+(\d{2,4})',
    caseSensitive: false,
  );

  static const Map<String, int> _monthMap = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'sept': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };

  /// Normalizes [ocrResult] into structured lines and deduplicated search queries.
  NormalizedOcrText normalize(OcrResult ocrResult) {
    final normalizedLines = <NormalizedOcrLine>[];
    final queries = <String>[];
    final seenQueriesLower = <String>{};
    String? batchNumber;
    String? expiryDateText;
    DateTime? expiryDate;

    void addQuery(String query) {
      final trimmed = query.trim();
      if (trimmed.isEmpty) return;
      if (!_hasUsableMedicineToken(trimmed)) return;
      final lower = trimmed.toLowerCase();
      if (seenQueriesLower.add(lower)) {
        queries.add(trimmed);
      }
    }

    for (final original in ocrResult.lines) {
      final cleaned = _cleanLine(original);
      if (cleaned.isEmpty) {
        normalizedLines.add(
          NormalizedOcrLine(
            originalLine: original,
            normalizedLine: '',
            isLikelyNoise: true,
          ),
        );
        continue;
      }

      batchNumber ??= _extractBatchNumber(original);
      if (expiryDateText == null) {
        final parsedExpiry = _extractExpiry(original);
        if (parsedExpiry != null) {
          expiryDateText = parsedExpiry.$1;
          expiryDate = parsedExpiry.$2;
        }
      }

      final isNoise = _isPackagingNoise(cleaned) || !_hasUsableMedicineToken(cleaned);

      normalizedLines.add(
        NormalizedOcrLine(
          originalLine: original,
          normalizedLine: cleaned,
          isLikelyNoise: isNoise,
        ),
      );

      if (isNoise) continue;

      for (final q in _extractQueriesFromLine(cleaned)) {
        addQuery(q);
      }
    }

    return NormalizedOcrText(
      rawText: ocrResult.rawText,
      lines: normalizedLines,
      candidateQueries: queries,
      stripMetadata: StripMetadata(
        batchNumber: batchNumber,
        expiryDateText: expiryDateText,
        expiryDate: expiryDate,
      ),
    );
  }

  String? _extractBatchNumber(String line) {
    final match = _batchExtractRe.firstMatch(line);
    if (match == null) return null;
    final value = match.group(1)?.trim();
    if (value == null || value.isEmpty) return null;
    return value;
  }

  (String, DateTime)? _extractExpiry(String line) {
    final numMatch = _expiryNumericRe.firstMatch(line);
    if (numMatch != null) {
      final month = int.tryParse(numMatch.group(1)!);
      final rawYear = int.tryParse(numMatch.group(2)!);
      if (month != null && month >= 1 && month <= 12 && rawYear != null) {
        final year = rawYear < 100 ? 2000 + rawYear : rawYear;
        final label = '${month.toString().padLeft(2, '0')}/$year';
        return (label, DateTime(year, month + 1, 0));
      }
    }

    final nameMatch = _expiryMonthNameRe.firstMatch(line);
    if (nameMatch != null) {
      final monthKey = nameMatch.group(1)!.toLowerCase();
      final month = _monthMap[monthKey];
      final rawYear = int.tryParse(nameMatch.group(2)!);
      if (month != null && rawYear != null) {
        final year = rawYear < 100 ? 2000 + rawYear : rawYear;
        final label = '${month.toString().padLeft(2, '0')}/$year';
        return (label, DateTime(year, month + 1, 0));
      }
    }

    return null;
  }

  String _cleanLine(String line) {
    var cleaned = line.replaceAll(_whitespaceRe, ' ').trim();
    cleaned = cleaned.replaceAll(_edgePunctRe, '').trim();
    if (cleaned.isEmpty) return '';

    final tokens = cleaned.split(' ');
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i];
      final nextLower = i + 1 < tokens.length ? tokens[i + 1].toLowerCase() : '';
      final followedByUnit = _dosageUnits.contains(nextLower);

      // Fix O/o -> 0 and l/I -> 1 only in numeric/strength tokens.
      if (_numericConfusionRe.hasMatch(token) &&
          (_hasDigitRe.hasMatch(token) || followedByUnit)) {
        tokens[i] = token
            .replaceAll('O', '0')
            .replaceAll('o', '0')
            .replaceAll('l', '1')
            .replaceAll('I', '1');
      }
    }

    return tokens.join(' ');
  }

  bool _isPackagingNoise(String cleaned) {
    if (_noiseKeywordsRe.hasMatch(cleaned)) return true;
    if (_currencyOrDateRe.hasMatch(cleaned)) return true;
    return false;
  }

  /// Returns true if [text] contains at least one alphabetic word (>= 2 chars)
  /// that is not purely a dosage unit or dosage form keyword.
  bool _hasUsableMedicineToken(String text) {
    for (final match in _alphaWordRe.allMatches(text)) {
      final word = match.group(0)!.toLowerCase();
      if (!_dosageUnits.contains(word) &&
          !_dosageFormsAndStandards.contains(word)) {
        return true;
      }
    }
    return false;
  }

  List<String> _extractQueriesFromLine(String cleaned) {
    final results = <String>[];
    final tokens = cleaned.split(' ');

    // 1. Strip trailing dosage unit (e.g. "Crocin 500 mg" -> "Crocin 500").
    final withoutTrailingUnit = _stripTrailingTokens(
      tokens,
      (t) => _dosageUnits.contains(t.toLowerCase()),
    );
    if (withoutTrailingUnit.isNotEmpty) {
      results.add(withoutTrailingUnit.join(' '));
    }

    // 2. Strip trailing dosage forms/standards and trailing numbers
    //    (e.g. "Crocin 500 mg" -> "Crocin", "Paracetamol Tablets IP" -> "Paracetamol").
    final coreTokens = _stripTrailingTokens(
      withoutTrailingUnit,
      (t) {
        final lower = t.toLowerCase();
        return _dosageFormsAndStandards.contains(lower) ||
            _dosageUnits.contains(lower) ||
            _numericConfusionRe.hasMatch(t) && _hasDigitRe.hasMatch(t);
      },
    );
    if (coreTokens.isNotEmpty) {
      final core = coreTokens.join(' ');
      if (core.toLowerCase() != withoutTrailingUnit.join(' ').toLowerCase()) {
        results.add(core);
      }
    }

    // 3. Preserve the full normalized line (with strength & unit) as well.
    if (cleaned.toLowerCase() != withoutTrailingUnit.join(' ').toLowerCase()) {
      results.add(cleaned);
    }

    return results;
  }

  List<String> _stripTrailingTokens(
    List<String> tokens,
    bool Function(String token) predicate,
  ) {
    var end = tokens.length;
    while (end > 0 && predicate(tokens[end - 1])) {
      end--;
    }
    return tokens.sublist(0, end);
  }
}
