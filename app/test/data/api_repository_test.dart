import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pillsafe/data/api_repository.dart';
import 'package:pillsafe/domain/check_result.dart';

void main() {
  group('ApiMedicineRepository.search', () {
    test('returns empty list for blank query without calling HTTP', () async {
      var called = false;
      final client = MockClient((_) async {
        called = true;
        return http.Response('{}', 200);
      });
      final repo = ApiMedicineRepository(
        baseUrl: 'http://localhost:8000',
        client: client,
      );

      final results = await repo.search('   ');
      expect(results, isEmpty);
      expect(called, isFalse);
    });

    test('parses backend search JSON into MedicineSearchResult list', () async {
      late Uri capturedUri;
      final client = MockClient((request) async {
        capturedUri = request.url;
        return http.Response(
          jsonEncode({
            'query': 'crocin',
            'results': [
              {
                'medicine_id': 101,
                'brand_name': 'Crocin 500',
                'salts': [
                  {'id': 7, 'name': 'paracetamol', 'strength_text': '500 mg'}
                ],
                'match_score': 0.94,
              }
            ],
          }),
          200,
        );
      });
      final repo = ApiMedicineRepository(
        baseUrl: 'http://localhost:8000/',
        client: client,
      );

      final results = await repo.search('crocin', limit: 5);
      expect(capturedUri.path, '/api/v1/medicines/search');
      expect(capturedUri.queryParameters['q'], 'crocin');
      expect(capturedUri.queryParameters['limit'], '5');
      expect(results.length, 1);
      expect(results.first.medicineId, 101);
      expect(results.first.brandName, 'Crocin 500');
      expect(results.first.salts.first.id, 7);
      expect(results.first.salts.first.name, 'paracetamol');
      expect(results.first.salts.first.strengthText, '500 mg');
      expect(results.first.matchScore, 0.94);
    });

    test('throws ApiRepositoryException on HTTP 503', () async {
      final client = MockClient((_) async => http.Response('unavailable', 503));
      final repo = ApiMedicineRepository(
        baseUrl: 'http://localhost:8000',
        client: client,
      );

      await expectLater(
        () => repo.search('crocin'),
        throwsA(isA<ApiRepositoryException>().having((e) => e.statusCode, 'statusCode', 503)),
      );
    });

    test('throws ApiRepositoryException on timeout', () async {
      final client = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.Response('{}', 200);
      });
      final repo = ApiMedicineRepository(
        baseUrl: 'http://localhost:8000',
        client: client,
        timeout: const Duration(milliseconds: 10),
      );

      await expectLater(
        () => repo.search('crocin'),
        throwsA(isA<ApiRepositoryException>()),
      );
    });
  });

  group('ApiMedicineRepository.check', () {
    test('posts medicine_ids and applies CheckResult safety guards', () async {
      late Map<String, dynamic> sentBody;
      final client = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/check');
        sentBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            // Even if a buggy server sent green with unchecked, CheckResult.fromJson upgrades to grey.
            'overall': 'green',
            'summary': 'One or more medicines could not be checked.',
            'duplicates': [],
            'interactions': [],
            'unchecked': [
              {'medicine_id': 999, 'reason': 'No verified interaction dataset configured'}
            ],
            'data_version': 'catalog-unseeded',
            'disclaimer': 'Please confirm with your doctor or pharmacist.',
          }),
          200,
        );
      });
      final repo = ApiMedicineRepository(
        baseUrl: 'http://localhost:8000',
        client: client,
      );

      final result = await repo.check([101, 999]);
      expect(sentBody['medicine_ids'], [101, 999]);
      expect(result.overall, OverallStatus.grey);
      expect(result.unchecked.length, 1);
      expect(result.dataVersion, 'catalog-unseeded');
    });

    test('throws ApiRepositoryException on non-200 check response', () async {
      final client = MockClient((_) async => http.Response('error', 500));
      final repo = ApiMedicineRepository(
        baseUrl: 'http://localhost:8000',
        client: client,
      );

      await expectLater(
        () => repo.check([101]),
        throwsA(isA<ApiRepositoryException>().having((e) => e.statusCode, 'statusCode', 500)),
      );
    });
  });
}
