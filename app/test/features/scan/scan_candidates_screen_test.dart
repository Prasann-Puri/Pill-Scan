import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pillsafe/core/constants.dart';
import 'package:pillsafe/core/strings.dart';
import 'package:pillsafe/core/theme.dart';
import 'package:pillsafe/data/mock_repository.dart';
import 'package:pillsafe/domain/medicine_search_result.dart';
import 'package:pillsafe/domain/salt.dart';
import 'package:pillsafe/features/confirm/confirm_screen.dart';
import 'package:pillsafe/features/find_medicine/find_medicine_screen.dart';
import 'package:pillsafe/features/scan/scan_candidates_screen.dart';
import 'package:pillsafe/providers.dart';

void main() {
  const candidates = [
    MedicineSearchResult(
      medicineId: 101,
      brandName: 'Crocin 500',
      salts: [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
      matchScore: 1.0,
    ),
    MedicineSearchResult(
      medicineId: 102,
      brandName: 'Dolo 650',
      salts: [Salt(id: 7, name: 'paracetamol', strengthText: '650 mg')],
      matchScore: 1.0,
    ),
  ];

  group('ScanCandidatesScreen', () {
    testWidgets('shows heading, Back button, >=64dp tiles, and no preselection',
        (tester) async {
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(MockMedicineRepository()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const ScanCandidatesScreen(candidates: candidates),
          ),
        ),
      );

      expect(find.text(Strings.scanCandidatesHeading), findsOneWidget);
      expect(find.text(Strings.back), findsOneWidget);
      expect(find.text('Crocin 500'), findsOneWidget);
      expect(find.text('Dolo 650'), findsOneWidget);
      expect(find.text('Ingredient: paracetamol 500 mg'), findsOneWidget);
      expect(find.text('Ingredient: paracetamol 650 mg'), findsOneWidget);

      // Nothing is preselected or added automatically.
      expect(find.byType(ConfirmScreen), findsNothing);
      expect(container.read(medicineListProvider), isEmpty);

      final crocinTile = find.ancestor(
        of: find.text('Crocin 500'),
        matching: find.byType(InkWell),
      );
      expect(tester.getSize(crocinTile).height,
          greaterThanOrEqualTo(kMinTapTarget));
    });

    testWidgets('tapping a candidate opens ConfirmScreen without adding yet',
        (tester) async {
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(MockMedicineRepository()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const ScanCandidatesScreen(candidates: candidates),
          ),
        ),
      );

      await tester.tap(find.text('Dolo 650'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ConfirmScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ConfirmScreen),
          matching: find.text('Dolo 650'),
        ),
        findsOneWidget,
      );
      expect(container.read(medicineListProvider), isEmpty);
    });

    testWidgets('"None of these" button opens FindMedicineScreen',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(MockMedicineRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: const ScanCandidatesScreen(candidates: candidates),
          ),
        ),
      );

      await tester.tap(find.text(Strings.scanCandidatesNone));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(FindMedicineScreen), findsOneWidget);
    });
  });
}
