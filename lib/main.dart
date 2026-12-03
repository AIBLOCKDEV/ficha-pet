import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:ficha_pet/firebase_options.dart';
import 'package:ficha_pet/providers/auth_provider.dart';
import 'package:ficha_pet/providers/pet_provider.dart';
import 'package:ficha_pet/screens/auth_screen.dart';
import 'package:ficha_pet/screens/dashboard_screen.dart';
import 'package:ficha_pet/services/api_service.dart';
import 'package:ficha_pet/services/firebase_api_service.dart';
import 'package:ficha_pet/services/telemetry_service.dart';
import 'package:ficha_pet/utils/app_config.dart';
import 'package:ficha_pet/utils/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('es');

  ApiService? apiService;
  if (AppConfig.useFirebase) {
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      apiService = FirebaseApiService();
    } catch (e) {
      debugPrint('Firebase initialization error: $e');
    }
  }
  apiService ??= ApiService();

  TelemetryService.installGlobalErrorHandlers(
    service: TelemetryService(apiService: apiService),
  );
  runApp(MyApp(apiService: apiService));
}

class MyApp extends StatelessWidget {
  final ApiService? apiService;

  const MyApp({super.key, this.apiService});

  @override
  Widget build(BuildContext context) {
    final resolvedApi = apiService ?? ApiService();
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AuthProvider>(
          create: (_) => AuthProvider(apiService: resolvedApi)..initialize(),
        ),
        ChangeNotifierProxyProvider<AuthProvider, PetProvider>(
          create: (_) => PetProvider(apiService: resolvedApi),
          update: (_, auth, petProvider) {
            final provider = petProvider ?? PetProvider(apiService: resolvedApi);
            provider.setOnUnauthorized(auth.markNeedsReauth);
            auth.setOnAccountDeleted(provider.deleteAllDataForUser);

            final nextUser = auth.currentUser;
            final shouldSyncUser = provider.activeUserId != (nextUser?.id ?? '') ||
                provider.isActiveUserVet != (nextUser?.isVet ?? false) ||
                provider.advanceDays != (nextUser?.advanceDays ?? 14) ||
                provider.pushEnabled != (nextUser?.pushEnabled ?? true);

            if (shouldSyncUser) {
              scheduleMicrotask(() => provider.setActiveUser(nextUser));
            }
            return provider;
          },
        ),
      ],
      child: Consumer<AuthProvider>(
        builder: (context, auth, _) {
          return MaterialApp(
            title: 'Ficha Pet',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.buildTheme(
              seedIndex: auth.themeSeedIndex,
              brightness: Brightness.light,
            ),
            darkTheme: AppTheme.buildTheme(
              seedIndex: auth.themeSeedIndex,
              brightness: Brightness.dark,
            ),
            themeMode: auth.themeMode,
            locale: const Locale('es'),
            supportedLocales: const [Locale('es'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: !auth.isInitialized
                ? const Scaffold(
                    body: Center(child: CircularProgressIndicator()),
                  )
                : auth.isAuthenticated
                    ? const DashboardScreen()
                    : const AuthScreen(),
          );
        },
      ),
    );
  }
}
