import 'package:flutter/material.dart';
import '../core/constants.dart';
import '../core/strings.dart';
import '../core/theme.dart';

/// Elderly-friendly AppBar back button with a visible "Back" text label
/// and a minimum 64dp tap target (docs/ui-principles.md §1, §4).
class AppBackButton extends StatelessWidget {
  const AppBackButton({
    super.key,
    this.color = AppTheme.textPrimary,
  });

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: Strings.back,
      child: TextButton.icon(
        onPressed: () => Navigator.pop(context),
        icon: Icon(Icons.arrow_back, size: 26, color: color),
        label: Text(
          Strings.back,
          style: TextStyle(
            fontSize: kBodyTextSp,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
        style: TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: const Size(112, kMinTapTarget),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    );
  }
}
