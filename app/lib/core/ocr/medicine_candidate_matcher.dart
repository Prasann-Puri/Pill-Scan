import 'package:flutter/foundation.dart';
import '../../data/medicine_repository.dart';
import '../../domain/medicine_search_result.dart';
import '../strings.dart';
import 'candidate_match_result.dart';
import 'ocr_result.dart';
import 'text_normalizer.dart';

/// Matches [OcrResult] text against an existing [MedicineRepository].
///
/// Reuses [MedicineRepository.search] without modifying repository contracts,
/// medicine models, or safety-check logic. Never auto-selects or auto-adds a
/// medicine.
class MedicineCandidateMatcher {
  const MedicineCandidateMatcher({
    this.normalizer = const TextNormalizer(),
    this.maxQueries = 8,
    this.perQueryLimit = 5,
  });

  final TextNormalizer normalizer;
  final int maxQueries;
  final int perQueryLimit;

  Future<CandidateMatchResult> match(
    OcrResult ocrResult,
    MedicineRepository repository,
  ) async {
    final normalized = normalizer.normalize(ocrResult);

    if (ocrResult.status == OcrStatus.failed) {
      return CandidateMatchResult.failed(
        errorMessage: ocrResult.errorMessage ?? Strings.ocrFailed,
        normalizedText: normalized,
      );
    }

    if (ocrResult.status == OcrStatus.noTextFound || !normalized.hasUsableQueries) {
      return CandidateMatchResult.noMatch(normalizedText: normalized);
    }

    final queries = normalized.candidateQueries
        .where((q) => q.trim().length >= 3)
        .take(maxQueries);
    final byId = <int, MedicineSearchResult>{};

    try {
      for (final query in queries) {
        final results = await repository.search(query, limit: perQueryLimit);
        for (final item in results) {
          final existing = byId[item.medicineId];
          if (existing == null || item.matchScore > existing.matchScore) {
            byId[item.medicineId] = item;
          }
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Candidate search failed: $e');
      }
      return CandidateMatchResult.failed(
        errorMessage: Strings.errorGeneric,
        normalizedText: normalized,
      );
    }

    if (byId.isEmpty) {
      return CandidateMatchResult.noMatch(normalizedText: normalized);
    }

    final sorted = byId.values.toList()
      ..sort((a, b) {
        final scoreComparison = b.matchScore.compareTo(a.matchScore);
        if (scoreComparison != 0) return scoreComparison;
        return a.brandName.toLowerCase().compareTo(b.brandName.toLowerCase());
      });

    if (sorted.length == 1) {
      return CandidateMatchResult.singleCandidate(
        candidate: sorted.first,
        normalizedText: normalized,
      );
    }

    return CandidateMatchResult.ambiguousCandidates(
      candidates: sorted,
      normalizedText: normalized,
    );
  }
}
