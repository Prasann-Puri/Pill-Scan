import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'data/api_repository.dart';
import 'data/local_medicine_store.dart';
import 'data/medicine_repository.dart';
import 'data/mock_repository.dart';
import 'domain/my_medicine.dart';

const String kApiBaseUrl = String.fromEnvironment(
  'PILLSAFE_API_BASE_URL',
  defaultValue: 'http://10.0.2.2:8000',
);

const bool kUseMockRepository = bool.fromEnvironment(
  'USE_MOCK_REPO',
  defaultValue: false,
);

// ── Repository & store providers ──────────────────────────────────────────────

/// Provides the active [MedicineRepository].
/// Override in tests: `overrides: [repositoryProvider.overrideWithValue(...)]`
/// Pass `--dart-define=USE_MOCK_REPO=true` for offline mock mode.
final repositoryProvider = Provider<MedicineRepository>(
  (ref) => kUseMockRepository
      ? MockMedicineRepository()
      : ApiMedicineRepository(baseUrl: kApiBaseUrl),
);

/// Optional on-device SQLite store; overridden in `main()` at app startup.
final localMedicineStoreProvider = Provider<LocalMedicineStore?>((ref) => null);

/// Initial persisted medicines loaded at startup; overridden in `main()`.
final initialMedicinesProvider = Provider<List<MyMedicine>>((ref) => const []);

// ── Medicine list ─────────────────────────────────────────────────────────────

/// Holds the list of medicines the user has confirmed and persists changes
/// when [localMedicineStoreProvider] is configured.
class MedicineListNotifier extends StateNotifier<List<MyMedicine>> {
  MedicineListNotifier({
    LocalMedicineStore? store,
    List<MyMedicine> initialItems = const [],
  })  : _store = store,
        super(initialItems);

  final LocalMedicineStore? _store;

  /// Add a confirmed medicine. Ignores exact duplicate IDs.
  void add(MyMedicine medicine) {
    if (state.any((m) => m.medicineId == medicine.medicineId)) return;
    state = [...state, medicine];
    unawaited(_persistSave(medicine));
  }

  /// Remove a medicine by ID.
  void remove(int medicineId) {
    state = state.where((m) => m.medicineId != medicineId).toList();
    unawaited(_persistDelete(medicineId));
  }

  Future<void> _persistSave(MyMedicine medicine) async {
    final store = _store;
    if (store == null) return;
    try {
      await store.save(medicine);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to persist medicine ${medicine.medicineId}: $e');
      }
    }
  }

  Future<void> _persistDelete(int medicineId) async {
    final store = _store;
    if (store == null) return;
    try {
      await store.delete(medicineId);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to delete medicine $medicineId: $e');
      }
    }
  }
}

final medicineListProvider =
    StateNotifierProvider<MedicineListNotifier, List<MyMedicine>>(
  (ref) => MedicineListNotifier(
    store: ref.watch(localMedicineStoreProvider),
    initialItems: ref.watch(initialMedicinesProvider),
  ),
);
