import 'package:flutter_test/flutter_test.dart';
import 'package:pillsafe/data/mock_repository.dart';
import 'package:pillsafe/domain/check_result.dart';
import 'package:pillsafe/domain/user_allergy.dart';

/// Unit tests for mock check logic.
/// Verifies that the mock repository returns the correct status
/// for each scenario described in the Phase 3 spec.
void main() {
  late MockMedicineRepository repo;

  setUp(() => repo = MockMedicineRepository());

  group('MockMedicineRepository.check()', () {
    test('Two paracetamol medicines → grey (never green) + ADR-001 precaution', () async {
      // Crocin 500 (id:101) and Dolo 650 (id:102) both contain paracetamol.
      final result = await repo.check([101, 102]);
      expect(result.overall, OverallStatus.grey);
      expect(result.duplicates, isNotEmpty);
      expect(result.duplicates.first.salt, 'paracetamol');
      expect(result.duplicates.first.severity, 'precaution');
      expect(result.interactions, isEmpty);
      expect(
        result.precautions.any((p) => p.toLowerCase().contains('demonstration mode only')),
        isTrue,
      );
    });

    test('Aspirin + warfarin → red simulated demo example', () async {
      // Sample Aspirin 75mg (id:201) + Sample Warfarin 5mg (id:202).
      final result = await repo.check([201, 202]);
      expect(result.overall, OverallStatus.red);
      expect(result.summary, contains('[Simulated demo example]'));
      expect(result.interactions, isNotEmpty);
      expect(result.interactions.first.severity, 'major');
      expect(result.interactions.first.description, contains('[Simulated demo example]'));
      expect(result.duplicates, isEmpty);
    });

    test('Unknown Strip alone → grey', () async {
      // Unknown Strip (id:999) has no active ingredient.
      final result = await repo.check([999]);
      expect(result.overall, OverallStatus.grey);
      expect(result.unchecked, isNotEmpty);
      expect(result.duplicates, isEmpty);
      expect(result.interactions, isEmpty);
    });

    test('Single known medicine → grey (mock mode never claims green)', () async {
      final result = await repo.check([101]);
      expect(result.overall, OverallStatus.grey);
      expect(result.summary.toLowerCase(), isNot(contains('no known problem found')));
      expect(
        result.precautions.any((p) => p.toLowerCase().contains('demonstration mode only')),
        isTrue,
      );
      expect(result.duplicates, isEmpty);
      expect(result.interactions, isEmpty);
    });

    test('Empty list → grey (mock mode never claims green)', () async {
      final result = await repo.check([]);
      expect(result.overall, OverallStatus.grey);
    });

    test('Known + unknown → grey (not green)', () async {
      final result = await repo.check([101, 999]);
      // Green would be wrong — 999 is unchecked.
      expect(result.overall, isNot(OverallStatus.green));
    });

    test('Mock allergy matching: canonical, alias, unknown allergen, and saltless medicine', () async {
      final now = DateTime.utc(2026, 12, 10);

      final exact = await repo.check(
        [101],
        allergies: [UserAllergy(allergen: 'Paracetamol', createdAt: now)],
      );
      expect(exact.overall, OverallStatus.red);
      expect(exact.allergyConflicts.single.status, 'exact_match');
      expect(exact.precautions, isNotEmpty);

      final alias = await repo.check(
        [101],
        allergies: [UserAllergy(allergen: 'Acetaminophen', createdAt: now)],
      );
      expect(alias.overall, OverallStatus.red);
      expect(alias.allergyConflicts.single.status, 'exact_match');

      final unknownAllergen = await repo.check(
        [101],
        allergies: [UserAllergy(allergen: 'Sulfa', createdAt: now)],
      );
      expect(unknownAllergen.overall, OverallStatus.yellow);
      expect(unknownAllergen.allergyConflicts.single.status, 'uncertain');

      final saltlessMed = await repo.check(
        [999],
        allergies: [UserAllergy(allergen: 'Paracetamol', createdAt: now)],
      );
      expect(saltlessMed.overall, OverallStatus.yellow);
      expect(saltlessMed.allergyConflicts.single.status, 'uncertain');
    });
  });

  group('MockMedicineRepository.search()', () {
    test('Empty query returns empty list', () async {
      final results = await repo.search('');
      expect(results, isEmpty);
    });

    test('Search "crocin" returns Crocin 500', () async {
      final results = await repo.search('crocin');
      expect(results.any((r) => r.brandName == 'Crocin 500'), isTrue);
    });

    test('Search "paracetamol" matches by salt name', () async {
      final results = await repo.search('paracetamol');
      expect(results, isNotEmpty);
    });

    test('Search "zzz" returns empty', () async {
      final results = await repo.search('zzz');
      expect(results, isEmpty);
    });
  });
}
