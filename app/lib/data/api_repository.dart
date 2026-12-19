import 'dart:convert';
import 'package:http/http.dart' as http;
import '../domain/check_result.dart';
import '../domain/medicine_search_result.dart';
import '../domain/my_medicine.dart';
import '../domain/user_allergy.dart';
import 'medicine_repository.dart';

/// Exception thrown when the PillSafe backend API returns an error or times out.
class ApiRepositoryException implements Exception {
  const ApiRepositoryException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      statusCode != null ? 'ApiRepositoryException($statusCode): $message' : message;
}

/// Phase 5 HTTP implementation of [MedicineRepository] backed by FastAPI.
class ApiMedicineRepository implements MedicineRepository {
  ApiMedicineRepository({
    required this.baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 25),
  }) : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;
  final Duration timeout;

  String get _normalizedBaseUrl =>
      baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;

  @override
  Future<List<MedicineSearchResult>> search(
    String query, {
    int limit = 5,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final uri = Uri.parse('$_normalizedBaseUrl/api/v1/medicines/search').replace(
      queryParameters: {
        'q': trimmed,
        'limit': '$limit',
      },
    );

    final http.Response response;
    try {
      response = await _client.get(uri).timeout(timeout);
    } catch (e) {
      throw ApiRepositoryException('Network request failed: $e');
    }

    if (response.statusCode != 200) {
      throw ApiRepositoryException(
        'Medicine search failed',
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final rawResults = decoded['results'] as List<dynamic>? ?? const [];
    return rawResults
        .map((item) => MedicineSearchResult.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<CheckResult> check(
    List<int> medicineIds, {
    List<UserAllergy> allergies = const [],
    List<MyMedicine> medicineDetails = const [],
  }) async {
    if (medicineIds.isEmpty) {
      throw const ApiRepositoryException('At least one medicine ID is required.');
    }

    final uri = Uri.parse('$_normalizedBaseUrl/api/v1/check');
    final payload = <String, dynamic>{
      'medicine_ids': medicineIds,
      if (allergies.isNotEmpty)
        'allergies': allergies.map((a) => a.toApiJson()).toList(),
      if (medicineDetails.isNotEmpty)
        'medicine_details':
            medicineDetails.map((m) => m.toDetailJson()).toList(),
    };
    final http.Response response;
    try {
      response = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(timeout);
    } catch (e) {
      throw ApiRepositoryException('Network request failed: $e');
    }

    if (response.statusCode != 200) {
      throw ApiRepositoryException(
        'Interaction check failed',
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return CheckResult.fromJson(decoded);
  }
}