import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import '../strings.dart';
import 'ocr_result.dart';

/// Abstraction over ML Kit's [TextRecognizer] so unit tests can inject
/// deterministic responses without invoking native platform channels.
abstract class TextRecognitionProcessor {
  Future<RecognizedText> processImagePath(String imagePath);
  Future<void> close();
}

/// Default on-device Latin text recognition processor backed by Google ML Kit.
class MlKitTextRecognitionProcessor implements TextRecognitionProcessor {
  MlKitTextRecognitionProcessor({TextRecognizer? recognizer})
      : _recognizer =
            recognizer ?? TextRecognizer(script: TextRecognitionScript.latin);

  final TextRecognizer _recognizer;

  @override
  Future<RecognizedText> processImagePath(String imagePath) {
    final inputImage = InputImage.fromFilePath(imagePath);
    return _recognizer.processImage(inputImage);
  }

  @override
  Future<void> close() => _recognizer.close();
}

/// On-device OCR service for extracting raw text and lines from images.
///
/// Resource ownership:
/// - [processCapturedImage] assumes ownership of the temporary file created by
///   camera capture and deletes it in a `finally` block (including failures).
/// - [processImage] defaults to `ownsFile = false` so arbitrary user-selected
///   images are never deleted unless ownership is explicitly granted.
class OcrService {
  OcrService({TextRecognitionProcessor? processor})
      : _processor = processor ?? MlKitTextRecognitionProcessor();

  final TextRecognitionProcessor _processor;
  bool _isProcessing = false;
  bool _isDisposed = false;
  bool _isProcessorClosed = false;

  /// Processes a temporary camera-captured image and deletes it afterwards.
  Future<OcrResult> processCapturedImage(String imagePath) {
    return processImage(imagePath, ownsFile: true);
  }

  /// Extracts text from [imagePath] using on-device OCR.
  ///
  /// When [ownsFile] is `true`, the file at [imagePath] is deleted in a
  /// `finally` block after processing completes or fails.
  Future<OcrResult> processImage(
    String imagePath, {
    bool ownsFile = false,
  }) async {
    if (_isDisposed || _isProcessing) {
      if (ownsFile) {
        await _deleteTempFile(imagePath);
      }
      return OcrResult.failed(Strings.ocrFailed);
    }

    _isProcessing = true;
    try {
      final recognized = await _processor.processImagePath(imagePath);
      final lines = <String>[];
      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          if (line.text.trim().isNotEmpty) {
            lines.add(line.text);
          }
        }
      }

      if (recognized.text.trim().isEmpty && lines.isEmpty) {
        return OcrResult.noTextFound(message: Strings.ocrNoText);
      }

      return OcrResult.success(
        rawText: recognized.text,
        lines: lines,
      );
    } on PlatformException catch (e) {
      if (kDebugMode) {
        debugPrint('OCR PlatformException: ${e.code} ${e.message}');
      }
      return OcrResult.failed(Strings.ocrFailed);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('OCR processing failed: $e');
      }
      return OcrResult.failed(Strings.ocrFailed);
    } finally {
      _isProcessing = false;
      if (ownsFile) {
        await _deleteTempFile(imagePath);
      }
      if (_isDisposed) {
        await _closeProcessorOnce();
      }
    }
  }

  /// Releases the underlying recognizer resources.
  ///
  /// If an OCR operation is currently in flight, closure is deferred until
  /// that operation finishes in its `finally` block.
  Future<void> dispose() async {
    if (_isDisposed) return;
    _isDisposed = true;
    if (!_isProcessing) {
      await _closeProcessorOnce();
    }
  }

  Future<void> _closeProcessorOnce() async {
    if (_isProcessorClosed) return;
    _isProcessorClosed = true;
    try {
      await _processor.close();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('OCR processor close failed: $e');
      }
    }
  }

  Future<void> _deleteTempFile(String imagePath) async {
    try {
      final file = File(imagePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to delete temporary OCR image ($imagePath): $e');
      }
    }
  }
}
