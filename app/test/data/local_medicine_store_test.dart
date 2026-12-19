import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pillsafe/data/local_medicine_store.dart';
import 'package:pillsafe/domain/my_medicine.dart';
import 'package:pillsafe/domain/salt.dart';
import 'package:pillsafe/domain/user_allergy.dart';
import 'package:pillsafe/providers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  test('SqliteMedicineStore persists medicines across reopen and deletes cleanly', () async {
    final tempDir = await Directory.systemTemp.createTemp('pillsafe_store_test_');
    final dbPath = p.join(tempDir.path, 'test_local.db');

    try {
      final store1 = await SqliteMedicineStore.open(
        factory: databaseFactoryFfi,
        dbPath: dbPath,
      );
      expect(await store1.loadAll(), isEmpty);

      final crocin = MyMedicine(
        medicineId: 101,
        brandName: 'Crocin 500',
        salts: const [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
        confirmedAt: DateTime.utc(2026, 12, 6, 10, 0),
        batchNumber: 'AB1234',
        expiryDateText: '05/2024',
        expiryDate: DateTime(2024, 5, 31),
      );
      final unknown = MyMedicine(
        medicineId: 999,
        brandName: 'Unknown Strip',
        salts: const [],
        confirmedAt: DateTime.utc(2026, 12, 6, 10, 5),
      );

      await store1.save(crocin);
      await store1.save(unknown);
      await store1.close();

      // Reopen the same database file to verify persistence.
      final store2 = await SqliteMedicineStore.open(
        factory: databaseFactoryFfi,
        dbPath: dbPath,
      );
      final loaded = await store2.loadAll();
      expect(loaded.length, 2);
      expect(loaded[0].medicineId, 101);
      expect(loaded[0].brandName, 'Crocin 500');
      expect(loaded[0].salts.single.name, 'paracetamol');
      expect(loaded[0].salts.single.strengthText, '500 mg');
      expect(loaded[0].batchNumber, 'AB1234');
      expect(loaded[0].expiryDateText, '05/2024');
      expect(loaded[0].isExpired(now: DateTime(2026, 12, 9)), isTrue);
      expect(loaded[1].medicineId, 999);
      expect(loaded[1].salts, isEmpty);

      await store2.delete(101);
      final afterDelete = await store2.loadAll();
      expect(afterDelete.length, 1);
      expect(afterDelete.single.medicineId, 999);
      await store2.close();
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('MedicineListNotifier hydrates from initialMedicinesProvider and persists add/remove', () async {
    final tempDir = await Directory.systemTemp.createTemp('pillsafe_notifier_test_');
    final dbPath = p.join(tempDir.path, 'notifier_local.db');

    try {
      final store = await SqliteMedicineStore.open(
        factory: databaseFactoryFfi,
        dbPath: dbPath,
      );
      final initial = MyMedicine(
        medicineId: 101,
        brandName: 'Crocin 500',
        salts: const [Salt(id: 7, name: 'paracetamol', strengthText: '500 mg')],
        confirmedAt: DateTime.utc(2026, 12, 6, 9, 0),
      );
      await store.save(initial);

      final container = ProviderContainer(
        overrides: [
          localMedicineStoreProvider.overrideWithValue(store),
          initialMedicinesProvider.overrideWithValue(await store.loadAll()),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(medicineListProvider).length, 1);

      final added = MyMedicine(
        medicineId: 205,
        brandName: 'Dolo 650',
        salts: const [Salt(id: 7, name: 'paracetamol', strengthText: '650 mg')],
        confirmedAt: DateTime.utc(2026, 12, 6, 9, 5),
      );
      container.read(medicineListProvider.notifier).add(added);
      // Duplicate add is ignored.
      container.read(medicineListProvider.notifier).add(added);
      expect(container.read(medicineListProvider).length, 2);

      // Allow background persist future to finish.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await store.loadAll()).length, 2);

      container.read(medicineListProvider.notifier).remove(101);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final remaining = await store.loadAll();
      expect(remaining.length, 1);
      expect(remaining.single.medicineId, 205);

      await store.close();
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('SqliteMedicineStore upgrades v2 database to v3 and persists allergies and schedule details', () async {
    final tempDir = await Directory.systemTemp.createTemp('pillsafe_v2_upgrade_');
    final dbPath = p.join(tempDir.path, 'legacy_v2.db');

    try {
      // Create a v2 schema database manually.
      final legacyDb = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE my_medicines (
                medicine_id INTEGER PRIMARY KEY,
                brand_name TEXT NOT NULL,
                salts_json TEXT NOT NULL,
                confirmed_at TEXT NOT NULL,
                batch_number TEXT,
                expiry_date_text TEXT,
                expiry_date_iso TEXT
              )
            ''');
            await db.insert('my_medicines', {
              'medicine_id': 101,
              'brand_name': 'Crocin 500',
              'salts_json': '[{"id":7,"name":"paracetamol","strength_text":"500 mg"}]',
              'confirmed_at': '2026-12-06T09:00:00.000Z',
            });
          },
        ),
      );
      await legacyDb.close();

      // Reopen via SqliteMedicineStore (upgrades to v3).
      final store = await SqliteMedicineStore.open(
        factory: databaseFactoryFfi,
        dbPath: dbPath,
      );
      final meds = await store.loadAll();
      expect(meds.single.medicineId, 101);
      expect(meds.single.prescribedDose, isNull);

      await store.save(meds.single.copyWith(
        prescribedDose: '1 tablet',
        frequency: 'Twice daily',
        usualTime: '08:00, 20:00',
        foodInstruction: 'after_food',
      ));
      final updatedMeds = await store.loadAll();
      expect(updatedMeds.single.prescribedDose, '1 tablet');
      expect(updatedMeds.single.foodInstruction, 'after_food');

      final savedAllergy = await store.saveAllergy(
        UserAllergy(
          allergen: 'Penicillin',
          reaction: 'Rash',
          createdAt: DateTime.utc(2026, 12, 10),
        ),
      );
      expect(savedAllergy.id, isNotNull);
      final allergies = await store.loadAllergies();
      expect(allergies.single.allergen, 'Penicillin');

      await store.deleteAllergy(savedAllergy.id!);
      expect(await store.loadAllergies(), isEmpty);
      await store.close();
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });
}
