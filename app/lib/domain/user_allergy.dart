/// Patient-declared allergy entry persisted locally in SQLite.
class UserAllergy {
  const UserAllergy({
    this.id,
    required this.allergen,
    this.reaction,
    this.severity,
    required this.createdAt,
  });

  final int? id;
  final String allergen;
  final String? reaction;
  final String? severity;
  final DateTime createdAt;

  Map<String, dynamic> toApiJson() => {
        'allergen': allergen,
        if (reaction != null && reaction!.isNotEmpty) 'reaction': reaction,
        if (severity != null && severity!.isNotEmpty) 'severity': severity,
      };
}
