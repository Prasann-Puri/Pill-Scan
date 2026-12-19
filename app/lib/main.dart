import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/strings.dart';
import 'core/theme.dart';
import 'data/local_medicine_store.dart';
import 'domain/my_medicine.dart';
import 'domain/user_allergy.dart';
import 'features/home/home_screen.dart';
import 'providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LocalMedicineStore? store;
  List<MyMedicine> initialMedicines = const [];
  List<UserAllergy> initialAllergies = const [];

  try {
    store = await SqliteMedicineStore.open();
    initialMedicines = await store.loadAll();
    initialAllergies = await store.loadAllergies();
  } catch (e) {
    if (kDebugMode) {
      debugPrint('Failed to initialize local SQLite store: $e');
    }
  }

  runApp(
    ProviderScope(
      overrides: [
        if (store != null) localMedicineStoreProvider.overrideWithValue(store),
        initialMedicinesProvider.overrideWithValue(initialMedicines),
        initialAllergiesProvider.overrideWithValue(initialAllergies),
      ],
      child: const PillSafeApp(),
    ),
  );
}

class PillSafeApp extends StatelessWidget {
  const PillSafeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: Strings.appName,
      theme: AppTheme.light,
      debugShowCheckedModeBanner: false,
      home: const HomeScreen(),
    );
  }
}
