import '../domain/check_result.dart';
import '../domain/medicine_search_result.dart';
import '../domain/my_medicine.dart';
import '../domain/user_allergy.dart';

/// Repository contract implemented by MockMedicineRepository (Phase 3)
/// and ApiMedicineRepository (Phase 5).
///
/// UI screens depend only on this interface — never on HTTP or mock data.
abstract class MedicineRepository {
  Future<List<MedicineSearchResult>> search(String query, {int limit = 5});
  Future<CheckResult> check(
    List<int> medicineIds, {
    List<UserAllergy> allergies = const [],
    List<MyMedicine> medicineDetails = const [],
  });
}
