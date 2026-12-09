import '../../domain/medicine_search_result.dart';
import '../../domain/strip_metadata.dart';
import 'normalized_ocr_text.dart';

/// Outcome of matching normalized OCR text against [MedicineRepository].
enum CandidateMatchStatus {
  /// Exactly one unique medicine candidate matched. Still requires explicit
  /// user confirmation on [ConfirmScreen].
  singleCandidate,

  /// Two or more unique medicine candidates matched; user must choose.
  ambiguousCandidates,

  /// OCR had no usable text or no repository candidates matched.
  noMatch,

  /// OCR failed or the repository search threw an error.
  failed,
}

/// Immutable result of matching OCR text against [MedicineRepository].
class CandidateMatchResult {
  CandidateMatchResult._({
    required this.status,
    required List<MedicineSearchResult> candidates,
    required this.normalizedText,
    this.errorMessage,
  }) : candidates = List<MedicineSearchResult>.unmodifiable(candidates);

  factory CandidateMatchResult.singleCandidate({
    required MedicineSearchResult candidate,
    required NormalizedOcrText normalizedText,
  }) =>
      CandidateMatchResult._(
        status: CandidateMatchStatus.singleCandidate,
        candidates: [candidate],
        normalizedText: normalizedText,
      );

  factory CandidateMatchResult.ambiguousCandidates({
    required List<MedicineSearchResult> candidates,
    required NormalizedOcrText normalizedText,
  }) =>
      CandidateMatchResult._(
        status: CandidateMatchStatus.ambiguousCandidates,
        candidates: candidates,
        normalizedText: normalizedText,
      );

  factory CandidateMatchResult.noMatch({
    required NormalizedOcrText normalizedText,
  }) =>
      CandidateMatchResult._(
        status: CandidateMatchStatus.noMatch,
        candidates: const [],
        normalizedText: normalizedText,
      );

  factory CandidateMatchResult.failed({
    required String errorMessage,
    required NormalizedOcrText normalizedText,
  }) =>
      CandidateMatchResult._(
        status: CandidateMatchStatus.failed,
        candidates: const [],
        normalizedText: normalizedText,
        errorMessage: errorMessage,
      );

  final CandidateMatchStatus status;
  final List<MedicineSearchResult> candidates;
  final NormalizedOcrText normalizedText;
  final String? errorMessage;

  StripMetadata get stripMetadata => normalizedText.stripMetadata;
}
