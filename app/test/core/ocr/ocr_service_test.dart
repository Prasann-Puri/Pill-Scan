import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pillsafe/core/ocr/ocr_result.dart';
import 'package:pillsafe/core/ocr/ocr_service.dart';
import 'package:pillsafe/core/strings.dart';

class _FakeProcessor implements TextRecognitionProcessor {
  _FakeProcessor({required this.handler});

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

TextLine _makeLine(String text) => TextLine(
      text: text,
      elements: const [],
      boundingBox: const Rect.fromLTWH(0, 0, 100, 20),
      recognizedLanguages: const ['en'],
      cornerPoints: const [Point(0, 0), Point(100, 0)],
      confidence: 0.9,
      angle: 0.0,
    );

TextBlock _makeBlock(List<String> lines) => TextBlock(
      text: lines.join('\n'),
      lines: lines.map(_makeLine).toList(),
      boundingBox: const Rect.fromLTWH(0, 0, 100, 40),
      recognizedLanguages: const ['en'],
      cornerPoints: const [Point(0, 0), Point(100, 0)],
    );

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pillsafe_ocr_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<File> createTempImage(String name) async {
    final file = File('${tempDir.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(const [1, 2, 3, 4]);
    return file;
  }

  group('OcrService', () {
    test('extracts raw text and individual lines on success', () async {
      final processor = _FakeProcessor(
        handler: (_) async => RecognizedText(
          text: 'Crocin 500\nParacetamol Tablets IP\n   \nB.No. 123',
          blocks: [
            _makeBlock(['Crocin 500', 'Paracetamol Tablets IP']),
            _makeBlock(['   ', 'B.No. 123']),
          ],
        ),
      );
      final service = OcrService(processor: processor);
      final file = await createTempImage('strip_ok.jpg');

      final result = await service.processImage(file.path, ownsFile: false);

      expect(result.status, OcrStatus.success);
      expect(result.isSuccess, isTrue);
      expect(
        result.rawText,
        'Crocin 500\nParacetamol Tablets IP\n   \nB.No. 123',
      );
      expect(
        result.lines,
        ['Crocin 500', 'Paracetamol Tablets IP', 'B.No. 123'],
      );
      expect(result.errorMessage, isNull);
      expect(await file.exists(), isTrue);

      await service.dispose();
    });

    test('returns noTextFound when recognized text and lines are empty',
        () async {
      final processor = _FakeProcessor(
        handler: (_) async => RecognizedText(text: '   \n  ', blocks: const []),
      );
      final service = OcrService(processor: processor);
      final file = await createTempImage('blank.jpg');

      final result = await service.processImage(file.path);

      expect(result.status, OcrStatus.noTextFound);
      expect(result.isSuccess, isFalse);
      expect(result.rawText, isEmpty);
      expect(result.lines, isEmpty);
      expect(result.errorMessage, Strings.ocrNoText);

      await service.dispose();
    });

    test('handles PlatformException without exposing raw technical error',
        () async {
      final processor = _FakeProcessor(
        handler: (_) async => throw PlatformException(
          code: 'MLKIT_NATIVE_ERR',
          message: 'Internal native stack details',
        ),
      );
      final service = OcrService(processor: processor);
      final file = await createTempImage('err.jpg');

      final result = await service.processImage(file.path);

      expect(result.status, OcrStatus.failed);
      expect(result.errorMessage, Strings.ocrFailed);
      expect(result.errorMessage, isNot(contains('MLKIT_NATIVE_ERR')));
      expect(result.errorMessage, isNot(contains('stack')));

      await service.dispose();
    });

    test('deletes temporary captured image after successful processing',
        () async {
      final processor = _FakeProcessor(
        handler: (_) async => RecognizedText(
          text: 'Dolo 650',
          blocks: [
            _makeBlock(['Dolo 650']),
          ],
        ),
      );
      final service = OcrService(processor: processor);
      final file = await createTempImage('captured_ok.jpg');
      expect(await file.exists(), isTrue);

      final result = await service.processCapturedImage(file.path);

      expect(result.isSuccess, isTrue);
      expect(await file.exists(), isFalse);

      await service.dispose();
    });

    test('deletes temporary captured image even when processing fails',
        () async {
      final processor = _FakeProcessor(
        handler: (_) async => throw StateError('Corrupt image bytes'),
      );
      final service = OcrService(processor: processor);
      final file = await createTempImage('captured_fail.jpg');
      expect(await file.exists(), isTrue);

      final result = await service.processCapturedImage(file.path);

      expect(result.status, OcrStatus.failed);
      expect(result.errorMessage, Strings.ocrFailed);
      expect(await file.exists(), isFalse);

      await service.dispose();
    });

    test('rejects concurrent processing, allows sequential calls, and disposes once',
        () async {
      final gate = Completer<RecognizedText>();
      final processor = _FakeProcessor(
        handler: (path) async {
          if (path.endsWith('first.jpg')) {
            return gate.future;
          }
          return RecognizedText(
            text: 'Crocin 500',
            blocks: [
              _makeBlock(['Crocin 500']),
            ],
          );
        },
      );
      final service = OcrService(processor: processor);
      final firstFile = await createTempImage('first.jpg');
      final secondFile = await createTempImage('second.jpg');

      final firstFuture = service.processCapturedImage(firstFile.path);
      // Concurrent call while first is still awaiting gate.
      final concurrentResult = await service.processImage(secondFile.path);

      expect(concurrentResult.status, OcrStatus.failed);
      expect(processor.processCallCount, 1);

      gate.complete(
        RecognizedText(
          text: 'Dolo 650',
          blocks: [
            _makeBlock(['Dolo 650']),
          ],
        ),
      );
      final firstResult = await firstFuture;
      expect(firstResult.isSuccess, isTrue);
      expect(await firstFile.exists(), isFalse);

      // Sequential call after completion succeeds.
      final sequentialResult = await service.processImage(secondFile.path);
      expect(sequentialResult.isSuccess, isTrue);
      expect(processor.processCallCount, 2);

      // Dispose closes processor once; subsequent calls fail safely.
      await service.dispose();
      await service.dispose();
      expect(processor.closeCallCount, 1);

      final afterDispose = await service.processImage(secondFile.path);
      expect(afterDispose.status, OcrStatus.failed);
      expect(processor.processCallCount, 2);
    });

    test('defers processor close until active OCR completes and preserves result',
        () async {
      final gate = Completer<RecognizedText>();
      final processor = _FakeProcessor(
        handler: (_) => gate.future,
      );
      final service = OcrService(processor: processor);
      final file = await createTempImage('dispose_inflight.jpg');

      final future = service.processCapturedImage(file.path);

      // Request disposal while OCR is still in flight.
      await service.dispose();
      expect(processor.closeCallCount, 0);

      // Requests after dispose() are rejected immediately.
      final rejected = await service.processImage(file.path);
      expect(rejected.status, OcrStatus.failed);
      expect(processor.processCallCount, 1);

      gate.complete(
        RecognizedText(
          text: 'Crocin 500',
          blocks: [
            _makeBlock(['Crocin 500']),
          ],
        ),
      );

      final result = await future;
      expect(result.status, OcrStatus.success);
      expect(result.rawText, 'Crocin 500');
      expect(processor.closeCallCount, 1);
      expect(await file.exists(), isFalse);
    });

    test('repeated dispose calls close processor only once', () async {
      final processor = _FakeProcessor(
        handler: (_) async => RecognizedText(text: '', blocks: const []),
      );
      final service = OcrService(processor: processor);

      await service.dispose();
      await service.dispose();
      await service.dispose();

      expect(processor.closeCallCount, 1);
    });

    test(
        'concurrent processCapturedImage cleans up only its own file while first stays intact',
        () async {
      final gate = Completer<RecognizedText>();
      final processor = _FakeProcessor(
        handler: (_) => gate.future,
      );
      final service = OcrService(processor: processor);
      final firstFile = await createTempImage('owned_first.jpg');
      final secondFile = await createTempImage('owned_second.jpg');

      final firstFuture = service.processCapturedImage(firstFile.path);
      final secondResult = await service.processCapturedImage(secondFile.path);

      expect(secondResult.status, OcrStatus.failed);
      expect(await secondFile.exists(), isFalse);
      expect(await firstFile.exists(), isTrue);

      gate.complete(
        RecognizedText(
          text: 'Dolo 650',
          blocks: [
            _makeBlock(['Dolo 650']),
          ],
        ),
      );
      final firstResult = await firstFuture;
      expect(firstResult.isSuccess, isTrue);
      expect(await firstFile.exists(), isFalse);

      await service.dispose();
    });

    test('can be reused sequentially after a processor failure', () async {
      var shouldFail = true;
      final processor = _FakeProcessor(
        handler: (_) async {
          if (shouldFail) {
            throw PlatformException(code: 'ERR', message: 'Transient');
          }
          return RecognizedText(
            text: 'Crocin 500',
            blocks: [
              _makeBlock(['Crocin 500']),
            ],
          );
        },
      );
      final service = OcrService(processor: processor);
      final file = await createTempImage('retry.jpg');

      final failedResult = await service.processImage(file.path);
      expect(failedResult.status, OcrStatus.failed);

      shouldFail = false;
      final successResult = await service.processImage(file.path);
      expect(successResult.status, OcrStatus.success);
      expect(successResult.rawText, 'Crocin 500');

      await service.dispose();
    });

    test('handles nonexistent owned file path safely during cleanup', () async {
      final processor = _FakeProcessor(
        handler: (_) async => throw StateError('File missing'),
      );
      final service = OcrService(processor: processor);
      final missingPath =
          '${tempDir.path}${Platform.pathSeparator}does_not_exist.jpg';

      final result = await service.processCapturedImage(missingPath);

      expect(result.status, OcrStatus.failed);
      expect(result.errorMessage, Strings.ocrFailed);

      await service.dispose();
    });
  });
}
