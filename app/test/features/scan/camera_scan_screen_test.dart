import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pillsafe/core/constants.dart';
import 'package:pillsafe/core/ocr/ocr_service.dart';
import 'package:pillsafe/core/strings.dart';
import 'package:pillsafe/core/theme.dart';
import 'package:pillsafe/data/medicine_repository.dart';
import 'package:pillsafe/data/mock_repository.dart';
import 'package:pillsafe/domain/check_result.dart';
import 'package:pillsafe/domain/medicine_search_result.dart';
import 'package:pillsafe/domain/my_medicine.dart';
import 'package:pillsafe/domain/user_allergy.dart';
import 'package:pillsafe/features/confirm/confirm_screen.dart';
import 'package:pillsafe/features/find_medicine/find_medicine_screen.dart';
import 'package:pillsafe/features/my_medicines/my_medicines_screen.dart';
import 'package:pillsafe/features/scan/camera_scan_screen.dart';
import 'package:pillsafe/features/scan/scan_candidates_screen.dart';
import 'package:pillsafe/providers.dart';
import 'package:pillsafe/widgets/app_back_button.dart';

class _FakeProcessor implements TextRecognitionProcessor {
  _FakeProcessor(this.handler);

  final Future<RecognizedText> Function(String imagePath) handler;
  int processCallCount = 0;
  int closeCallCount = 0;

  @override
  Future<RecognizedText> processImagePath(String imagePath) {
    processCallCount++;
    return handler(imagePath);
  }

  @override
  Future<void> close() async {
    closeCallCount++;
  }
}

class _FailingRepository implements MedicineRepository {
  @override
  Future<List<MedicineSearchResult>> search(String query, {int limit = 5}) async {
    throw StateError('Network connection failed');
  }

  @override
  Future<CheckResult> check(
    List<int> medicineIds, {
    List<UserAllergy> allergies = const [],
    List<MyMedicine> medicineDetails = const [],
  }) {
    throw UnimplementedError();
  }
}

RecognizedText _recognized(List<String> lines) {
  return RecognizedText(
    text: lines.join('\n'),
    blocks: [
      TextBlock(
        text: lines.join('\n'),
        lines: lines
            .map(
              (line) => TextLine(
                text: line,
                elements: const [],
                boundingBox: const Rect.fromLTWH(0, 0, 100, 20),
                recognizedLanguages: const ['en'],
                cornerPoints: const [Point(0, 0), Point(100, 0)],
                confidence: 0.9,
                angle: 0.0,
              ),
            )
            .toList(),
        boundingBox: const Rect.fromLTWH(0, 0, 100, 40),
        recognizedLanguages: const ['en'],
        cornerPoints: const [Point(0, 0), Point(100, 0)],
      ),
    ],
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pillsafe_scan_ui_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<String> createTempCapture(WidgetTester tester, String name) async {
    return (await tester.runAsync(() async {
      final file = File('${tempDir.path}${Platform.pathSeparator}$name');
      await file.writeAsBytes(const [1, 2, 3]);
      return file.path;
    }))!;
  }

  Future<bool> fileExists(WidgetTester tester, String path) async {
    return (await tester.runAsync(() => File(path).exists()))!;
  }

  Future<void> settleScanAndSearch(WidgetTester tester) async {
    // Allow dart:io temp file deletion (real async) and MockMedicineRepository
    // 200ms search delay (fake async) to complete across multiple queries.
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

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

  group('Phase 4B.1 navigation and fallback', () {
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
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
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
        'CameraScanScreen error fallback navigates to FindMedicineScreen cleanly',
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

      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();

      expect(find.text(Strings.scanNoCamera), findsOneWidget);
      expect(find.textContaining('CameraException'), findsNothing);

      final fallbackBtn = find.ancestor(
        of: find.text(Strings.scanTypeInstead),
        matching: find.byType(ElevatedButton),
      );
      expect(
        tester.getSize(fallbackBtn).height,
        greaterThanOrEqualTo(kMinTapTarget),
      );

      await tester.tap(find.text(Strings.scanTypeInstead));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(FindMedicineScreen), findsOneWidget);
    });
  });

  group('Phase 4D.2 Camera-to-OCR workflow', () {
    testWidgets(
        'single candidate opens ConfirmScreen, cleans temp image, and does not auto-add',
        (tester) async {
      final processor = _FakeProcessor(
        (_) async => _recognized(['Crocin 500 mg']),
      );
      final ocrService = OcrService(processor: processor);
      final capturedPath = await createTempCapture(tester, 'crocin.jpg');

      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(MockMedicineRepository()),
        ],
      );
      addTearDown(() async {
        await ocrService.dispose();
        container.dispose();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            home: CameraScanScreen(
              ocrService: ocrService,
              capturePathOverride: () async => capturedPath,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text(Strings.scanCaptureButton));
      await settleScanAndSearch(tester);

      expect(find.byType(ConfirmScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ConfirmScreen),
          matching: find.text('Crocin 500'),
        ),
        findsOneWidget,
      );
      expect(container.read(medicineListProvider), isEmpty);
      expect(await fileExists(tester, capturedPath), isFalse);
    });

    testWidgets(
        'multiple candidates open ScanCandidatesScreen without preselection and route selection to ConfirmScreen',
        (tester) async {
      final processor = _FakeProcessor(
        (_) async => _recognized(['Paracetamol Tablets IP']),
      );
      final ocrService = OcrService(processor: processor);
      final capturedPath = await createTempCapture(tester, 'para.jpg');
      addTearDown(ocrService.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(MockMedicineRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: CameraScanScreen(
              ocrService: ocrService,
              capturePathOverride: () async => capturedPath,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text(Strings.scanCaptureButton));
      await settleScanAndSearch(tester);

      expect(find.byType(ScanCandidatesScreen), findsOneWidget);
      expect(find.byType(ConfirmScreen), findsNothing);
      expect(find.text('Crocin 500'), findsOneWidget);
      expect(find.text('Dolo 650'), findsOneWidget);

      await tester.tap(find.text('Crocin 500'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(ConfirmScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ConfirmScreen),
          matching: find.text('Crocin 500'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('noMatch shows retry and manual fallback, and retry clears panel',
        (tester) async {
      final processor = _FakeProcessor(
        (_) async => _recognized(['Unknown Brand 100 mg']),
      );
      final ocrService = OcrService(processor: processor);
      final capturedPath = await createTempCapture(tester, 'unknown.jpg');
      addTearDown(ocrService.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(MockMedicineRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: CameraScanScreen(
              ocrService: ocrService,
              capturePathOverride: () async => capturedPath,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text(Strings.scanCaptureButton));
      await settleScanAndSearch(tester);

      expect(find.text(Strings.scanNoMatch), findsOneWidget);
      expect(find.text(Strings.scanTryAgain), findsOneWidget);
      expect(find.text(Strings.scanTypeInstead), findsOneWidget);

      await tester.tap(find.text(Strings.scanTryAgain));
      await tester.pump();

      expect(find.text(Strings.scanNoMatch), findsNothing);
      expect(find.text(Strings.scanCaptureButton), findsOneWidget);
    });

    testWidgets('OCR failure shows friendly message, retry, and manual fallback',
        (tester) async {
      final processor = _FakeProcessor(
        (_) async => throw PlatformException(code: 'ERR', message: 'Native crash'),
      );
      final ocrService = OcrService(processor: processor);
      final capturedPath = await createTempCapture(tester, 'ocr_fail.jpg');
      addTearDown(ocrService.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(MockMedicineRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: CameraScanScreen(
              ocrService: ocrService,
              capturePathOverride: () async => capturedPath,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text(Strings.scanCaptureButton));
      await settleScanAndSearch(tester);

      expect(find.text(Strings.ocrFailed), findsOneWidget);
      expect(find.textContaining('Native crash'), findsNothing);
      expect(find.text(Strings.scanTryAgain), findsOneWidget);
      expect(find.text(Strings.scanTypeInstead), findsOneWidget);
      expect(await fileExists(tester, capturedPath), isFalse);
    });

    testWidgets('repository failure is handled safely with manual fallback',
        (tester) async {
      final processor = _FakeProcessor(
        (_) async => _recognized(['Crocin 500']),
      );
      final ocrService = OcrService(processor: processor);
      final capturedPath = await createTempCapture(tester, 'repo_fail.jpg');
      addTearDown(ocrService.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(_FailingRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: CameraScanScreen(
              ocrService: ocrService,
              capturePathOverride: () async => capturedPath,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text(Strings.scanCaptureButton));
      await settleScanAndSearch(tester);

      expect(find.text(Strings.errorGeneric), findsOneWidget);
      expect(find.textContaining('Network connection failed'), findsNothing);

      await tester.tap(find.text(Strings.scanTypeInstead));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(FindMedicineScreen), findsOneWidget);
    });

    testWidgets(
        'prevents repeated capture during processing and handles navigating away mid-OCR safely',
        (tester) async {
      final gate = Completer<RecognizedText>();
      final processor = _FakeProcessor((_) => gate.future);
      final ocrService = OcrService(processor: processor);
      final capturedPath = await createTempCapture(tester, 'inflight.jpg');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(MockMedicineRepository()),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => CameraScanScreen(
                          ocrService: ocrService,
                          ownsOcrService: true,
                          capturePathOverride: () async => capturedPath,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open Scan'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Scan'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Trigger first capture; OCR is now pending on gate.
      await tester.tap(find.text(Strings.scanCaptureButton));
      await tester.pump();

      expect(find.text(Strings.scanReadingStrip), findsWidgets);
      expect(processor.processCallCount, 1);

      // Attempt repeated tap while processing — button is disabled.
      await tester.tap(find.byType(ElevatedButton).first, warnIfMissed: false);
      await tester.pump();
      expect(processor.processCallCount, 1);

      // Navigate away mid-OCR and finish route pop transition so dispose() runs.
      await tester.tap(find.text(Strings.back));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();

      // Owned service defers close until gate completes.
      expect(find.byType(CameraScanScreen), findsNothing);
      expect(processor.closeCallCount, 0);

      gate.complete(_recognized(['Crocin 500']));
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }

      expect(processor.closeCallCount, 1);
      expect(await fileExists(tester, capturedPath), isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
