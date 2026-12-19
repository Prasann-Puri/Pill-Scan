import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'data/api_repository.dart';
import 'data/local_medicine_store.dart';
import 'data/medicine_repository.dart';
import 'data/mock_repository.dart';
import 'domain/my_medicine.dart';
import 'domain/user_allergy.dart';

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

/// Initial persisted allergies loaded at startup; overridden in `main()`.
final initialAllergiesProvider = Provider<List<UserAllergy>>((ref) => const []);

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

  /// Update optional patient-provided administration details.
  void updateDetails(
    int medicineId, {
    String? prescribedDose,
    String? frequency,
    String? usualTime,
    String? foodInstruction,
  }) {
    MyMedicine? updated;
    state = [
      for (final m in state)
        if (m.medicineId == medicineId)
          updated = m.copyWith(
            prescribedDose: prescribedDose,
            frequency: frequency,
            usualTime: usualTime,
            foodInstruction: foodInstruction,
            clearSchedule: true,
          )
        else
          m,
    ];
    if (updated != null) {
      unawaited(_persistSave(updated));
    }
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

// ── Allergy list ──────────────────────────────────────────────────────────────

/// Holds the user's declared allergies and persists changes when
/// [localMedicineStoreProvider] is configured.
class AllergyListNotifier extends StateNotifier<List<UserAllergy>> {
  AllergyListNotifier({
    LocalMedicineStore? store,
    List<UserAllergy> initialItems = const [],
  })  : _store = store,
        super(initialItems);

  final LocalMedicineStore? _store;
  int _tempIdCounter = -1;

  Future<void> addOrUpdate(UserAllergy allergy) async {
    final cleanName = allergy.allergen.trim();
    if (cleanName.isEmpty) return;

    final store = _store;
    if (store != null) {
      try {
        final saved = await store.saveAllergy(allergy);
        if (allergy.id != null) {
          state = [
            for (final item in state)
              if (item.id == saved.id) saved else item,
          ];
        } else {
          state = [...state, saved];
        }
        return;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('Failed to persist allergy $cleanName: $e');
        }
      }
    }

    if (allergy.id != null) {
      state = [
        for (final item in state)
          if (item.id == allergy.id) allergy else item,
      ];
    } else {
      final assigned = UserAllergy(
        id: _tempIdCounter--,
        allergen: cleanName,
        reaction: allergy.reaction?.trim(),
        severity: allergy.severity?.trim(),
        createdAt: allergy.createdAt,
      );
      state = [...state, assigned];
    }
  }

  Future<void> remove(int id) async {
    state = state.where((a) => a.id != id).toList();
    final store = _store;
    if (store == null || id < 0) return;
    try {
      await store.deleteAllergy(id);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Failed to delete allergy $id: $e');
      }
    }
  }
}

final allergyListProvider =
    StateNotifierProvider<AllergyListNotifier, List<UserAllergy>>(
  (ref) => AllergyListNotifier(
    store: ref.watch(localMedicineStoreProvider),
    initialItems: ref.watch(initialAllergiesProvider),
  ),
);
