import 'salt.dart';

/// A medicine that the user has confirmed and added to their list.
class MyMedicine {
  final int medicineId;
  final String brandName;
  final List<Salt> salts;
  final DateTime confirmedAt;
  final String? batchNumber;
  final String? expiryDateText;
  final DateTime? expiryDate;

  const MyMedicine({
    required this.medicineId,
    required this.brandName,
    required this.salts,
    required this.confirmedAt,
    this.batchNumber,
    this.expiryDateText,
    this.expiryDate,
  });

  /// True when at least one active ingredient is known.
  /// False → this medicine will show as grey ("Could not check").
  bool get hasKnownIngredient => salts.isNotEmpty;

  /// True when expiry date was extracted and is strictly before today.
  bool isExpired({DateTime? now}) {
    final exp = expiryDate;
    if (exp == null) return false;
    final ref = now ?? DateTime.now();
    final today = DateTime(ref.year, ref.month, ref.day);
    return exp.isBefore(today);
  }

  /// Display-ready ingredient string, e.g. "paracetamol 500 mg".
  String get ingredientSummary {
    if (salts.isEmpty) return '';
    return salts.map((s) {
      final st = s.strengthText;
      return st != null ? '${s.name} $st' : s.name;
    }).join(', ');
  }
}
