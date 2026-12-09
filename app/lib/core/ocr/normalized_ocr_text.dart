import '../../domain/strip_metadata.dart';

/// A single OCR line paired with its deterministic normalized form and noise flag.
class NormalizedOcrLine {
  const NormalizedOcrLine({
    required this.originalLine,
    required this.normalizedLine,
    required this.isLikelyNoise,
  });

  /// Original line verbatim from [OcrResult.lines].
  final String originalLine;

  /// Deterministically cleaned representation (preserves names, salts, strengths).
  final String normalizedLine;

  /// True when the line appears to be packaging boilerplate (batch, expiry, MRP,
  /// manufacturer, license) or lacks a medicine/ingredient name (e.g. strength-only).
  final bool isLikelyNoise;
}

/// Deterministic normalization output produced from an [OcrResult].
class NormalizedOcrText {
  NormalizedOcrText({
    required this.rawText,
    required List<NormalizedOcrLine> lines,
    required List<String> candidateQueries,
    this.stripMetadata = const StripMetadata(),
  })  : lines = List<NormalizedOcrLine>.unmodifiable(lines),
        candidateQueries = List<String>.unmodifiable(candidateQueries);

  /// Original raw text preserved verbatim from [OcrResult.rawText].
  final String rawText;

  /// All OCR lines in original order, including flagged noise lines.
  final List<NormalizedOcrLine> lines;

  /// Ordered, deduplicated search queries derived from useful non-noise lines.
  final List<String> candidateQueries;

  /// Extracted batch number and expiry date (kept separate from medicine search).
  final StripMetadata stripMetadata;

  bool get hasUsableQueries => candidateQueries.isNotEmpty;
}
