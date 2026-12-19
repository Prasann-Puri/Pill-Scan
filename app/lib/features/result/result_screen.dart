import 'package:flutter/material.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../domain/check_result.dart';
import '../../widgets/app_back_button.dart';
import '../../widgets/big_button.dart';
import '../../widgets/disclaimer_bar.dart';
import '../../widgets/status_banner.dart';

/// Screen 6 — Result.
///
/// Layout order (Phase 3 spec):
///   1. StatusBanner (colour + icon + word)
///   2. ONE-sentence summary (large text)
///   3. "Call my doctor / family" (RED only, before "Tell me more")
///   4. "Tell me more" toggle
///   5. [Expanded details when toggled]
///   6. DisclaimerBar pinned to bottom (always, cannot be dismissed)
class ResultScreen extends StatefulWidget {
  const ResultScreen({super.key, required this.result});

  final CheckResult result;

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  bool _showDetails = false;

  @override
  Widget build(BuildContext context) {
    final result = widget.result;
    final isRed = result.overall == OverallStatus.red;

    return Scaffold(
      appBar: AppBar(
        title: const Text(Strings.resultTitle),
        leadingWidth: 116,
        leading: const AppBackButton(),
      ),
      // DisclaimerBar is pinned — use a Column inside body
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. Status banner
                  StatusBanner(status: result.overall),
                  const SizedBox(height: 20),

                  // 2. ONE-sentence summary
                  Text(
                    result.summary,
                    style: AppTheme.bodyStyle.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (result.precautions.any(
                    (p) => p.toLowerCase().contains('demonstration mode only'),
                  )) ...[
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppTheme.yellowFill,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppTheme.yellowBorder,
                          width: 2,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.info_outline,
                            color: AppTheme.yellowText,
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              Strings.demoModeBanner,
                              style: AppTheme.bodyStyle.copyWith(
                                color: AppTheme.yellowText,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 24),

                  // 3. Call button — RED results only, placed before "Tell me more"
                  if (isRed) ...[
                    BigButton(
                      label: Strings.resultCallButton,
                      icon: Icons.phone_outlined,
                      onPressed: () => _showCallDialog(context),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // 4. Tell me more toggle
                  OutlinedButton.icon(
                    icon: Icon(
                      _showDetails
                          ? Icons.expand_less
                          : Icons.expand_more,
                    ),
                    label: Text(
                      _showDetails
                          ? Strings.resultHideDetails
                          : Strings.resultTellMore,
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 64),
                      textStyle: AppTheme.buttonStyle,
                    ),
                    onPressed: () =>
                        setState(() => _showDetails = !_showDetails),
                  ),

                  // 5. Expanded details
                  if (_showDetails) ...[
                    const SizedBox(height: 20),
                    _buildDetails(result),
                  ],

                  const SizedBox(height: 20),
                  // Done button
                  BigButton(
                    label: Strings.resultDone,
                    icon: Icons.check,
                    variant: BigButtonVariant.secondary,
                    onPressed: () => Navigator.pop(context),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),

          // 6. Persistent disclaimer bar — always visible, cannot be dismissed
          const DisclaimerBar(),
        ],
      ),
    );
  }

  Widget _buildDetails(CheckResult result) {
    final children = <Widget>[];

    // Interactions
    for (final interaction in result.interactions) {
      final sev = interaction.severity.toLowerCase();
      final borderColor = sev == 'major'
          ? AppTheme.redBorder
          : sev == 'moderate'
              ? AppTheme.yellowBorder
              : AppTheme.greyBorder;
      children.add(_DetailCard(
        heading: Strings.resultInteractionHeading,
        headingColor: borderColor,
        lines: [
          '${interaction.saltA} + ${interaction.saltB}',
          'Severity: ${interaction.severity.toUpperCase()}',
          interaction.description,
          '${Strings.resultSourceLabel}${interaction.source}',
          if (interaction.sourceDate != null)
            '${Strings.resultDataLabel}${interaction.sourceDate}',
        ],
      ));
    }

    // Duplicates
    for (final dup in result.duplicates) {
      children.add(_DetailCard(
        heading: Strings.resultDuplicateHeading,
        headingColor: AppTheme.yellowBorder,
        lines: [dup.message],
      ));
    }

    // Unchecked
    for (final u in result.unchecked) {
      children.add(_DetailCard(
        heading: Strings.resultUncheckedHeading,
        headingColor: AppTheme.greyBorder,
        lines: [
          'Medicine ID ${u.medicineId}: ${u.reason}',
        ],
      ));
    }

    // Medicines evaluated (with active ingredients & schedule details)
    if (result.medicinesEvaluated.isNotEmpty) {
      children.add(_DetailCard(
        heading: Strings.resultMedicinesHeading,
        headingColor: AppTheme.textPrimary,
        lines: result.medicinesEvaluated.map((m) {
          final salts = m.salts.isEmpty ? 'Unknown ingredients' : m.salts.join(' + ');
          final schedule = [
            if (m.prescribedDose != null && m.prescribedDose!.isNotEmpty) m.prescribedDose!,
            if (m.frequency != null && m.frequency!.isNotEmpty) m.frequency!,
            if (m.usualTime != null && m.usualTime!.isNotEmpty) m.usualTime!,
            if (m.foodInstruction != null && m.foodInstruction!.isNotEmpty)
              m.foodInstruction!.replaceAll('_', ' '),
          ].join(' • ');
          return schedule.isEmpty
              ? '${m.brandName} ($salts)'
              : '${m.brandName} ($salts) — $schedule';
        }).toList(),
      ));
    }

    // Allergy conflicts
    for (final c in result.allergyConflicts) {
      children.add(_DetailCard(
        heading: '${Strings.resultAllergiesHeading}: ${c.allergen}',
        headingColor:
            c.status == 'exact_match' ? AppTheme.redBorder : AppTheme.yellowBorder,
        lines: [
          c.message,
        ],
      ));
    }

    // Documented adverse effects
    if (result.adverseEffects.isNotEmpty) {
      children.add(_DetailCard(
        heading: Strings.resultAdverseEffectsHeading,
        headingColor: AppTheme.yellowBorder,
        lines: result.adverseEffects.map((e) {
          final target = e.relatedSalt != null
              ? '${e.salt} + ${e.relatedSalt}'
              : e.salt;
          final sourceLine = e.attributionNote != null
              ? '${e.source} (${e.attributionNote})'
              : e.source;
          return '$target: ${e.reactionText} [$sourceLine]';
        }).toList(),
      ));
    }

    // Evidence-based timing & food guidance
    if (result.timingGuidance.isNotEmpty) {
      children.add(_DetailCard(
        heading: Strings.resultTimingHeading,
        headingColor: AppTheme.greenBorder,
        lines: result.timingGuidance.map((t) {
          final pair = t.saltB != null ? '${t.saltA} + ${t.saltB}' : t.saltA;
          final sep = t.separationMinutes != null
              ? 'Separate by ${t.separationMinutes} min. '
              : '';
          final food = t.foodInstruction != null
              ? '(${t.foodInstruction!.replaceAll('_', ' ')}) '
              : '';
          final resolution = t.saltB != null
              ? (t.resolvesInteraction
                  ? ' (Spacing doses may help reduce absorption interaction.)'
                  : ' (Spacing doses does not eliminate systemic interaction.)')
              : '';
          return '$pair: $sep$food${t.explanation}$resolution [${t.source}]';
        }).toList(),
      ));
    }

    // Precautions
    if (result.precautions.isNotEmpty) {
      children.add(_DetailCard(
        heading: Strings.resultPrecautionsHeading,
        headingColor: AppTheme.greyBorder,
        lines: result.precautions,
      ));
    }

    // Attributions
    if (result.attributions.isNotEmpty) {
      children.add(_DetailCard(
        heading: Strings.resultAttributionsHeading,
        headingColor: AppTheme.greyBorder,
        lines: result.attributions.map((a) {
          final lic = a.licenseReference != null ? ' — ${a.licenseReference}' : '';
          return '${a.source} (v${a.version})$lic';
        }).toList(),
      ));
    }

    // Data version
    if (result.dataVersion.isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          '${Strings.resultDataLabel}${result.dataVersion}',
          style: AppTheme.smallStyle,
          textAlign: TextAlign.center,
        ),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  void _showCallDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(Strings.resultCallDialogTitle,
            style: AppTheme.headingStyle),
        content:
            const Text(Strings.resultCallDialogBody, style: AppTheme.bodyStyle),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text(Strings.resultCallDialogOk),
          ),
        ],
      ),
    );
  }
}

class _DetailCard extends StatelessWidget {
  const _DetailCard({
    required this.heading,
    required this.headingColor,
    required this.lines,
  });

  final String heading;
  final Color headingColor;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: headingColor, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            style: AppTheme.bodyStyle.copyWith(
              fontWeight: FontWeight.bold,
              color: headingColor,
            ),
          ),
          const SizedBox(height: 8),
          ...lines.map(
            (line) => Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(line, style: AppTheme.bodyStyle),
            ),
          ),
        ],
      ),
    );
  }
}
