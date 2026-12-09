import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../domain/my_medicine.dart';
import '../domain/salt.dart';

/// Persistence contract for the user's confirmed medicine list.
abstract class LocalMedicineStore {
  Future<List<MyMedicine>> loadAll();
  Future<void> save(MyMedicine medicine);
  Future<void> delete(int medicineId);
  Future<void> close();
}

/// On-device SQLite implementation of [LocalMedicineStore].
class SqliteMedicineStore implements LocalMedicineStore {
  SqliteMedicineStore._(this._db);

  final Database _db;

  static const String _tableName = 'my_medicines';

  /// Opens (and initializes if needed) the on-device `pillsafe_local.db`.
  static Future<SqliteMedicineStore> open({
    DatabaseFactory? factory,
    String? dbPath,
  }) async {
    final dbFactory = factory ?? databaseFactory;
    final resolvedPath =
        dbPath ?? p.join(await dbFactory.getDatabasesPath(), 'pillsafe_local.db');

    final db = await dbFactory.openDatabase(
      resolvedPath,
      options: OpenDatabaseOptions(
        version: 2,
        onCreate: (database, version) async {
          await database.execute('''
            CREATE TABLE IF NOT EXISTS $_tableName (
              medicine_id INTEGER PRIMARY KEY,
              brand_name TEXT NOT NULL,
              salts_json TEXT NOT NULL,
              confirmed_at TEXT NOT NULL,
              batch_number TEXT,
              expiry_date_text TEXT,
              expiry_date_iso TEXT
            )
          ''');
        },
        onUpgrade: (database, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await database.execute(
              'ALTER TABLE $_tableName ADD COLUMN batch_number TEXT',
            );
            await database.execute(
              'ALTER TABLE $_tableName ADD COLUMN expiry_date_text TEXT',
            );
            await database.execute(
              'ALTER TABLE $_tableName ADD COLUMN expiry_date_iso TEXT',
            );
          }
        },
      ),
    );
    return SqliteMedicineStore._(db);
  }

  @override
  Future<List<MyMedicine>> loadAll() async {
    final rows = await _db.query(
      _tableName,
      orderBy: 'confirmed_at ASC',
    );
    return rows.map(_rowToMedicine).toList();
  }

  @override
  Future<void> save(MyMedicine medicine) async {
    await _db.insert(
      _tableName,
      {
        'medicine_id': medicine.medicineId,
        'brand_name': medicine.brandName,
        'salts_json': jsonEncode(medicine.salts.map((s) => s.toJson()).toList()),
        'confirmed_at': medicine.confirmedAt.toIso8601String(),
        'batch_number': medicine.batchNumber,
        'expiry_date_text': medicine.expiryDateText,
        'expiry_date_iso': medicine.expiryDate?.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> delete(int medicineId) async {
    await _db.delete(
      _tableName,
      where: 'medicine_id = ?',
      whereArgs: [medicineId],
    );
  }

  @override
  Future<void> close() => _db.close();

  static MyMedicine _rowToMedicine(Map<String, Object?> row) {
    final rawSalts = jsonDecode(row['salts_json'] as String) as List<dynamic>;
    final rawExpiryIso = row['expiry_date_iso'] as String?;
    return MyMedicine(
      medicineId: row['medicine_id'] as int,
      brandName: row['brand_name'] as String,
      salts: rawSalts
          .map((item) => Salt.fromJson(item as Map<String, dynamic>))
          .toList(),
      confirmedAt: DateTime.parse(row['confirmed_at'] as String),
      batchNumber: row['batch_number'] as String?,
      expiryDateText: row['expiry_date_text'] as String?,
      expiryDate: rawExpiryIso != null ? DateTime.tryParse(rawExpiryIso) : null,
    );
  }
}
