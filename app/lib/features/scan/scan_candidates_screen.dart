import 'package:flutter/material.dart';
import '../../core/constants.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../domain/medicine_search_result.dart';
import '../../domain/strip_metadata.dart';
import '../../widgets/app_back_button.dart';
import '../../widgets/big_button.dart';
import '../confirm/confirm_screen.dart';
import '../find_medicine/find_medicine_screen.dart';

/// Candidate disambiguation screen shown when OCR matches multiple medicines.
///
/// Never preselects or automatically adds any medicine. Every selection routes
/// through [ConfirmScreen] for explicit user confirmation.
class ScanCandidatesScreen extends StatelessWidget {
  const ScanCandidatesScreen({
    super.key,
    required this.candidates,
    this.stripMetadata = const StripMetadata(),
  });

  final List<MedicineSearchResult> candidates;
  final StripMetadata stripMetadata;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(Strings.scanCandidatesTitle),
        leadingWidth: 116,
        leading: const AppBackButton(),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                Strings.scanCandidatesHeading,
                style: AppTheme.bodyStyle.copyWith(
                  fontWeight: FontWeight.bold,
                  fontSize: 22,
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: ListView.separated(
                  itemCount: candidates.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final med = candidates[index];
                    return _CandidateTile(
                      medicine: med,
                      stripMetadata: stripMetadata,
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              BigButton(
                label: Strings.scanCandidatesNone,
                icon: Icons.keyboard_outlined,
                variant: BigButtonVariant.secondary,
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const FindMedicineScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CandidateTile extends StatelessWidget {
  const _CandidateTile({
    required this.medicine,
    required this.stripMetadata,
  });

  final MedicineSearchResult medicine;
  final StripMetadata stripMetadata;

  @override
  Widget build(BuildContext context) {
    final ingredientText = medicine.hasKnownIngredient
        ? medicine.salts
            .map((s) =>
                s.strengthText != null ? '${s.name} ${s.strengthText}' : s.name)
            .join(', ')
        : Strings.myMedsNoIngredient;

    return Semantics(
      button: true,
      label: '${medicine.brandName}, $ingredientText. Tap to review.',
      child: InkWell(
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ConfirmScreen(
                medicine: medicine,
                stripMetadata: stripMetadata,
              ),
            ),
          );
        },
        borderRadius: BorderRadius.circular(12),
        child: Container(
          constraints: const BoxConstraints(minHeight: kMinTapTarget),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            color: AppTheme.surfaceWhite,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.cardBorder, width: 1.5),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      medicine.brandName,
                      style: AppTheme.bodyStyle.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${Strings.myMedsIngredientPrefix}$ingredientText',
                      style: AppTheme.bodyStyle.copyWith(
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              const Icon(
                Icons.chevron_right,
                size: 28,
                color: AppTheme.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
