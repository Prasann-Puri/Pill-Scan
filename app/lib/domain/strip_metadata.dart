/// Structured packaging metadata extracted from medicine strip OCR.
///
/// Kept separate from medicine-name search queries so batch numbers and
/// expiry dates are surfaced to the user for verification without confusing
/// brand/ingredient matching.
class StripMetadata {
  const StripMetadata({
    this.batchNumber,
    this.expiryDateText,
    this.expiryDate,
  });

  final String? batchNumber;
  final String? expiryDateText;
  final DateTime? expiryDate;

  bool get isEmpty => batchNumber == null && expiryDateText == null;
  bool get hasAny => !isEmpty;

  /// Returns true when [expiryDate] was parsed and is strictly before today.
  bool isExpired({DateTime? now}) {
    final exp = expiryDate;
    if (exp == null) return false;
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    return exp.isBefore(today);
  }
}
