/// Status of an on-device OCR text-extraction attempt.
enum OcrStatus {
  /// At least one non-empty text block or line was recognized.
  success,

  /// OCR completed without error, but no readable text was found.
  noTextFound,

  /// OCR could not complete due to an error, busy state, or disposed service.
  failed,
}

/// Immutable result of an on-device OCR text-extraction pass.
///
/// Contains only extracted text and extraction status — never medicine
/// identity or safety conclusions.
class OcrResult {
  OcrResult._({
    required this.status,
    required this.rawText,
    required List<String> lines,
    this.errorMessage,
  }) : lines = List<String>.unmodifiable(lines);

  factory OcrResult.success({
    required String rawText,
    required List<String> lines,
  }) =>
      OcrResult._(
        status: OcrStatus.success,
        rawText: rawText,
        lines: lines,
      );

  factory OcrResult.noTextFound({String? message}) => OcrResult._(
        status: OcrStatus.noTextFound,
        rawText: '',
        lines: const [],
        errorMessage: message,
      );

  factory OcrResult.failed(String errorMessage) => OcrResult._(
        status: OcrStatus.failed,
        rawText: '',
        lines: const [],
        errorMessage: errorMessage,
      );

  final OcrStatus status;
  final String rawText;
  final List<String> lines;
  final String? errorMessage;

  bool get isSuccess => status == OcrStatus.success;
}
