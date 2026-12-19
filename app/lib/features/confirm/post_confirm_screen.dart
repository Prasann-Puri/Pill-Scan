import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../domain/my_medicine.dart';
import '../../providers.dart';
import '../../widgets/app_back_button.dart';
import '../../widgets/big_button.dart';
import '../../widgets/disclaimer_bar.dart';
import '../find_medicine/find_medicine_screen.dart';
import '../my_medicines/my_medicines_screen.dart';
import '../result/result_screen.dart';
import '../scan/camera_scan_screen.dart';

/// Post-confirmation screen presenting explicit next actions without
/// auto-opening the camera or auto-triggering a safety check.
class PostConfirmScreen extends ConsumerWidget {
  const PostConfirmScreen({super.key, required this.addedMedicine});

  final MyMedicine addedMedicine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final medicines = ref.watch(medicineListProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(Strings.postConfirmTitle),
        leadingWidth: 116,
        leading: const AppBackButton(),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppTheme.greenFill,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppTheme.greenBorder,
                            width: 2,
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.check_circle_outline,
                              color: AppTheme.greenBorder,
                              size: 32,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    Strings.postConfirmHeading,
                                    style: AppTheme.bodyStyle.copyWith(
                                      color: AppTheme.greenText,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    addedMedicine.brandName,
                                    style: AppTheme.headingStyle,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${medicines.length} medicine(s) in your list',
                                    style: AppTheme.bodyStyle.copyWith(
                                      color: AppTheme.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      BigButton(
                        label: Strings.postConfirmAddAnother,
                        icon: Icons.playlist_add_outlined,
                        variant: BigButtonVariant.secondary,
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const MyMedicinesScreen(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      BigButton(
                        label: Strings.postConfirmScanAnother,
                        icon: Icons.camera_alt_outlined,
                        variant: BigButtonVariant.secondary,
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const CameraScanScreen(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      BigButton(
                        label: Strings.postConfirmSearchManual,
                        icon: Icons.search,
                        variant: BigButtonVariant.secondary,
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const FindMedicineScreen(),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      BigButton(
                        label: Strings.postConfirmCheckSafety,
                        icon: Icons.health_and_safety_outlined,
                        onPressed: () => _runSafetyCheck(context, ref),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const DisclaimerBar(),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _runSafetyCheck(BuildContext context, WidgetRef ref) async {
    final medicines = ref.read(medicineListProvider);
    if (medicines.isEmpty) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Padding(
          padding: EdgeInsets.all(16),
          child: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Expanded(child: Text(Strings.loading)),
            ],
          ),
        ),
      ),
    );

    try {
      final repo = ref.read(repositoryProvider);
      final allergies = ref.read(allergyListProvider);
      final result = await repo.check(
        medicines.map((m) => m.medicineId).toList(),
        allergies: allergies,
        medicineDetails: medicines,
      );
      if (!context.mounted) return;
      Navigator.pop(context);
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ResultScreen(result: result)),
      );
    } catch (_) {
      if (!context.mounted) return;
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(Strings.errorGeneric)),
      );
    }
  }
}
