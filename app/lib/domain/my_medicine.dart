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
  final String? prescribedDose;
  final String? frequency;
  final String? usualTime;
  final String? foodInstruction;

  MyMedicine copyWith({
    String? prescribedDose,
    String? frequency,
    String? usualTime,
    String? foodInstruction,
    bool clearSchedule = false,
  }) {
    return MyMedicine(
      medicineId: medicineId,
      brandName: brandName,
      salts: salts,
      confirmedAt: confirmedAt,
      batchNumber: batchNumber,
      expiryDateText: expiryDateText,
      expiryDate: expiryDate,
      prescribedDose: clearSchedule ? prescribedDose : (prescribedDose ?? this.prescribedDose),
      frequency: clearSchedule ? frequency : (frequency ?? this.frequency),
      usualTime: clearSchedule ? usualTime : (usualTime ?? this.usualTime),
      foodInstruction: clearSchedule ? foodInstruction : (foodInstruction ?? this.foodInstruction),
    );
  }

  Map<String, dynamic> toDetailJson() => {
        'medicine_id': medicineId,
        if (prescribedDose != null && prescribedDose!.isNotEmpty)
          'prescribed_dose': prescribedDose,
        if (frequency != null && frequency!.isNotEmpty) 'frequency': frequency,
        if (usualTime != null && usualTime!.isNotEmpty) 'usual_time': usualTime,
        if (foodInstruction != null && foodInstruction!.isNotEmpty)
          'food_instruction': foodInstruction,
      };

  const MyMedicine({
    required this.medicineId,
    required this.brandName,
    required this.salts,
    required this.confirmedAt,
    this.batchNumber,
    this.expiryDateText,
    this.expiryDate,
    this.prescribedDose,
    this.frequency,
    this.usualTime,
    this.foodInstruction,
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
