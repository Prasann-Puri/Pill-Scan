import '../core/strings.dart';
import '../domain/check_result.dart';
import '../domain/medicine_search_result.dart';
import '../domain/my_medicine.dart';
import '../domain/user_allergy.dart';
import 'medicine_repository.dart';
import 'mock_data.dart';

/// Phase 3 mock implementation of [MedicineRepository].
///
/// All logic is deterministic and data-driven from [mock_data.dart].
/// No medical knowledge is encoded here — the interaction table is
/// the only source of truth for what is flagged.
///
/// Phase 5: replace with ApiMedicineRepository; screens are unchanged.
class MockMedicineRepository implements MedicineRepository {
  // Parse all mock medicines once at construction.
  final List<MedicineSearchResult> _all = kMockMedicineRows
      .map((r) => MedicineSearchResult.fromJson(r))
      .toList();

  @override
  Future<List<MedicineSearchResult>> search(
    String query, {
    int limit = 5,
  }) async {
    // Simulate a small network delay so the UI shows loading state.
    await Future<void>.delayed(const Duration(milliseconds: 200));

    if (query.trim().isEmpty) return [];

    final q = query.toLowerCase();
    final results = _all.where((m) {
      final name = m.brandName.toLowerCase();
      // Check brand name AND each salt name.
      final saltMatch = m.salts.any((s) => s.name.contains(q));
      return name.contains(q) || saltMatch;
    }).toList();

    return results.take(limit).toList();
  }

  @override
  Future<CheckResult> check(
    List<int> medicineIds, {
    List<UserAllergy> allergies = const [],
    List<MyMedicine> medicineDetails = const [],
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));

    // De-duplicate IDs.
    final ids = medicineIds.toSet().toList();

    // Resolve each id → medicine; unknown ids go into unchecked.
    final Map<int, MedicineSearchResult?> resolved = {
      for (final id in ids)
        id: _all.cast<MedicineSearchResult?>().firstWhere(
              (m) => m!.medicineId == id,
              orElse: () => null,
            ),
    };

    final uncheckedRows = <Map<String, dynamic>>[];
    // Build salt → list of medicine_ids map (only for medicines with salts).
    final Map<String, List<int>> saltToMeds = {};

    for (final entry in resolved.entries) {
      final med = entry.value;
      if (med == null) {
        uncheckedRows.add({
          'medicine_id': entry.key,
          'reason': 'Medicine not found in database',
        });
        continue;
      }
      if (med.salts.isEmpty) {
        uncheckedRows.add({
          'medicine_id': entry.key,
          'reason': 'Active ingredient not found',
        });
        continue;
      }
      for (final salt in med.salts) {
        saltToMeds.putIfAbsent(salt.name, () => []).add(med.medicineId);
      }
    }

    // Duplicate detection: same salt in 2+ different medicines.
    final duplicateRows = <Map<String, dynamic>>[];
    for (final entry in saltToMeds.entries) {
      if (entry.value.length > 1) {
        duplicateRows.add({
          'salt': entry.key,
          'medicine_ids': entry.value,
          'severity': 'precaution',
          'message':
              'More than one of your medicines contains ${entry.key}. '
              'Please ask your doctor.',
        });
      }
    }

    // Interaction detection — only aspirin + warfarin in mock data.
    final interactionRows = <Map<String, dynamic>>[];
    final saltNames = saltToMeds.keys.toSet();
    if (saltNames.contains('aspirin') && saltNames.contains('warfarin')) {
      interactionRows.add({
        ...kMockInteractionAspirinWarfarin,
        'description':
            '[Simulated demo example] ${kMockInteractionAspirinWarfarin['description']}',
        'medicine_ids': [
          ...saltToMeds['aspirin']!,
          ...saltToMeds['warfarin']!,
        ],
      });
    }

    // Allergy conflict checking against mock salts & explicit verified aliases.
    const aliasToCanonical = <String, String>{
      'acetaminophen': 'paracetamol',
      'acetylsalicylic acid': 'aspirin',
    };
    final knownMockSalts = _all
        .expand((m) => m.salts.map((s) => s.name.trim().toLowerCase()))
        .toSet();
    final allergyRows = <Map<String, dynamic>>[];
    final precautions = <String>[
      'Demonstration mode only (mock data): This is not a real medicine safety check. '
          'Connect to the verified backend before relying on any result.',
    ];
    final cleanAllergies =
        allergies.where((a) => a.allergen.trim().isNotEmpty).toList();
    if (cleanAllergies.isNotEmpty) {
      precautions.add(
        'Allergy checking compares declared allergies against verified active '
        'ingredients only; absence of a match does not rule out reactions to '
        'unmapped excipients or cross-reactive drugs.',
      );
    }
    for (final allergy in cleanAllergies) {
      final rawTarget = allergy.allergen.trim().toLowerCase();
      final canonicalTarget = aliasToCanonical[rawTarget] ?? rawTarget;
      final isMappedKnownSalt = knownMockSalts.contains(canonicalTarget);
      for (final id in medicineIds) {
        final med = _all.cast<MedicineSearchResult?>().firstWhere(
              (m) => m?.medicineId == id,
              orElse: () => null,
            );
        if (med == null || med.salts.isEmpty) {
          allergyRows.add({
            'allergen': allergy.allergen,
            'matched_salt': null,
            'medicine_id': id,
            'brand_name': med?.brandName ?? 'Medicine #$id',
            'status': 'uncertain',
            'message':
                'Active ingredients could not be verified for allergy checking.',
          });
          continue;
        }
        var matchedForMed = false;
        for (final salt in med.salts) {
          final rawSalt = salt.name.trim().toLowerCase();
          final canonicalSalt = aliasToCanonical[rawSalt] ?? rawSalt;
          if (canonicalSalt == canonicalTarget) {
            matchedForMed = true;
            allergyRows.add({
              'allergen': allergy.allergen,
              'matched_salt': salt.name,
              'medicine_id': id,
              'brand_name': med.brandName,
              'status': 'exact_match',
              'message':
                  '[Simulated demo example] ${med.brandName} contains ${salt.name}, which matches your declared allergy to ${allergy.allergen}.',
            });
          }
        }
        if (!matchedForMed && !isMappedKnownSalt) {
          allergyRows.add({
            'allergen': allergy.allergen,
            'matched_salt': null,
            'medicine_id': id,
            'brand_name': med.brandName,
            'status': 'uncertain',
            'message':
                "[Simulated demo example] Your declared allergy '${allergy.allergen}' could not be mapped to a verified ingredient, so a reaction with ${med.brandName} cannot be ruled out.",
          });
        }
      }
    }

    // Determine declared overall status.
    // Mock mode NEVER returns green because real DDI coverage is not loaded.
    String declaredOverall;
    String summary;

    if (interactionRows.any((r) => r['severity'] == 'major') ||
        allergyRows.any((c) => c['status'] == 'exact_match')) {
      declaredOverall = 'red';
      summary =
          '[Simulated demo example] Two of your medicines should not be taken together without '
          'asking your doctor.';
    } else if (interactionRows.isNotEmpty ||
        allergyRows.any((c) => c['status'] == 'uncertain')) {
      declaredOverall = 'yellow';
      summary =
          '[Simulated demo example] A potential interaction or allergy risk was found. Please ask your doctor.';
    } else {
      declaredOverall = 'grey';
      summary = duplicateRows.isNotEmpty
          ? 'Demo mode only — duplicate active ingredients were detected, and real interaction data is not loaded. Could not check medicine safety.'
          : 'Demo mode only — real interaction data is not loaded. Could not check medicine safety.';
    }

    // Build the JSON map and parse through CheckResult.fromJson so that
    // client-side safety guards run on EVERY result — including mocks.
    final json = <String, dynamic>{
      'overall': declaredOverall,
      'summary': summary,
      'duplicates': duplicateRows,
      'interactions': interactionRows,
      'unchecked': uncheckedRows,
      'allergy_conflicts': allergyRows,
      'precautions': precautions,
      'medicines_evaluated': medicineDetails
          .map((m) => {
                'medicine_id': m.medicineId,
                'brand_name': m.brandName,
                'salts': m.salts.map((s) => s.name).toList(),
                'prescribed_dose': m.prescribedDose,
                'frequency': m.frequency,
                'usual_time': m.usualTime,
                'food_instruction': m.foodInstruction,
              })
          .toList(),
      'data_version': kMockDataVersion,
      'disclaimer': Strings.disclaimer,
    };

    return CheckResult.fromJson(json);
  }
}
