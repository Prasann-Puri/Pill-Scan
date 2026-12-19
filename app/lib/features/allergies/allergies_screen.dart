import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants.dart';
import '../../core/strings.dart';
import '../../core/theme.dart';
import '../../domain/user_allergy.dart';
import '../../providers.dart';
import '../../widgets/app_back_button.dart';
import '../../widgets/big_button.dart';

/// Elderly-friendly screen for declaring and managing patient drug allergies.
class AllergiesScreen extends ConsumerWidget {
  const AllergiesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allergies = ref.watch(allergyListProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text(Strings.allergiesTitle),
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
                Strings.allergiesNote,
                style: AppTheme.bodyStyle.copyWith(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 16),
              BigButton(
                label: Strings.allergiesAdd,
                icon: Icons.add,
                onPressed: () => _showAllergyDialog(context, ref),
              ),
              const SizedBox(height: 20),
              Expanded(
                child: allergies.isEmpty
                    ? const Center(
                        child: Text(
                          Strings.allergiesEmpty,
                          style: AppTheme.bodyStyle,
                          textAlign: TextAlign.center,
                        ),
                      )
                    : ListView.separated(
                        itemCount: allergies.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final allergy = allergies[index];
                          return Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: AppTheme.greyBorder,
                                width: 1.5,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        allergy.allergen,
                                        style: AppTheme.bodyStyle.copyWith(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      if (allergy.reaction != null &&
                                          allergy.reaction!.isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          'Reaction: ${allergy.reaction}',
                                          style: AppTheme.bodyStyle.copyWith(
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  onPressed: () => _showAllergyDialog(
                                    context,
                                    ref,
                                    existing: allergy,
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(64, kMinTapTarget),
                                  ),
                                  child: const Text('Edit'),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  onPressed: allergy.id == null
                                      ? null
                                      : () => ref
                                          .read(allergyListProvider.notifier)
                                          .remove(allergy.id!),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(64, kMinTapTarget),
                                    foregroundColor: AppTheme.redBorder,
                                    side: const BorderSide(
                                      color: AppTheme.redBorder,
                                    ),
                                  ),
                                  child: const Text(Strings.myMedsRemove),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showAllergyDialog(
    BuildContext context,
    WidgetRef ref, {
    UserAllergy? existing,
  }) async {
    final result = await showDialog<UserAllergy>(
      context: context,
      builder: (_) => _AllergyDialog(existing: existing),
    );
    if (result != null) {
      await ref.read(allergyListProvider.notifier).addOrUpdate(result);
    }
  }
}

class _AllergyDialog extends StatefulWidget {
  const _AllergyDialog({this.existing});
  final UserAllergy? existing;

  @override
  State<_AllergyDialog> createState() => _AllergyDialogState();
}

class _AllergyDialogState extends State<_AllergyDialog> {
  late final TextEditingController _allergenController;
  late final TextEditingController _reactionController;

  @override
  void initState() {
    super.initState();
    _allergenController =
        TextEditingController(text: widget.existing?.allergen ?? '');
    _reactionController =
        TextEditingController(text: widget.existing?.reaction ?? '');
  }

  @override
  void dispose() {
    _allergenController.dispose();
    _reactionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.existing == null ? Strings.allergiesAdd : 'Edit allergy',
        style: AppTheme.headingStyle,
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _allergenController,
              decoration: const InputDecoration(
                labelText: 'Medicine or ingredient name',
                hintText: 'e.g. Penicillin, Aspirin',
              ),
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reactionController,
              decoration: const InputDecoration(
                labelText: 'Reaction (optional)',
                hintText: 'e.g. Rash, swelling',
              ),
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
          onPressed: () {
            final allergen = _allergenController.text.trim();
            if (allergen.isEmpty) {
              Navigator.pop(context);
              return;
            }
            final reaction = _reactionController.text.trim();
            Navigator.pop(
              context,
              UserAllergy(
                id: widget.existing?.id,
                allergen: allergen,
                reaction: reaction.isEmpty ? null : reaction,
                severity: widget.existing?.severity,
                createdAt: widget.existing?.createdAt ?? DateTime.now(),
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
