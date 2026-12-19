/// CheckResult and its sub-models — mirrors the POST /check response.
///
/// SAFETY GUARDS are applied inside fromJson.
/// The client NEVER displays a status softer than what the data warrants.
library;

// ── Overall status ────────────────────────────────────────────────────────────

enum OverallStatus { green, yellow, red, grey }

OverallStatus _parseOverall(dynamic raw) {
  switch (raw) {
    case 'green':
      return OverallStatus.green;
    case 'yellow':
      return OverallStatus.yellow;
    case 'red':
      return OverallStatus.red;
    default:
      // Safety Rule §5-rule-6: unknown → grey, never green.
      return OverallStatus.grey;
  }
}

// ── Sub-models ────────────────────────────────────────────────────────────────

class DuplicateFinding {
  final String salt;
  final List<int> medicineIds;
  final String severity;
  final String message;

  const DuplicateFinding({
    required this.salt,
    required this.medicineIds,
    required this.severity,
    required this.message,
  });

  factory DuplicateFinding.fromJson(Map<String, dynamic> json) =>
      DuplicateFinding(
        salt: json['salt'] as String,
        medicineIds: (json['medicine_ids'] as List<dynamic>)
            .map((e) => e as int)
            .toList(),
        severity: json['severity'] as String,
        message: json['message'] as String,
      );
}

class InteractionFinding {
  final String saltA;
  final String saltB;
  final List<int> medicineIds;
  final String severity;
  final String description;
  final String source;
  final String? sourceDate;

  const InteractionFinding({
    required this.saltA,
    required this.saltB,
    required this.medicineIds,
    required this.severity,
    required this.description,
    required this.source,
    this.sourceDate,
  });

  factory InteractionFinding.fromJson(Map<String, dynamic> json) =>
      InteractionFinding(
        saltA: json['salt_a'] as String,
        saltB: json['salt_b'] as String,
        medicineIds: (json['medicine_ids'] as List<dynamic>)
            .map((e) => e as int)
            .toList(),
        severity: json['severity'] as String,
        description: json['description'] as String,
        source: json['source'] as String,
        sourceDate: json['source_date'] as String?,
      );
}

class UncheckedMedicine {
  final int medicineId;
  final String reason;

  const UncheckedMedicine({
    required this.medicineId,
    required this.reason,
  });

  factory UncheckedMedicine.fromJson(Map<String, dynamic> json) =>
      UncheckedMedicine(
        medicineId: json['medicine_id'] as int,
        reason: json['reason'] as String,
      );
}

class EvaluatedMedicine {
  final int medicineId;
  final String brandName;
  final List<String> salts;
  final String? prescribedDose;
  final String? frequency;
  final String? usualTime;
  final String? foodInstruction;

  const EvaluatedMedicine({
    required this.medicineId,
    required this.brandName,
    this.salts = const [],
    this.prescribedDose,
    this.frequency,
    this.usualTime,
    this.foodInstruction,
  });

  factory EvaluatedMedicine.fromJson(Map<String, dynamic> json) =>
      EvaluatedMedicine(
        medicineId: json['medicine_id'] as int,
        brandName: json['brand_name'] as String,
        salts: (json['salts'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        prescribedDose: json['prescribed_dose'] as String?,
        frequency: json['frequency'] as String?,
        usualTime: json['usual_time'] as String?,
        foodInstruction: json['food_instruction'] as String?,
      );
}

class AdverseEffectFinding {
  final String salt;
  final List<int> medicineIds;
  final String effectScope;
  final String? relatedSalt;
  final String reactionText;
  final String source;
  final String? sourceDate;
  final String? attributionNote;

  const AdverseEffectFinding({
    required this.salt,
    required this.medicineIds,
    this.effectScope = 'individual',
    this.relatedSalt,
    required this.reactionText,
    required this.source,
    this.sourceDate,
    this.attributionNote,
  });

  factory AdverseEffectFinding.fromJson(Map<String, dynamic> json) =>
      AdverseEffectFinding(
        salt: json['salt'] as String,
        medicineIds: (json['medicine_ids'] as List<dynamic>? ?? const [])
            .map((e) => e as int)
            .toList(),
        effectScope: json['effect_scope'] as String? ?? 'individual',
        relatedSalt: json['related_salt'] as String?,
        reactionText: json['reaction_text'] as String,
        source: json['source'] as String,
        sourceDate: json['source_date'] as String?,
        attributionNote: json['attribution_note'] as String?,
      );
}

class AllergyConflictFinding {
  final String allergen;
  final String? matchedSalt;
  final int medicineId;
  final String brandName;
  final String status;
  final String message;

  const AllergyConflictFinding({
    required this.allergen,
    this.matchedSalt,
    required this.medicineId,
    required this.brandName,
    required this.status,
    required this.message,
  });

  factory AllergyConflictFinding.fromJson(Map<String, dynamic> json) =>
      AllergyConflictFinding(
        allergen: json['allergen'] as String,
        matchedSalt: json['matched_salt'] as String?,
        medicineId: json['medicine_id'] as int,
        brandName: json['brand_name'] as String,
        status: json['status'] as String,
        message: json['message'] as String,
      );
}

class TimingGuidanceFinding {
  final String saltA;
  final String? saltB;
  final List<int> medicineIds;
  final int? separationMinutes;
  final String? foodInstruction;
  final String explanation;
  final bool resolvesInteraction;
  final String interactionMechanism;
  final String source;

  const TimingGuidanceFinding({
    required this.saltA,
    this.saltB,
    this.medicineIds = const [],
    this.separationMinutes,
    this.foodInstruction,
    required this.explanation,
    this.resolvesInteraction = false,
    this.interactionMechanism = 'unknown',
    required this.source,
  });

  factory TimingGuidanceFinding.fromJson(Map<String, dynamic> json) =>
      TimingGuidanceFinding(
        saltA: json['salt_a'] as String,
        saltB: json['salt_b'] as String?,
        medicineIds: (json['medicine_ids'] as List<dynamic>? ?? const [])
            .map((e) => e as int)
            .toList(),
        separationMinutes: json['separation_minutes'] as int?,
        foodInstruction: json['food_instruction'] as String?,
        explanation: json['explanation'] as String,
        resolvesInteraction: json['resolves_interaction'] as bool? ?? false,
        interactionMechanism:
            json['interaction_mechanism'] as String? ?? 'unknown',
        source: json['source'] as String,
      );
}

class DatasetAttribution {
  final String datasetId;
  final String source;
  final String version;
  final String? licenseReference;
  final String? retrievalDate;

  const DatasetAttribution({
    required this.datasetId,
    required this.source,
    required this.version,
    this.licenseReference,
    this.retrievalDate,
  });

  factory DatasetAttribution.fromJson(Map<String, dynamic> json) =>
      DatasetAttribution(
        datasetId: json['dataset_id'] as String,
        source: json['source'] as String,
        version: json['version'] as String,
        licenseReference: json['license_reference'] as String?,
        retrievalDate: json['retrieval_date'] as String?,
      );
}

// ── CheckResult ───────────────────────────────────────────────────────────────

class CheckResult {
  final OverallStatus overall;
  final String summary;
  final List<DuplicateFinding> duplicates;
  final List<InteractionFinding> interactions;
  final List<UncheckedMedicine> unchecked;
  final List<EvaluatedMedicine> medicinesEvaluated;
  final List<AdverseEffectFinding> adverseEffects;
  final List<AllergyConflictFinding> allergyConflicts;
  final List<TimingGuidanceFinding> timingGuidance;
  final List<String> precautions;
  final List<DatasetAttribution> attributions;
  final String dataVersion;
  final String disclaimer;

  const CheckResult({
    required this.overall,
    required this.summary,
    required this.duplicates,
    required this.interactions,
    required this.unchecked,
    this.medicinesEvaluated = const [],
    this.adverseEffects = const [],
    this.allergyConflicts = const [],
    this.timingGuidance = const [],
    this.precautions = const [],
    this.attributions = const [],
    required this.dataVersion,
    required this.disclaimer,
  });

  /// Parse a /check JSON response and apply client-side safety guards.
  ///
  /// Guards (applied in order, never soften):
  ///  1. Unknown/missing "overall" → grey.
  ///  2. Any unchecked medicine present → at least grey.
  ///  3. Any DDI interaction or uncertain allergy → at least yellow.
  ///     (ADR-001: duplicates are reported independently as precautions.)
  ///  4. Any major interaction or exact allergy match → red.
  factory CheckResult.fromJson(Map<String, dynamic> json) {
    final duplicates = (json['duplicates'] as List<dynamic>? ?? [])
        .map((e) => DuplicateFinding.fromJson(e as Map<String, dynamic>))
        .toList();
    final interactions = (json['interactions'] as List<dynamic>? ?? [])
        .map((e) => InteractionFinding.fromJson(e as Map<String, dynamic>))
        .toList();
    final unchecked = (json['unchecked'] as List<dynamic>? ?? [])
        .map((e) => UncheckedMedicine.fromJson(e as Map<String, dynamic>))
        .toList();
    final medicinesEvaluated =
        (json['medicines_evaluated'] as List<dynamic>? ?? [])
            .map((e) => EvaluatedMedicine.fromJson(e as Map<String, dynamic>))
            .toList();
    final adverseEffects = (json['adverse_effects'] as List<dynamic>? ?? [])
        .map((e) => AdverseEffectFinding.fromJson(e as Map<String, dynamic>))
        .toList();
    final allergyConflicts =
        (json['allergy_conflicts'] as List<dynamic>? ?? [])
            .map((e) =>
                AllergyConflictFinding.fromJson(e as Map<String, dynamic>))
            .toList();
    final timingGuidance = (json['timing_guidance'] as List<dynamic>? ?? [])
        .map((e) => TimingGuidanceFinding.fromJson(e as Map<String, dynamic>))
        .toList();
    final precautions = (json['precautions'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
    final attributions = (json['attributions'] as List<dynamic>? ?? [])
        .map((e) => DatasetAttribution.fromJson(e as Map<String, dynamic>))
        .toList();

    // Start with declared status (Guard 1 handled inside _parseOverall).
    var status = _parseOverall(json['overall']);

    // Guard 2: unchecked medicine → at least grey.
    if (unchecked.isNotEmpty && status == OverallStatus.green) {
      status = OverallStatus.grey;
    }

    // Guard 3: any DDI finding or uncertain allergy → at least yellow.
    final hasUncertainAllergy =
        allergyConflicts.any((c) => c.status == 'uncertain');
    if (interactions.isNotEmpty || hasUncertainAllergy) {
      if (status == OverallStatus.green || status == OverallStatus.grey) {
        status = OverallStatus.yellow;
      }
    }

    // Guard 4: any major interaction or exact allergy match → red.
    final hasExactAllergy =
        allergyConflicts.any((c) => c.status == 'exact_match');
    if (interactions.any((i) => i.severity == 'major') || hasExactAllergy) {
      status = OverallStatus.red;
    }

    return CheckResult(
      overall: status,
      summary: json['summary'] as String? ?? '',
      duplicates: duplicates,
      interactions: interactions,
      unchecked: unchecked,
      medicinesEvaluated: medicinesEvaluated,
      adverseEffects: adverseEffects,
      allergyConflicts: allergyConflicts,
      timingGuidance: timingGuidance,
      precautions: precautions,
      attributions: attributions,
      dataVersion: json['data_version'] as String? ?? '',
      disclaimer: json['disclaimer'] as String? ?? '',
    );
  }
}
