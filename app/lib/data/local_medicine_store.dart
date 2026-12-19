import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../domain/my_medicine.dart';
import '../domain/salt.dart';
import '../domain/user_allergy.dart';

/// Persistence contract for the user's confirmed medicine and allergy lists.
abstract class LocalMedicineStore {
  Future<List<MyMedicine>> loadAll();
  Future<void> save(MyMedicine medicine);
  Future<void> delete(int medicineId);
  Future<List<UserAllergy>> loadAllergies();
  Future<UserAllergy> saveAllergy(UserAllergy allergy);
  Future<void> deleteAllergy(int id);
  Future<void> close();
}

/// On-device SQLite implementation of [LocalMedicineStore].
class SqliteMedicineStore implements LocalMedicineStore {
  SqliteMedicineStore._(this._db);

  final Database _db;

  static const String _tableName = 'my_medicines';
  static const String _allergiesTable = 'user_allergies';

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
        version: 3,
        onCreate: (database, version) async {
          await database.execute('''
            CREATE TABLE IF NOT EXISTS $_tableName (
              medicine_id INTEGER PRIMARY KEY,
              brand_name TEXT NOT NULL,
              salts_json TEXT NOT NULL,
              confirmed_at TEXT NOT NULL,
              batch_number TEXT,
              expiry_date_text TEXT,
              expiry_date_iso TEXT,
              prescribed_dose TEXT,
              frequency TEXT,
              usual_time TEXT,
              food_instruction TEXT
            )
          ''');
          await _createAllergiesTable(database);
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
          if (oldVersion < 3) {
            await database.execute(
              'ALTER TABLE $_tableName ADD COLUMN prescribed_dose TEXT',
            );
            await database.execute(
              'ALTER TABLE $_tableName ADD COLUMN frequency TEXT',
            );
            await database.execute(
              'ALTER TABLE $_tableName ADD COLUMN usual_time TEXT',
            );
            await database.execute(
              'ALTER TABLE $_tableName ADD COLUMN food_instruction TEXT',
            );
            await _createAllergiesTable(database);
          }
        },
      ),
    );
    return SqliteMedicineStore._(db);
  }

  static Future<void> _createAllergiesTable(Database database) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS $_allergiesTable (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        allergen TEXT NOT NULL,
        reaction TEXT,
        severity TEXT,
        created_at TEXT NOT NULL
      )
    ''');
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
        'prescribed_dose': medicine.prescribedDose,
        'frequency': medicine.frequency,
        'usual_time': medicine.usualTime,
        'food_instruction': medicine.foodInstruction,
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
  Future<List<UserAllergy>> loadAllergies() async {
    final rows = await _db.query(
      _allergiesTable,
      orderBy: 'created_at ASC',
    );
    return rows.map(_rowToAllergy).toList();
  }

  @override
  Future<UserAllergy> saveAllergy(UserAllergy allergy) async {
    final cleanAllergen = allergy.allergen.trim();
    if (cleanAllergen.isEmpty) {
      throw ArgumentError('Allergen name must not be empty.');
    }
    if (allergy.id != null) {
      await _db.update(
        _allergiesTable,
        {
          'allergen': cleanAllergen,
          'reaction': allergy.reaction?.trim(),
          'severity': allergy.severity?.trim(),
        },
        where: 'id = ?',
        whereArgs: [allergy.id],
      );
      return UserAllergy(
        id: allergy.id,
        allergen: cleanAllergen,
        reaction: allergy.reaction?.trim(),
        severity: allergy.severity?.trim(),
        createdAt: allergy.createdAt,
      );
    }
    final newId = await _db.insert(
      _allergiesTable,
      {
        'allergen': cleanAllergen,
        'reaction': allergy.reaction?.trim(),
        'severity': allergy.severity?.trim(),
        'created_at': allergy.createdAt.toIso8601String(),
      },
    );
    return UserAllergy(
      id: newId,
      allergen: cleanAllergen,
      reaction: allergy.reaction?.trim(),
      severity: allergy.severity?.trim(),
      createdAt: allergy.createdAt,
    );
  }

  @override
  Future<void> deleteAllergy(int id) async {
    await _db.delete(
      _allergiesTable,
      where: 'id = ?',
      whereArgs: [id],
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
      prescribedDose: row['prescribed_dose'] as String?,
      frequency: row['frequency'] as String?,
      usualTime: row['usual_time'] as String?,
      foodInstruction: row['food_instruction'] as String?,
    );
  }

  static UserAllergy _rowToAllergy(Map<String, Object?> row) {
    return UserAllergy(
      id: row['id'] as int?,
      allergen: row['allergen'] as String,
      reaction: row['reaction'] as String?,
      severity: row['severity'] as String?,
      createdAt: DateTime.parse(row['created_at'] as String),
    );
  }
}
