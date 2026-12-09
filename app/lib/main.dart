import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/strings.dart';
import 'core/theme.dart';
import 'data/local_medicine_store.dart';
import 'features/home/home_screen.dart';
import 'providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await SqliteMedicineStore.open();
  final initialMedicines = await store.loadAll();

  runApp(
    ProviderScope(
      overrides: [
        localMedicineStoreProvider.overrideWithValue(store),
        initialMedicinesProvider.overrideWithValue(initialMedicines),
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
