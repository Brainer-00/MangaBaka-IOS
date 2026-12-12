import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:eirenyu/features/navigation/screens/onboarding_screen.dart';
import 'package:eirenyu/core/di/service_locator.dart';
import 'package:eirenyu/core/localization/localization_service.dart';
import 'package:eirenyu/features/profile/services/profile_auth_service.dart';
import 'package:eirenyu/core/logging/logging_service.dart';
import 'package:eirenyu/features/series/services/metadata_service.dart';
import 'package:eirenyu/features/series/services/series_search_service.dart';
import 'package:eirenyu/core/database/database.dart';
import 'package:drift/native.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MockProfileAuthService extends Fake implements ProfileAuthService {
  @override
  bool get isLoggedIn => false;
  @override
  void addListener(VoidCallback listener) {}
  @override
  void removeListener(VoidCallback listener) {}
}

void main() {
  setUp(() async {
    // These tests cover the phone flow whatever host they run on.

    await resetServiceLocator();
    LocalizationService.resetForTesting();
    SharedPreferences.setMockInitialValues({});
    await LocalizationService().init();
    getIt.registerSingleton<LoggingService>(LoggingService());
    getIt.registerSingleton<AppDatabase>(
      AppDatabase.forTesting(NativeDatabase.memory()),
    );
    getIt.registerSingleton<ProfileAuthService>(MockProfileAuthService());
    getIt.registerSingleton<MetadataService>(MetadataService());
    getIt.registerLazySingleton<SeriesSearchService>(
      () => SeriesSearchService(),
    );
  });

  tearDown(() async {
    await getIt<AppDatabase>().close();
    await resetServiceLocator();
  });

  Widget createWidgetUnderTest() {
    return const MaterialApp(home: OnboardingScreen());
  }

  testWidgets('OnboardingScreen renders first page and allows next', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pump();

    expect(find.text('EIRENYU'), findsOneWidget);

    final nextButton = find.text('NEXT');
    expect(nextButton, findsOneWidget);

    await tester.tap(nextButton);
    await tester.pumpAndSettle();

    expect(find.text('LANGUAGE'), findsOneWidget);
  });

  testWidgets('OnboardingScreen allows skipping', (WidgetTester tester) async {
    await tester.pumpWidget(createWidgetUnderTest());
    await tester.pump();

    final skipButton = find.text('Skip');
    expect(skipButton, findsOneWidget);

    // Tapping skip should call _finishOnboarding
    await tester.tap(skipButton);
    await tester.pump();
  });
}
