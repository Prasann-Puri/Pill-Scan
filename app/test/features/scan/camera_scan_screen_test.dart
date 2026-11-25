import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pillsafe/core/constants.dart';
import 'package:pillsafe/core/strings.dart';
import 'package:pillsafe/core/theme.dart';
import 'package:pillsafe/data/mock_repository.dart';
import 'package:pillsafe/features/find_medicine/find_medicine_screen.dart';
import 'package:pillsafe/features/my_medicines/my_medicines_screen.dart';
import 'package:pillsafe/features/scan/camera_scan_screen.dart';
import 'package:pillsafe/providers.dart';
import 'package:pillsafe/widgets/app_back_button.dart';

void main() {
  group('AppBackButton', () {
    testWidgets('shows Back label and meets 64dp tap target', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            appBar: AppBar(
              leadingWidth: 116,
              leading: const AppBackButton(),
              title: const Text('Test'),
            ),
          ),
        ),
      );

      expect(find.text(Strings.back), findsOneWidget);
      final size = tester.getSize(find.byType(AppBackButton));
      expect(size.height, greaterThanOrEqualTo(kMinTapTarget));
    });
  });

  group('Phase 4B.1 navigation and camera fallback', () {
    testWidgets('MyMedicinesScreen "Scan another" opens CameraScanScreen',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(MockMedicineRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: const MyMedicinesScreen(),
          ),
        ),
      );

      await tester.tap(find.text(Strings.myMedsScan));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      expect(find.byType(CameraScanScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(CameraScanScreen),
          matching: find.text(Strings.back),
        ),
        findsOneWidget,
      );
      expect(find.text(Strings.scanTypeInstead), findsOneWidget);
    });

    testWidgets(
        'CameraScanScreen fallback navigates to FindMedicineScreen cleanly',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(MockMedicineRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: const CameraScanScreen(),
          ),
        ),
      );

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      // In test VM without camera plugin, shows friendly no-camera fallback.
      expect(find.text(Strings.scanNoCamera), findsOneWidget);
      expect(find.textContaining('CameraException'), findsNothing);

      final fallbackBtn = find.ancestor(
        of: find.text(Strings.scanTypeInstead),
        matching: find.byType(ElevatedButton),
      );
      expect(tester.getSize(fallbackBtn).height,
          greaterThanOrEqualTo(kMinTapTarget));

      await tester.tap(find.text(Strings.scanTypeInstead));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(FindMedicineScreen), findsOneWidget);
    });
  });
}
