import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pillsafe/data/api_repository.dart';
import 'package:pillsafe/domain/check_result.dart';
import 'package:pillsafe/domain/my_medicine.dart';
import 'package:pillsafe/domain/salt.dart';
import 'package:pillsafe/domain/user_allergy.dart';

void main() {
  test('ApiMedicineRepository.check sends extended payload and parses full safety report', () async {
    Map<String, dynamic>? capturedBody;

    final mockClient = MockClient((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/api/v1/check');
      capturedBody = jsonDecode(request.body) as Map<String, dynamic>;

      return http.Response(
        jsonEncode({
          'overall': 'yellow',
          'summary': 'Review timing and allergy uncertainty.',
          'duplicates': const [],
          'interactions': const [],
          'unchecked': const [],
          'medicines_evaluated': const [
            {
              'medicine_id': 101,
              'brand_name': 'Crocin 500',
              'salts': ['paracetamol'],
              'prescribed_dose': '1 tablet',
              'frequency': 'Twice daily',
              'usual_time': '08:00',
              'food_instruction': 'after_food',
            }
          ],
          'adverse_effects': const [
            {
              'salt': 'paracetamol',
              'medicine_ids': [101],
              'effect_scope': 'interaction',
              'related_salt': 'warfarin',
              'reaction_text': 'Elevated INR risk.',
              'source': 'openFDA SPL',
            }
          ],
          'allergy_conflicts': const [
            {
              'allergen': 'Sulfa',
              'matched_salt': null,
              'medicine_id': 101,
              'brand_name': 'Crocin 500',
              'status': 'uncertain',
              'message': 'Could not map Sulfa.',
            }
          ],
          'timing_guidance': const [
            {
              'salt_a': 'ciprofloxacin',
              'salt_b': 'calcium',
              'medicine_ids': [101],
              'separation_minutes': 120,
              'food_instruction': 'before_food',
              'explanation': 'Separate by 2 hours to avoid absorption reduction.',
              'resolves_interaction': true,
              'interaction_mechanism': 'absorption',
              'source': 'openFDA SPL',
            }
          ],
          'precautions': const ['Ask your doctor.'],
          'attributions': const [
            {
              'dataset_id': 'ddinter',
              'source': 'DDInter',
              'version': '2.0',
              'license_reference': 'CC BY-NC-SA 4.0',
            }
          ],
          'data_version': '2026-11-01',
          'disclaimer': 'Not medical advice.',
        }),
        200,
      );
    });

    final repo = ApiMedicineRepository(
      baseUrl: 'http://localhost:8000',
      client: mockClient,
    );

    final med = MyMedicine(
      medicineId: 101,
      brandName: 'Crocin 500',
      salts: const [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
      confirmedAt: DateTime.utc(2026, 12, 10),
      prescribedDose: '1 tablet',
      frequency: 'Twice daily',
      usualTime: '08:00',
      foodInstruction: 'after_food',
    );
    final allergy = UserAllergy(
      id: 1,
      allergen: 'Sulfa',
      reaction: 'Rash',
      createdAt: DateTime.utc(2026, 12, 10),
    );

    final result = await repo.check(
      [101],
      allergies: [allergy],
      medicineDetails: [med],
    );

    expect(capturedBody, isNotNull);
    expect(capturedBody!['medicine_ids'], [101]);
    expect((capturedBody!['allergies'] as List).single['allergen'], 'Sulfa');
    expect(
      (capturedBody!['medicine_details'] as List).single['prescribed_dose'],
      '1 tablet',
    );

    expect(result.overall, OverallStatus.yellow);
    expect(result.medicinesEvaluated.single.prescribedDose, '1 tablet');
    expect(result.adverseEffects.single.relatedSalt, 'warfarin');
    expect(result.allergyConflicts.single.status, 'uncertain');
    expect(result.timingGuidance.single.separationMinutes, 120);
    expect(result.timingGuidance.single.resolvesInteraction, isTrue);
    expect(result.precautions, ['Ask your doctor.']);
    expect(result.attributions.single.source, 'DDInter');
  });

  test('CheckResult.fromJson safely handles missing optional extended fields', () {
    final result = CheckResult.fromJson({
      'overall': 'grey',
      'summary': 'Could not verify.',
      'data_version': 'catalog-unseeded',
      'disclaimer': 'Ask your doctor.',
    });

    expect(result.overall, OverallStatus.grey);
    expect(result.duplicates, isEmpty);
    expect(result.interactions, isEmpty);
    expect(result.unchecked, isEmpty);
    expect(result.medicinesEvaluated, isEmpty);
    expect(result.adverseEffects, isEmpty);
    expect(result.allergyConflicts, isEmpty);
    expect(result.timingGuidance, isEmpty);
    expect(result.precautions, isEmpty);
    expect(result.attributions, isEmpty);
  });
}
