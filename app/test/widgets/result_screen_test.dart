import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pillsafe/core/strings.dart';
import 'package:pillsafe/core/theme.dart';
import 'package:pillsafe/domain/check_result.dart';
import 'package:pillsafe/features/result/result_screen.dart';
import 'package:pillsafe/widgets/disclaimer_bar.dart';

CheckResult _makeResult(OverallStatus status) => CheckResult(
      overall: status,
      summary: 'Test summary.',
      duplicates: const [],
      interactions: const [],
      unchecked: const [],
      dataVersion: 'test',
      disclaimer: Strings.disclaimer,
    );

CheckResult _redResult() => const CheckResult(
      overall: OverallStatus.red,
      summary: 'Two of your medicines should not be taken together.',
      duplicates: [],
      interactions: [
        InteractionFinding(
          saltA: 'aspirin',
          saltB: 'warfarin',
          medicineIds: [201, 202],
          severity: 'major',
          description: '[PLACEHOLDER]',
          source: 'test',
        )
      ],
      unchecked: [],
      dataVersion: 'test',
      disclaimer: Strings.disclaimer,
    );

void main() {
  Widget wrap(CheckResult result) =>
      MaterialApp(home: ResultScreen(result: result));

  group('ResultScreen', () {
    testWidgets('always shows DisclaimerBar for green', (tester) async {
      await tester.pumpWidget(wrap(_makeResult(OverallStatus.green)));
      expect(find.byType(DisclaimerBar), findsOneWidget);
      expect(find.text(Strings.disclaimer), findsOneWidget);
    });

    testWidgets('always shows DisclaimerBar for red', (tester) async {
      await tester.pumpWidget(wrap(_redResult()));
      expect(find.byType(DisclaimerBar), findsOneWidget);
      expect(find.text(Strings.disclaimer), findsOneWidget);
    });

    testWidgets('always shows DisclaimerBar for grey', (tester) async {
      await tester.pumpWidget(wrap(_makeResult(OverallStatus.grey)));
      expect(find.byType(DisclaimerBar), findsOneWidget);
    });

    testWidgets('red result shows Call button', (tester) async {
      await tester.pumpWidget(wrap(_redResult()));
      expect(find.text(Strings.resultCallButton), findsOneWidget);
    });

    testWidgets('green result does NOT show Call button', (tester) async {
      await tester.pumpWidget(wrap(_makeResult(OverallStatus.green)));
      expect(find.text(Strings.resultCallButton), findsNothing);
    });

    testWidgets('yellow result does NOT show Call button', (tester) async {
      await tester.pumpWidget(wrap(_makeResult(OverallStatus.yellow)));
      expect(find.text(Strings.resultCallButton), findsNothing);
    });

    testWidgets('shows StatusBanner', (tester) async {
      await tester.pumpWidget(wrap(_makeResult(OverallStatus.green)));
      expect(find.text(Strings.statusGreen), findsOneWidget);
    });

    testWidgets('Tell me more button is at least 64dp tall', (tester) async {
      await tester.pumpWidget(wrap(_makeResult(OverallStatus.green)));
      final btn = find.ancestor(
        of: find.text(Strings.resultTellMore),
        matching: find.byType(OutlinedButton),
      );
      expect(btn, findsOneWidget);
      final size = tester.getSize(btn);
      expect(size.height, greaterThanOrEqualTo(64));
    });

    testWidgets('all four interaction severity presentations render expected border and label',
        (tester) async {
      final cases = <(String, Color)>[
        ('major', AppTheme.redBorder),
        ('moderate', AppTheme.yellowBorder),
        ('minor', AppTheme.greyBorder),
        ('unknown', AppTheme.greyBorder),
      ];

      for (final (severity, expectedColor) in cases) {
        final result = CheckResult(
          overall: OverallStatus.yellow,
          summary: 'Interaction check.',
          duplicates: const [],
          interactions: [
            InteractionFinding(
              saltA: 'drug_a',
              saltB: 'drug_b',
              medicineIds: const [1, 2],
              severity: severity,
              description: 'Test description.',
              source: 'ONC_HP_DDI',
            ),
          ],
          unchecked: const [],
          dataVersion: 'test',
          disclaimer: Strings.disclaimer,
        );

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(wrap(result));
        await tester.tap(find.text(Strings.resultTellMore));
        await tester.pumpAndSettle();
        expect(find.text('Severity: ${severity.toUpperCase()}'), findsOneWidget);
        final headingFinder = find.text(Strings.resultInteractionHeading);
        expect(headingFinder, findsOneWidget);
        final headingWidget = tester.widget<Text>(headingFinder);
        expect(headingWidget.style?.color, expectedColor);
      }
    });

    testWidgets('timing guidance displays resolvesInteraction note',
        (tester) async {
      const result = CheckResult(
        overall: OverallStatus.yellow,
        summary: 'Timing note.',
        duplicates: [],
        interactions: [],
        timingGuidance: [
          TimingGuidanceFinding(
            saltA: 'ciprofloxacin',
            saltB: 'calcium carbonate',
            separationMinutes: 120,
            explanation: 'Separate doses.',
            resolvesInteraction: true,
            source: 'clinical_review',
          ),
          TimingGuidanceFinding(
            saltA: 'warfarin',
            saltB: 'aspirin',
            explanation: 'Concurrent bleeding risk.',
            resolvesInteraction: false,
            source: 'clinical_review',
          ),
        ],
        unchecked: [],
        dataVersion: 'test',
        disclaimer: Strings.disclaimer,
      );

      await tester.pumpWidget(wrap(result));
      await tester.tap(find.text(Strings.resultTellMore));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Spacing doses may help reduce absorption interaction.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Spacing doses does not eliminate systemic interaction.'),
        findsOneWidget,
      );
    });
  });
}
