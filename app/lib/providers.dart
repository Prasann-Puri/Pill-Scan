import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'domain/my_medicine.dart';
import 'data/api_repository.dart';
import 'data/medicine_repository.dart';
import 'data/mock_repository.dart';

const String kApiBaseUrl = String.fromEnvironment(
  'PILLSAFE_API_BASE_URL',
  defaultValue: 'http://10.0.2.2:8000',
);

const bool kUseMockRepository = bool.fromEnvironment(
  'USE_MOCK_REPO',
  defaultValue: false,
);

// ── Repository provider ───────────────────────────────────────────────────────

/// Provides the active [MedicineRepository].
/// Override in tests: `overrides: [repositoryProvider.overrideWithValue(...)]`
/// Pass `--dart-define=USE_MOCK_REPO=true` for offline mock mode.
final repositoryProvider = Provider<MedicineRepository>(
  (ref) => kUseMockRepository
      ? MockMedicineRepository()
      : ApiMedicineRepository(baseUrl: kApiBaseUrl),
);

// ── Medicine list ─────────────────────────────────────────────────────────────

/// Holds the list of medicines the user has confirmed.
/// Stored in memory for now; SQLite persistence to be added in a later phase.
class MedicineListNotifier extends StateNotifier<List<MyMedicine>> {
  MedicineListNotifier() : super([]);

  /// Add a confirmed medicine. Ignores exact duplicate IDs.
  void add(MyMedicine medicine) {
    if (state.any((m) => m.medicineId == medicine.medicineId)) return;
    state = [...state, medicine];
  }

  /// Remove a medicine by ID.
  void remove(int medicineId) {
    state = state.where((m) => m.medicineId != medicineId).toList();
  }
}

final medicineListProvider =
    StateNotifierProvider<MedicineListNotifier, List<MyMedicine>>(
  (ref) => MedicineListNotifier(),
);
