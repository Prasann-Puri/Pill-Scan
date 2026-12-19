import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pillsafe/core/strings.dart';
import 'package:pillsafe/data/mock_repository.dart';
import 'package:pillsafe/domain/check_result.dart';
import 'package:pillsafe/domain/medicine_search_result.dart';
import 'package:pillsafe/domain/my_medicine.dart';
import 'package:pillsafe/domain/salt.dart';
import 'package:pillsafe/domain/user_allergy.dart';
import 'package:pillsafe/features/allergies/allergies_screen.dart';
import 'package:pillsafe/features/confirm/confirm_screen.dart';
import 'package:pillsafe/features/confirm/post_confirm_screen.dart';
import 'package:pillsafe/features/find_medicine/find_medicine_screen.dart';
import 'package:pillsafe/features/my_medicines/my_medicines_screen.dart';
import 'package:pillsafe/features/result/result_screen.dart';
import 'package:pillsafe/providers.dart';

void main() {
  testWidgets('AllergiesScreen adds and deletes a declared allergy',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: AllergiesScreen()),
      ),
    );

    expect(find.text(Strings.allergiesEmpty), findsOneWidget);

    await tester.tap(find.text(Strings.allergiesAdd));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'Penicillin');
    await tester.enterText(find.byType(TextField).last, 'Rash');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Penicillin'), findsOneWidget);
    expect(find.text('Reaction: Rash'), findsOneWidget);

    await tester.tap(find.text(Strings.myMedsRemove));
    await tester.pumpAndSettle();

    expect(find.text('Penicillin'), findsNothing);
  });

  testWidgets('MyMedicinesScreen renders schedule details and allergies button',
      (tester) async {
    final med = MyMedicine(
      medicineId: 101,
      brandName: 'Crocin 500',
      salts: const [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
      confirmedAt: DateTime.utc(2026, 12, 10),
      prescribedDose: '1 tablet',
      frequency: 'Twice daily',
      foodInstruction: 'after_food',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialMedicinesProvider.overrideWithValue([med]),
          initialAllergiesProvider.overrideWithValue([
            UserAllergy(
              id: 1,
              allergen: 'Aspirin',
              createdAt: DateTime.utc(2026, 12, 10),
            ),
          ]),
        ],
        child: const MaterialApp(home: MyMedicinesScreen()),
      ),
    );

    expect(find.text('Crocin 500'), findsOneWidget);
    expect(find.text('1 tablet • Twice daily • after food'), findsOneWidget);
    expect(find.text('${Strings.allergiesButton} (1)'), findsOneWidget);
  });

  testWidgets('ResultScreen renders extended 13-point safety report sections',
      (tester) async {
    final result = CheckResult.fromJson({
      'overall': 'red',
      'summary': 'Allergy conflict found.',
      'duplicates': const [],
      'interactions': const [],
      'unchecked': const [],
      'medicines_evaluated': const [
        {
          'medicine_id': 101,
          'brand_name': 'Crocin 500',
          'salts': ['paracetamol'],
          'prescribed_dose': '1 tablet',
        }
      ],
      'allergy_conflicts': const [
        {
          'allergen': 'Paracetamol',
          'matched_salt': 'paracetamol',
          'medicine_id': 101,
          'brand_name': 'Crocin 500',
          'status': 'exact_match',
          'message': 'Crocin 500 contains paracetamol.',
        }
      ],
      'adverse_effects': const [
        {
          'salt': 'paracetamol',
          'medicine_ids': [101],
          'effect_scope': 'individual',
          'reaction_text': 'Rare hepatotoxicity at high doses.',
          'source': 'openFDA SPL',
        }
      ],
      'timing_guidance': const [
        {
          'salt_a': 'paracetamol',
          'food_instruction': 'after_food',
          'explanation': 'May be taken after food.',
          'resolves_interaction': false,
          'interaction_mechanism': 'unknown',
          'source': 'openFDA SPL',
        }
      ],
      'precautions': const ['Ask your doctor before changing dose.'],
      'attributions': const [
        {
          'dataset_id': 'ddinter',
          'source': 'DDInter',
          'version': '2.0',
          'license_reference': 'CC BY-NC-SA 4.0',
        }
      ],
      'data_version': '2026-11-01',
      'disclaimer': Strings.disclaimer,
    });

    expect(result.overall, OverallStatus.red);

    await tester.pumpWidget(
      MaterialApp(home: ResultScreen(result: result)),
    );

    await tester.tap(find.text(Strings.resultTellMore));
    await tester.pumpAndSettle();

    expect(find.text(Strings.resultMedicinesHeading), findsOneWidget);
    expect(find.text('${Strings.resultAllergiesHeading}: Paracetamol'),
        findsOneWidget);
    expect(find.text(Strings.resultAdverseEffectsHeading), findsOneWidget);
    expect(find.text(Strings.resultTimingHeading), findsOneWidget);
    expect(find.text(Strings.resultPrecautionsHeading), findsOneWidget);
    expect(find.text(Strings.resultAttributionsHeading), findsOneWidget);
  });

  testWidgets('AllergiesScreen edits an existing allergy', (tester) async {
    final container = ProviderContainer(
      overrides: [
        initialAllergiesProvider.overrideWithValue([
          UserAllergy(
            id: 1,
            allergen: 'Penicillin',
            reaction: 'Rash',
            createdAt: DateTime.utc(2026, 12, 10),
          ),
        ]),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AllergiesScreen()),
      ),
    );

    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'Amoxicillin');
    await tester.enterText(find.byType(TextField).last, 'Hives');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Amoxicillin'), findsOneWidget);
    expect(find.text('Reaction: Hives'), findsOneWidget);
    expect(find.text('Penicillin'), findsNothing);
    expect(container.read(allergyListProvider).single.allergen, 'Amoxicillin');
  });

  testWidgets('MyMedicinesScreen edits dose and schedule via dialog',
      (tester) async {
    final med = MyMedicine(
      medicineId: 101,
      brandName: 'Crocin 500',
      salts: const [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
      confirmedAt: DateTime.utc(2026, 12, 10),
    );
    final container = ProviderContainer(
      overrides: [
        initialMedicinesProvider.overrideWithValue([med]),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: MyMedicinesScreen()),
      ),
    );

    await tester.tap(find.text(Strings.myMedsEditDetails));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), '1 tablet');
    await tester.enterText(find.byType(TextField).at(1), 'Twice daily');
    await tester.enterText(find.byType(TextField).at(2), '08:00');
    await tester.tap(find.text(Strings.myMedsSaveDetails));
    await tester.pumpAndSettle();

    expect(find.text('1 tablet • Twice daily • 08:00'), findsOneWidget);
    expect(
      container.read(medicineListProvider).single.prescribedDose,
      '1 tablet',
    );
  });

  testWidgets(
      'ResultScreen renders separationMinutes, relatedSalt, and grey incomplete state',
      (tester) async {
    final result = CheckResult.fromJson({
      'overall': 'grey',
      'summary': 'Could not check all ingredients.',
      'duplicates': const [],
      'interactions': const [],
      'unchecked': const [
        {'medicine_id': 999, 'reason': 'Ingredient DDI coverage could not be verified'}
      ],
      'adverse_effects': const [
        {
          'salt': 'paracetamol',
          'medicine_ids': [101, 202],
          'effect_scope': 'interaction',
          'related_salt': 'warfarin',
          'reaction_text': 'Increased bleeding risk.',
          'source': 'openFDA SPL',
        }
      ],
      'timing_guidance': const [
        {
          'salt_a': 'ciprofloxacin',
          'salt_b': 'calcium',
          'separation_minutes': 120,
          'food_instruction': 'before_food',
          'explanation': 'Separate doses to preserve absorption.',
          'resolves_interaction': true,
          'interaction_mechanism': 'absorption',
          'source': 'openFDA SPL',
        }
      ],
      'data_version': '2026-11-01',
      'disclaimer': Strings.disclaimer,
    });

    await tester.pumpWidget(MaterialApp(home: ResultScreen(result: result)));

    expect(find.text(Strings.statusGrey), findsOneWidget);

    await tester.tap(find.text(Strings.resultTellMore));
    await tester.pumpAndSettle();

    expect(find.textContaining('paracetamol + warfarin: Increased bleeding risk.'),
        findsOneWidget);
    expect(
        find.textContaining('Separate by 120 min. (before food)'), findsOneWidget);
    expect(find.textContaining('Ingredient DDI coverage could not be verified'),
        findsOneWidget);
  });

  testWidgets('ConfirmScreen routes to PostConfirmScreen with all 4 manual actions',
      (tester) async {
    final existing = MyMedicine(
      medicineId: 102,
      brandName: 'Dolo 650',
      salts: const [Salt(id: 7, name: 'paracetamol', strengthText: '650 mg')],
      confirmedAt: DateTime.utc(2026, 12, 9),
    );
    final container = ProviderContainer(
      overrides: [
        repositoryProvider.overrideWithValue(MockMedicineRepository()),
        initialMedicinesProvider.overrideWithValue([existing]),
      ],
    );
    addTearDown(container.dispose);

    const newMed = MedicineSearchResult(
      medicineId: 101,
      brandName: 'Crocin 500',
      salts: [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
      matchScore: 1.0,
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: ConfirmScreen(medicine: newMed)),
      ),
    );

    await tester.tap(find.text(Strings.confirmYes));
    await tester.pumpAndSettle();

    expect(find.byType(PostConfirmScreen), findsOneWidget);
    expect(find.text(Strings.postConfirmAddAnother), findsOneWidget);
    expect(find.text(Strings.postConfirmScanAnother), findsOneWidget);
    expect(find.text(Strings.postConfirmSearchManual), findsOneWidget);
    expect(find.text(Strings.postConfirmCheckSafety), findsOneWidget);
    expect(find.text('2 medicine(s) in your list'), findsOneWidget);
    // Safety check did not auto-trigger.
    expect(find.byType(ResultScreen), findsNothing);

    // Search Medicine Manually opens FindMedicineScreen.
    await tester.tap(find.text(Strings.postConfirmSearchManual));
    await tester.pumpAndSettle();
    expect(find.byType(FindMedicineScreen), findsOneWidget);

    // Back to PostConfirmScreen, then Check Safety Now -> ResultScreen.
    await tester.tap(find.text(Strings.back));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(Strings.postConfirmCheckSafety));
    await tester.tap(find.text(Strings.postConfirmCheckSafety));
    await tester.pumpAndSettle();
    expect(find.byType(ResultScreen), findsOneWidget);

    // Back to PostConfirmScreen, then Add Another Medicine -> MyMedicinesScreen.
    await tester.tap(find.text(Strings.back));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(Strings.postConfirmAddAnother));
    await tester.tap(find.text(Strings.postConfirmAddAnother));
    await tester.pumpAndSettle();
    expect(find.byType(MyMedicinesScreen), findsOneWidget);
  });

  testWidgets('ResultScreen always shows persistent demo warning for mock results',
      (tester) async {
    final mockResult =
        await tester.runAsync(() => MockMedicineRepository().check([101]));
    expect(mockResult, isNotNull);
    expect(mockResult!.overall, OverallStatus.grey);

    await tester.pumpWidget(MaterialApp(home: ResultScreen(result: mockResult)));

    expect(find.text(Strings.demoModeBanner), findsOneWidget);
    expect(find.text(Strings.statusGrey), findsOneWidget);
  });
}
