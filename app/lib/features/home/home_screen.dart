import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../providers.dart';
import '../../widgets/big_button.dart';
import '../../widgets/disclaimer_bar.dart';
import '../my_medicines/my_medicines_screen.dart';
import '../scan/camera_scan_screen.dart';

/// Screen 1 — Home.
/// ONE primary action: Scan medicine.
/// ONE secondary action: My medicines.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final medsCount = ref.watch(medicineListProvider).length;
    final allergiesCount = ref.watch(allergyListProvider).length;

    return Scaffold(
      backgroundColor: AppTheme.backgroundGrey,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Hero Header Card
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppTheme.primaryBlueDark, AppTheme.primaryBlue],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x241565C0),
                      blurRadius: 18,
                      offset: Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(
                            Icons.health_and_safety_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                Strings.appName,
                                style: TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                  height: 1.15,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                Strings.homeTagline,
                                style: AppTheme.smallStyle.copyWith(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Text(
                      Strings.homeSubtitle,
                      style: AppTheme.bodyStyle.copyWith(
                        color: Colors.white,
                        height: 1.4,
                      ),
                    ),
                    if (medsCount > 0 || allergiesCount > 0) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          '$medsCount saved medicine${medsCount == 1 ? '' : 's'}'
                          '  ·  $allergiesCount allerg${allergiesCount == 1 ? 'y' : 'ies'}',
                          style: AppTheme.smallStyle.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // 3-step visual guide card
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceWhite,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppTheme.cardBorder),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _StepTile(
                        icon: Icons.camera_alt_outlined,
                        label: Strings.homeStepScan,
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 18,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: _StepTile(
                        icon: Icons.fact_check_outlined,
                        label: Strings.homeStepConfirm,
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 18,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    Expanded(
                      child: _StepTile(
                        icon: Icons.verified_user_outlined,
                        label: Strings.homeStepCheck,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Primary CTA — Scan medicine
              BigButton(
                label: Strings.homeScan,
                icon: Icons.camera_alt_outlined,
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const CameraScanScreen(),
                    ),
                  );
                },
              ),
              const SizedBox(height: 16),

              // Secondary CTA — My medicines
              BigButton(
                label: Strings.homeMyMeds,
                icon: Icons.medication_outlined,
                variant: BigButtonVariant.secondary,
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const MyMedicinesScreen(),
                    ),
                  );
                },
              ),
              const SizedBox(height: 24),

              const DisclaimerBar(),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: AppTheme.softBlueTint,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: AppTheme.primaryBlue, size: 22),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: AppTheme.smallStyle.copyWith(
            color: AppTheme.textPrimary,
            fontWeight: FontWeight.w600,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
