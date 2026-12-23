import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants.dart';
import '../../core/ocr/candidate_match_result.dart';
import '../../core/ocr/medicine_candidate_matcher.dart';
import '../../core/ocr/ocr_service.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../providers.dart';
import '../../widgets/app_back_button.dart';
import '../../widgets/big_button.dart';
import '../confirm/confirm_screen.dart';
import '../find_medicine/find_medicine_screen.dart';
import 'scan_candidates_screen.dart';
import 'widgets/camera_overlay_painter.dart';

/// Screen 2 — Live Camera Scan Screen (Phase 4D.2).
///
/// Captures a medicine strip photo, extracts text via on-device [OcrService],
/// matches candidates via [MedicineCandidateMatcher], and routes to:
/// - [ConfirmScreen] on a single candidate match
/// - [ScanCandidatesScreen] on multiple ambiguous candidates
/// - Persistent retry + manual search feedback on no-match or failure.
class CameraScanScreen extends ConsumerStatefulWidget {
  const CameraScanScreen({
    super.key,
    this.cameraDescription,
    this.ocrService,
    this.ownsOcrService,
    this.matcher,
    this.capturePathOverride,
  });

  final CameraDescription? cameraDescription;
  final OcrService? ocrService;
  final bool? ownsOcrService;
  final MedicineCandidateMatcher? matcher;
  final Future<String> Function()? capturePathOverride;

  @override
  ConsumerState<CameraScanScreen> createState() => _CameraScanScreenState();
}

class _CameraScanScreenState extends ConsumerState<CameraScanScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  late final OcrService _ocrService;
  late final bool _ownsOcrService;
  late final MedicineCandidateMatcher _matcher;

  bool _isInitialized = false;
  bool _isInitializing = false;
  bool _isTorchOn = false;
  bool _isCapturing = false;
  String? _capturedImagePath;
  String? _errorMessage;
  String? _scanFeedbackMessage;

  @override
  void initState() {
    super.initState();
    _ocrService = widget.ocrService ?? OcrService();
    _ownsOcrService = widget.ownsOcrService ?? (widget.ocrService == null);
    _matcher = widget.matcher ?? const MedicineCandidateMatcher();

    WidgetsBinding.instance.addObserver(this);
    _initializeCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    _controller = null;
    _isInitialized = false;
    controller?.dispose();
    if (_ownsOcrService) {
      _ocrService.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.capturePathOverride != null) return;

    if (state == AppLifecycleState.inactive) {
      final controller = _controller;
      if (controller == null) return;
      _controller = null;
      if (mounted) {
        setState(() {
          _isInitialized = false;
          _isTorchOn = false;
        });
      } else {
        _isInitialized = false;
        _isTorchOn = false;
      }
      controller.dispose();
    } else if (state == AppLifecycleState.resumed) {
      if (_controller == null && !_isInitializing) {
        _initializeCamera();
      }
    }
  }

  Future<void> _initializeCamera() async {
    if (widget.capturePathOverride != null) {
      if (mounted) {
        setState(() {
          _isInitialized = true;
          _errorMessage = null;
        });
      }
      return;
    }

    if (_isInitializing) return;
    _isInitializing = true;

    try {
      final previous = _controller;
      if (previous != null) {
        _controller = null;
        if (mounted) {
          setState(() {
            _isInitialized = false;
            _isTorchOn = false;
          });
        }
        await previous.dispose();
      }

      CameraDescription? targetCamera = widget.cameraDescription;
      if (targetCamera == null) {
        final cameras = await availableCameras();
        if (cameras.isEmpty) {
          if (mounted) {
            setState(() {
              _errorMessage = Strings.scanNoCamera;
            });
          }
          return;
        }
        // Prefer back camera for scanning physical objects
        targetCamera = cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => cameras.first,
        );
      }

      final controller = CameraController(
        targetCamera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }

      _controller = controller;
      setState(() {
        _isInitialized = true;
        _errorMessage = null;
      });
    } on CameraException catch (e) {
      if (kDebugMode) {
        debugPrint('CameraException during init: ${e.code} ${e.description}');
      }
      if (!mounted) return;
      setState(() {
        if (e.code == 'CameraAccessDenied' ||
            e.code == 'CameraAccessDeniedWithoutPrompt' ||
            e.code == 'CameraAccessRestricted') {
          _errorMessage = Strings.scanPermissionDenied;
        } else {
          _errorMessage = Strings.scanCameraError;
        }
      });
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Camera initialization error: $e');
      }
      if (!mounted) return;
      setState(() {
        _errorMessage = Strings.scanNoCamera;
      });
    } finally {
      _isInitializing = false;
    }
  }

  Future<void> _toggleTorch() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;

    try {
      final nextMode = _isTorchOn ? FlashMode.off : FlashMode.torch;
      await controller.setFlashMode(nextMode);
      if (mounted) {
        setState(() {
          _isTorchOn = !_isTorchOn;
        });
      }
    } catch (_) {
      // Some devices or emulators do not support flash
    }
  }

  Future<void> _capturePhoto() async {
    final controller = _controller;
    final captureOverride = widget.capturePathOverride;
    if ((controller == null || !controller.value.isInitialized) &&
        captureOverride == null) {
      return;
    }
    if (_isCapturing) return;

    setState(() {
      _isCapturing = true;
      _scanFeedbackMessage = null;
    });

    try {
      final String imagePath;
      if (captureOverride != null) {
        imagePath = await captureOverride();
      } else {
        final xFile = await controller!.takePicture();
        imagePath = xFile.path;
        if (mounted) {
          setState(() {
            _capturedImagePath = imagePath;
          });
        }
      }

      if (!mounted) {
        await _deleteOrphanCapture(imagePath);
        return;
      }

      final ocrResult = await _ocrService.processCapturedImage(imagePath);
      if (!mounted) return;

      final repo = ref.read(repositoryProvider);
      final matchResult = await _matcher.match(ocrResult, repo);
      if (!mounted) return;

      switch (matchResult.status) {
        case CandidateMatchStatus.singleCandidate:
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ConfirmScreen(
                medicine: matchResult.candidates.first,
                stripMetadata: matchResult.stripMetadata,
              ),
            ),
          );
          break;
        case CandidateMatchStatus.ambiguousCandidates:
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ScanCandidatesScreen(
                candidates: matchResult.candidates,
                stripMetadata: matchResult.stripMetadata,
              ),
            ),
          );
          break;
        case CandidateMatchStatus.noMatch:
          setState(() {
            _scanFeedbackMessage = Strings.scanNoMatch;
          });
          break;
        case CandidateMatchStatus.failed:
          setState(() {
            _scanFeedbackMessage =
                matchResult.errorMessage ?? Strings.ocrFailed;
          });
          break;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Capture/OCR workflow error: $e');
      }
      if (mounted) {
        setState(() {
          _scanFeedbackMessage = Strings.scanCaptureFailed;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isCapturing = false;
          _capturedImagePath = null;
        });
      }
    }
  }

  Future<void> _deleteOrphanCapture(String imagePath) async {
    try {
      final file = File(imagePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to clean up orphan capture ($imagePath): $e');
      }
    }
  }

  void _navigateToFindMedicine() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const FindMedicineScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(Strings.scanTitle),
        ),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        titleTextStyle: const TextStyle(
          fontSize: kHeadingTextSp,
          fontWeight: FontWeight.bold,
          color: Colors.white,
        ),
        leadingWidth: 116,
        leading: const AppBackButton(color: Colors.white),
        actions: [
          if (_isInitialized && _controller != null)
            Semantics(
              button: true,
              label: _isTorchOn ? Strings.scanTorchOff : Strings.scanTorchOn,
              child: TextButton.icon(
                onPressed: _isCapturing ? null : _toggleTorch,
                icon: Icon(
                  _isTorchOn ? Icons.flash_on : Icons.flash_off,
                  size: 26,
                  color: _isTorchOn ? Colors.amber : Colors.white,
                ),
                label: Text(
                  _isTorchOn
                      ? Strings.scanTorchOnLabel
                      : Strings.scanTorchOffLabel,
                  style: TextStyle(
                    fontSize: kBodyTextSp,
                    fontWeight: FontWeight.w600,
                    color: _isTorchOn ? Colors.amber : Colors.white,
                  ),
                ),
                style: TextButton.styleFrom(
                  minimumSize: const Size(124, kMinTapTarget),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_errorMessage != null) {
      return _buildErrorState(_errorMessage!);
    }

    if (!_isInitialized) {
      return const Center(
        child: CircularProgressIndicator(
          color: Colors.white,
        ),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        // Frozen captured photo while OCR runs, live CameraPreview otherwise
        if (_capturedImagePath != null)
          Center(
            child: Image.file(
              File(_capturedImagePath!),
              fit: BoxFit.contain,
            ),
          )
        else if (_controller != null)
          Center(
            child: CameraPreview(_controller!),
          )
        else
          const ColoredBox(color: Colors.black),

        // Viewfinder and scrim overlay
        const Positioned.fill(
          child: CustomPaint(
            painter: CameraOverlayPainter(),
          ),
        ),

        // Controls and instructions overlay
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top instruction banner
            Container(
              margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.75),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white24),
              ),
              child: Text(
                _isCapturing ? Strings.scanReadingStrip : Strings.scanInstruction,
                style: AppTheme.bodyStyle.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: kBodyTextSp,
                ),
                textAlign: TextAlign.center,
              ),
            ),

            const Spacer(),

            if (_scanFeedbackMessage != null)
              _buildFeedbackPanel(_scanFeedbackMessage!)
            else
              _buildCaptureControls(),
          ],
        ),
      ],
    );
  }

  Widget _buildCaptureControls() {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.85),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(kMinTapTarget),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: _isCapturing
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.5,
                    ),
                  )
                : const Icon(Icons.camera_alt, size: 28),
            label: Text(
              _isCapturing
                  ? Strings.scanReadingStrip
                  : Strings.scanCaptureButton,
              style: AppTheme.buttonStyle,
            ),
            onPressed: _isCapturing ? null : _capturePhoto,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white70, width: 2),
              minimumSize: const Size.fromHeight(kMinTapTarget),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.keyboard_outlined, size: 28),
            label: const Text(
              Strings.scanTypeInstead,
              style: AppTheme.buttonStyle,
            ),
            onPressed: _navigateToFindMedicine,
          ),
        ],
      ),
    );
  }

  Widget _buildFeedbackPanel(String message) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.92),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: const Border(
          top: BorderSide(color: Colors.amber, width: 2),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            style: AppTheme.bodyStyle.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primaryBlue,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(kMinTapTarget),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.refresh, size: 28),
            label: const Text(
              Strings.scanTryAgain,
              style: AppTheme.buttonStyle,
            ),
            onPressed: () {
              setState(() {
                _scanFeedbackMessage = null;
              });
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              side: const BorderSide(color: Colors.white70, width: 2),
              minimumSize: const Size.fromHeight(kMinTapTarget),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            icon: const Icon(Icons.keyboard_outlined, size: 28),
            label: const Text(
              Strings.scanTypeInstead,
              style: AppTheme.buttonStyle,
            ),
            onPressed: _navigateToFindMedicine,
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(),
          const Icon(
            Icons.no_photography_outlined,
            size: 80,
            color: Colors.white70,
          ),
          const SizedBox(height: 24),
          Text(
            message,
            style: AppTheme.bodyStyle.copyWith(color: Colors.white),
            textAlign: TextAlign.center,
          ),
          const Spacer(),
          BigButton(
            label: Strings.scanTypeInstead,
            icon: Icons.keyboard_outlined,
            onPressed: _navigateToFindMedicine,
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
