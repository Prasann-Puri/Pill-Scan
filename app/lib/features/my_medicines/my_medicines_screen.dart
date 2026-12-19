import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../domain/my_medicine.dart';
import '../../providers.dart';
import '../../widgets/app_back_button.dart';
import '../../widgets/big_button.dart';
import '../allergies/allergies_screen.dart';
import '../find_medicine/find_medicine_screen.dart';
import '../scan/camera_scan_screen.dart';
import '../result/result_screen.dart';

/// Screen 5 — My Medicines.
/// Lists confirmed medicines; allows adding more and running the check.
/// "Check my medicines" is hidden when the list is empty — not disabled.
class MyMedicinesScreen extends ConsumerWidget {
  const MyMedicinesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final medicines = ref.watch(medicineListProvider);
    final allergies = ref.watch(allergyListProvider);
    final isEmpty = medicines.isEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text(Strings.myMedsTitle),
        leadingWidth: 116,
        leading: const AppBackButton(),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Add / Scan buttons always visible at top
              BigButton(
                label: Strings.myMedsScan,
                icon: Icons.camera_alt_outlined,
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const CameraScanScreen(),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              BigButton(
                label: Strings.myMedsAdd,
                icon: Icons.add,
                variant: BigButtonVariant.secondary,
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const FindMedicineScreen(),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const AllergiesScreen(),
                  ),
                ),
                icon: const Icon(Icons.health_and_safety_outlined, size: 22),
                label: Text(
                  allergies.isEmpty
                      ? Strings.allergiesButton
                      : '${Strings.allergiesButton} (${allergies.length})',
                ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, kMinTapTarget),
                  textStyle: AppTheme.buttonStyle,
                ),
              ),
              const SizedBox(height: 20),
              // Medicine list or empty state
              Expanded(
                child: isEmpty
                    ? _buildEmptyState()
                    : _buildMedicineList(context, ref, medicines),
              ),
              // "Check my medicines" only when list is non-empty
              if (!isEmpty) ...[
                const SizedBox(height: 16),
                BigButton(
                  label: Strings.myMedsCheck,
                  icon: Icons.search,
                  onPressed: () => _runCheck(context, ref, medicines
                      .map((m) => m.medicineId)
                      .toList()),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return const Center(
      child: Text(
        Strings.myMedsEmpty,
        style: AppTheme.bodyStyle,
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildMedicineList(BuildContext context, WidgetRef ref, medicines) {
    return ListView.separated(
      itemCount: medicines.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, i) {
        final med = medicines[i];
        final ingredient = med.hasKnownIngredient
            ? med.ingredientSummary
            : Strings.myMedsNoIngredient;
        return Container(
          constraints: const BoxConstraints(minHeight: kMinTapTarget),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: AppTheme.surfaceWhite,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.cardBorder),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(med.brandName,
                        style: AppTheme.bodyStyle
                            .copyWith(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text(
                      '${Strings.myMedsIngredientPrefix}$ingredient',
                      style: AppTheme.bodyStyle
                          .copyWith(color: AppTheme.textSecondary),
                    ),
                    if (med.batchNumber != null || med.expiryDateText != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        [
                          if (med.batchNumber != null)
                            '${Strings.stripBatchLabel}${med.batchNumber}',
                          if (med.expiryDateText != null)
                            '${Strings.stripExpiryLabel}${med.expiryDateText}',
                        ].join(' • '),
                        style: AppTheme.bodyStyle.copyWith(
                          color: med.isExpired()
                              ? AppTheme.redText
                              : AppTheme.textSecondary,
                          fontWeight:
                              med.isExpired() ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                    ],
                    if (med.isExpired()) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: AppTheme.redBorder,
                            size: 20,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            Strings.myMedsExpiredBadge,
                            style: AppTheme.bodyStyle.copyWith(
                              color: AppTheme.redText,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (_hasScheduleDetails(med)) ...[
                      const SizedBox(height: 6),
                      Text(
                        _formatScheduleSummary(med),
                        style: AppTheme.bodyStyle.copyWith(
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () => _editDetailsDialog(context, ref, med),
                      icon: const Icon(Icons.schedule_outlined, size: 20),
                      label: const Text(Strings.myMedsEditDetails),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(120, kMinTapTarget),
                        textStyle: AppTheme.buttonStyle,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // Remove button
              Semantics(
                label: '${Strings.myMedsRemove} ${med.brandName}',
                button: true,
                child: OutlinedButton.icon(
                  onPressed: () => _confirmRemove(context, ref, med.medicineId,
                      med.brandName),
                  icon: const Icon(Icons.delete_outline, size: 20),
                  label: const Text(Strings.myMedsRemove),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(80, kMinTapTarget),
                    foregroundColor: AppTheme.redBorder,
                    side: const BorderSide(color: AppTheme.redBorder),
                    textStyle: AppTheme.buttonStyle,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmRemove(
    BuildContext context,
    WidgetRef ref,
    int medicineId,
    String brandName,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(Strings.myMedsRemoveDialogTitle,
            style: AppTheme.headingStyle),
        content: Text('$brandName\n\n${Strings.myMedsRemoveDialogBody}',
            style: AppTheme.bodyStyle),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(Strings.myMedsRemoveNo),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(Strings.myMedsRemoveYes),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      ref.read(medicineListProvider.notifier).remove(medicineId);
    }
  }

  Future<void> _runCheck(
    BuildContext context,
    WidgetRef ref,
    List<int> ids,
  ) async {
    // Show loading dialog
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
      final medicines = ref.read(medicineListProvider);
      final result = await repo.check(
        ids,
        allergies: allergies,
        medicineDetails: medicines,
      );
      if (!context.mounted) return;
      Navigator.pop(context); // dismiss loading
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ResultScreen(result: result)),
      );
    } catch (_) {
      if (!context.mounted) return;
      Navigator.pop(context); // dismiss loading
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(Strings.errorGeneric)),
      );
    }
  }

  bool _hasScheduleDetails(MyMedicine med) {
    return (med.prescribedDose?.isNotEmpty ?? false) ||
        (med.frequency?.isNotEmpty ?? false) ||
        (med.usualTime?.isNotEmpty ?? false) ||
        (med.foodInstruction?.isNotEmpty ?? false);
  }

  String _formatScheduleSummary(MyMedicine med) {
    final parts = <String>[
      if (med.prescribedDose != null && med.prescribedDose!.isNotEmpty)
        med.prescribedDose!,
      if (med.frequency != null && med.frequency!.isNotEmpty) med.frequency!,
      if (med.usualTime != null && med.usualTime!.isNotEmpty) med.usualTime!,
      if (med.foodInstruction != null && med.foodInstruction!.isNotEmpty)
        med.foodInstruction!.replaceAll('_', ' '),
    ];
    return parts.join(' • ');
  }

  Future<void> _editDetailsDialog(
    BuildContext context,
    WidgetRef ref,
    MyMedicine med,
  ) async {
    final updated = await showDialog<Map<String, String?>>(
      context: context,
      builder: (_) => _ScheduleDetailsDialog(med: med),
    );
    if (updated != null) {
      ref.read(medicineListProvider.notifier).updateDetails(
            med.medicineId,
            prescribedDose: updated['dose'],
            frequency: updated['frequency'],
            usualTime: updated['time'],
            foodInstruction: updated['food'],
          );
    }
  }
}

class _ScheduleDetailsDialog extends StatefulWidget {
  const _ScheduleDetailsDialog({required this.med});
  final MyMedicine med;

  @override
  State<_ScheduleDetailsDialog> createState() => _ScheduleDetailsDialogState();
}

class _ScheduleDetailsDialogState extends State<_ScheduleDetailsDialog> {
  late final TextEditingController _doseCtrl;
  late final TextEditingController _freqCtrl;
  late final TextEditingController _timeCtrl;
  String? _food;

  @override
  void initState() {
    super.initState();
    _doseCtrl = TextEditingController(text: widget.med.prescribedDose ?? '');
    _freqCtrl = TextEditingController(text: widget.med.frequency ?? '');
    _timeCtrl = TextEditingController(text: widget.med.usualTime ?? '');
    _food = widget.med.foodInstruction;
  }

  @override
  void dispose() {
    _doseCtrl.dispose();
    _freqCtrl.dispose();
    _timeCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.med.brandName, style: AppTheme.headingStyle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _doseCtrl,
              decoration: const InputDecoration(
                labelText: Strings.myMedsDoseLabel,
                hintText: 'e.g. 1 tablet',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _freqCtrl,
              decoration: const InputDecoration(
                labelText: Strings.myMedsFrequencyLabel,
                hintText: 'e.g. Twice daily',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _timeCtrl,
              decoration: const InputDecoration(
                labelText: Strings.myMedsTimeLabel,
                hintText: 'e.g. 08:00, 20:00',
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: _food,
              decoration: const InputDecoration(
                labelText: Strings.myMedsFoodLabel,
              ),
              items: const [
                DropdownMenuItem(value: null, child: Text('Not specified')),
                DropdownMenuItem(
                  value: 'before_food',
                  child: Text('Before food'),
                ),
                DropdownMenuItem(
                  value: 'after_food',
                  child: Text('After food'),
                ),
                DropdownMenuItem(
                  value: 'with_food',
                  child: Text('With food'),
                ),
              ],
              onChanged: (val) => setState(() => _food = val),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(Strings.cancel),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, {
            'dose': _doseCtrl.text.trim().isEmpty ? null : _doseCtrl.text.trim(),
            'frequency':
                _freqCtrl.text.trim().isEmpty ? null : _freqCtrl.text.trim(),
            'time': _timeCtrl.text.trim().isEmpty ? null : _timeCtrl.text.trim(),
            'food': _food,
          }),
          child: const Text(Strings.myMedsSaveDetails),
        ),
      ],
    );
  }
}
