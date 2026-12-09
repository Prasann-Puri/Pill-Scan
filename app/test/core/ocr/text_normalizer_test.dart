import 'package:flutter_test/flutter_test.dart';
import 'package:pillsafe/core/ocr/ocr_result.dart';
import 'package:pillsafe/core/ocr/text_normalizer.dart';

void main() {
  const normalizer = TextNormalizer();

  group('TextNormalizer', () {
    test('preserves rawText and originalLine verbatim', () {
      const raw = '  Crocin   500 mg!! \n  B.No. 12345  ';
      final ocr = OcrResult.success(
        rawText: raw,
        lines: const ['  Crocin   500 mg!! ', '  B.No. 12345  '],
      );

      final result = normalizer.normalize(ocr);

      expect(result.rawText, raw);
      expect(result.lines.length, 2);
      expect(result.lines[0].originalLine, '  Crocin   500 mg!! ');
      expect(result.lines[0].normalizedLine, 'Crocin 500 mg');
      expect(result.lines[0].isLikelyNoise, isFalse);
      expect(result.lines[1].originalLine, '  B.No. 12345  ');
      expect(result.lines[1].isLikelyNoise, isTrue);
    });

    test('preserves strengths and units on medicine lines and emits queries',
        () {
      final ocr = OcrResult.success(
        rawText: 'Crocin 500 mg\nDolo 650 mg\nAmoxil 5 ml',
        lines: const ['Crocin 500 mg', 'Dolo 650 mg', 'Amoxil 5 ml'],
      );

      final result = normalizer.normalize(ocr);

      expect(result.lines[0].normalizedLine, 'Crocin 500 mg');
      expect(result.lines[1].normalizedLine, 'Dolo 650 mg');
      expect(result.lines[2].normalizedLine, 'Amoxil 5 ml');
      expect(result.candidateQueries, containsAll(['Crocin 500', 'Crocin']));
      expect(result.candidateQueries, containsAll(['Dolo 650', 'Dolo']));
      expect(result.candidateQueries, containsAll(['Amoxil 5', 'Amoxil']));
    });

    test('handles dosage-form suffixes like Paracetamol Tablets IP', () {
      final ocr = OcrResult.success(
        rawText: 'Paracetamol Tablets IP',
        lines: const ['Paracetamol Tablets IP'],
      );

      final result = normalizer.normalize(ocr);

      expect(result.lines.single.isLikelyNoise, isFalse);
      expect(result.candidateQueries, contains('Paracetamol'));
    });

    test('fixes common numeric OCR confusion in strength contexts only', () {
      final ocr = OcrResult.success(
        rawText: 'Crocin 5OO mg\nDolo 65O',
        lines: const ['Crocin 5OO mg', 'Dolo 65O'],
      );

      final result = normalizer.normalize(ocr);

      expect(result.lines[0].normalizedLine, 'Crocin 500 mg');
      expect(result.lines[1].normalizedLine, 'Dolo 650');
      expect(result.candidateQueries, containsAll(['Crocin 500', 'Crocin']));
      expect(result.candidateQueries, containsAll(['Dolo 650', 'Dolo']));
    });

    test('flags batch, expiry, MRP, and manufacturer boilerplate as noise', () {
      final ocr = OcrResult.success(
        rawText: 'Batch No. 12345\nEXP 12/2027\nM.R.P. Rs. 35.00\nMarketed by ABC Pharma',
        lines: const [
          'Batch No. 12345',
          'EXP 12/2027',
          'M.R.P. Rs. 35.00',
          'Marketed by ABC Pharma',
          'Mfg. Lic. No. G/25/1234',
        ],
      );

      final result = normalizer.normalize(ocr);

      expect(result.lines.every((l) => l.isLikelyNoise), isTrue);
      expect(result.candidateQueries, isEmpty);
      expect(result.hasUsableQueries, isFalse);
    });

    test('strength-only input produces no candidate queries', () {
      final ocr = OcrResult.success(
        rawText: '500 mg\n650',
        lines: const ['500 mg', '650', '5 ml'],
      );

      final result = normalizer.normalize(ocr);

      expect(result.lines.every((l) => l.isLikelyNoise), isTrue);
      expect(result.candidateQueries, isEmpty);
    });

    test('handles empty and whitespace-only OCR input', () {
      final emptyResult = normalizer.normalize(OcrResult.noTextFound());
      expect(emptyResult.lines, isEmpty);
      expect(emptyResult.candidateQueries, isEmpty);

      final wsResult = normalizer.normalize(
        OcrResult.success(rawText: '   \n  ', lines: const ['   ', '  ']),
      );
      expect(wsResult.candidateQueries, isEmpty);
      expect(wsResult.lines.every((l) => l.isLikelyNoise), isTrue);
    });

    test('deduplicates queries case-insensitively across multiple lines', () {
      final ocr = OcrResult.success(
        rawText: 'Crocin 500 mg\ncrocin 500\nCROCIN',
        lines: const ['Crocin 500 mg', 'crocin 500', 'CROCIN'],
      );

      final result = normalizer.normalize(ocr);
      final lowerQueries =
          result.candidateQueries.map((q) => q.toLowerCase()).toList();

      expect(lowerQueries.toSet().length, lowerQueries.length);
      expect(result.candidateQueries, containsAll(['Crocin 500', 'Crocin']));
    });

    test('extracts batch number and expiry date separately without polluting queries', () {
      final ocr = OcrResult.success(
        rawText: 'Crocin 500 mg\nB.No. AB1234\nEXP 05/2024',
        lines: const ['Crocin 500 mg', 'B.No. AB1234', 'EXP 05/2024'],
      );

      final result = normalizer.normalize(ocr);
      expect(result.candidateQueries, containsAll(['Crocin 500', 'Crocin']));
      expect(result.candidateQueries.any((q) => q.contains('AB1234')), isFalse);
      expect(result.stripMetadata.batchNumber, 'AB1234');
      expect(result.stripMetadata.expiryDateText, '05/2024');
      expect(result.stripMetadata.isExpired(now: DateTime(2026, 12, 9)), isTrue);
      expect(result.stripMetadata.isExpired(now: DateTime(2024, 5, 15)), isFalse);
    });

    test('extracts month-name expiry formats such as EXP AUG 2030', () {
      final ocr = OcrResult.success(
        rawText: 'Dolo 650\nBatch No: X-90\nExp: AUG 2030',
        lines: const ['Dolo 650', 'Batch No: X-90', 'Exp: AUG 2030'],
      );

      final result = normalizer.normalize(ocr);
      expect(result.stripMetadata.batchNumber, 'X-90');
      expect(result.stripMetadata.expiryDateText, '08/2030');
      expect(result.stripMetadata.isExpired(now: DateTime(2026, 12, 9)), isFalse);
    });
  });
}
