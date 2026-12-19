import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pillsafe/core/ocr/candidate_match_result.dart';
import 'package:pillsafe/core/ocr/medicine_candidate_matcher.dart';
import 'package:pillsafe/core/ocr/ocr_result.dart';
import 'package:pillsafe/core/strings.dart';
import 'package:pillsafe/data/medicine_repository.dart';
import 'package:pillsafe/data/mock_repository.dart';
import 'package:pillsafe/domain/check_result.dart';
import 'package:pillsafe/domain/medicine_search_result.dart';
import 'package:pillsafe/domain/my_medicine.dart';
import 'package:pillsafe/domain/salt.dart';
import 'package:pillsafe/domain/user_allergy.dart';
import 'package:pillsafe/providers.dart';

class _FakeRepository implements MedicineRepository {
  _FakeRepository({required this.onSearch});

  final Future<List<MedicineSearchResult>> Function(String query, int limit)
      onSearch;
  final List<String> searchedQueries = [];

  @override
  Future<List<MedicineSearchResult>> search(String query, {int limit = 5}) {
    searchedQueries.add(query);
    return onSearch(query, limit);
  }

  @override
  Future<CheckResult> check(
    List<int> medicineIds, {
    List<UserAllergy> allergies = const [],
    List<MyMedicine> medicineDetails = const [],
  }) {
    throw UnimplementedError();
  }
}

void main() {
  const matcher = MedicineCandidateMatcher();
  late MockMedicineRepository mockRepo;

  setUp(() {
    mockRepo = MockMedicineRepository();
  });

  group('MedicineCandidateMatcher', () {
    test('returns singleCandidate for clear brand match', () async {
      final ocr = OcrResult.success(
        rawText: 'Crocin 500 mg\nBatch No. 12345',
        lines: const ['Crocin 500 mg', 'Batch No. 12345'],
      );

      final result = await matcher.match(ocr, mockRepo);

      expect(result.status, CandidateMatchStatus.singleCandidate);
      expect(result.candidates.length, 1);
      expect(result.candidates.first.brandName, 'Crocin 500');
    });

    test('matches active ingredient and handles dosage-form suffixes', () async {
      final ocr = OcrResult.success(
        rawText: 'Paracetamol Tablets IP',
        lines: const ['Paracetamol Tablets IP'],
      );

      final result = await matcher.match(ocr, mockRepo);

      expect(result.status, CandidateMatchStatus.ambiguousCandidates);
      expect(
        result.candidates.map((c) => c.brandName),
        containsAll(['Crocin 500', 'Dolo 650']),
      );
    });

    test('deduplicates candidate IDs and retains highest repository matchScore',
        () async {
      final fakeRepo = _FakeRepository(
        onSearch: (query, _) async {
          if (query == 'Crocin 500') {
            return const [
              MedicineSearchResult(
                medicineId: 101,
                brandName: 'Crocin 500',
                salts: [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
                matchScore: 0.94,
              ),
            ];
          }
          if (query == 'Crocin') {
            return const [
              MedicineSearchResult(
                medicineId: 101,
                brandName: 'Crocin 500',
                salts: [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
                matchScore: 0.72,
              ),
            ];
          }
          return const [];
        },
      );

      final ocr = OcrResult.success(
        rawText: 'Crocin 500 mg',
        lines: const ['Crocin 500 mg'],
      );

      final result = await matcher.match(ocr, fakeRepo);

      expect(result.status, CandidateMatchStatus.singleCandidate);
      expect(result.candidates.length, 1);
      expect(result.candidates.single.medicineId, 101);
      expect(result.candidates.single.matchScore, 0.94);
    });

    test('sorts ambiguous candidates by matchScore descending then brandName',
        () async {
      final fakeRepo = _FakeRepository(
        onSearch: (_, __) async => const [
          MedicineSearchResult(
            medicineId: 2,
            brandName: 'Zedmed',
            salts: [],
            matchScore: 0.80,
          ),
          MedicineSearchResult(
            medicineId: 1,
            brandName: 'Alphamed',
            salts: [],
            matchScore: 0.80,
          ),
          MedicineSearchResult(
            medicineId: 3,
            brandName: 'Topmed',
            salts: [],
            matchScore: 0.95,
          ),
        ],
      );

      final ocr = OcrResult.success(
        rawText: 'Topmed',
        lines: const ['Topmed'],
      );

      final result = await matcher.match(ocr, fakeRepo);

      expect(result.status, CandidateMatchStatus.ambiguousCandidates);
      expect(
        result.candidates.map((c) => c.brandName).toList(),
        ['Topmed', 'Alphamed', 'Zedmed'],
      );
    });

    test('returns noMatch for unknown medicine', () async {
      final ocr = OcrResult.success(
        rawText: 'Unrecognized Brand 250 mg',
        lines: const ['Unrecognized Brand 250 mg'],
      );

      final result = await matcher.match(ocr, mockRepo);

      expect(result.status, CandidateMatchStatus.noMatch);
      expect(result.candidates, isEmpty);
    });

    test('does not call repository when OCR is noise-only or noTextFound',
        () async {
      final fakeRepo = _FakeRepository(
        onSearch: (_, __) async => const [],
      );

      final noiseOcr = OcrResult.success(
        rawText: 'Batch No. 99\n500 mg\nEXP 11/2026',
        lines: const ['Batch No. 99', '500 mg', 'EXP 11/2026'],
      );
      final noiseResult = await matcher.match(noiseOcr, fakeRepo);
      expect(noiseResult.status, CandidateMatchStatus.noMatch);
      expect(fakeRepo.searchedQueries, isEmpty);

      final emptyResult =
          await matcher.match(OcrResult.noTextFound(), fakeRepo);
      expect(emptyResult.status, CandidateMatchStatus.noMatch);
      expect(fakeRepo.searchedQueries, isEmpty);
    });

    test('distinguishes OCR failed from noTextFound', () async {
      final fakeRepo = _FakeRepository(
        onSearch: (_, __) async => const [],
      );

      final failedOcr = OcrResult.failed(Strings.ocrFailed);
      final failedResult = await matcher.match(failedOcr, fakeRepo);

      expect(failedResult.status, CandidateMatchStatus.failed);
      expect(failedResult.errorMessage, Strings.ocrFailed);
      expect(fakeRepo.searchedQueries, isEmpty);
    });

    test('handles repository exception without exposing raw error', () async {
      final fakeRepo = _FakeRepository(
        onSearch: (_, __) async => throw StateError('Socket closed unexpectedly'),
      );

      final ocr = OcrResult.success(
        rawText: 'Crocin 500',
        lines: const ['Crocin 500'],
      );

      final result = await matcher.match(ocr, fakeRepo);

      expect(result.status, CandidateMatchStatus.failed);
      expect(result.errorMessage, Strings.errorGeneric);
      expect(result.errorMessage, isNot(contains('Socket')));
    });

    test('does not mutate medicineListProvider', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(medicineListProvider), isEmpty);

      final ocr = OcrResult.success(
        rawText: 'Crocin 500 mg',
        lines: const ['Crocin 500 mg'],
      );
      final result = await matcher.match(ocr, mockRepo);

      expect(result.status, CandidateMatchStatus.singleCandidate);
      expect(container.read(medicineListProvider), isEmpty);
    });
  });
}
