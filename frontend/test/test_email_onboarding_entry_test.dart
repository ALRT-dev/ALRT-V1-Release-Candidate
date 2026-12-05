import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hazard_app/features/auth/providers/auth_provider.dart';
import 'package:hazard_app/features/auth/utils/test_email_auth.dart';
import 'package:hazard_app/features/auth/views/screens/auth_screen.dart';
import 'package:hazard_app/features/auth/views/screens/email_auth_screen.dart';
import 'package:hazard_app/others/app_router.dart';

class RecordingAuth extends AuthProvider {
  final registrations = <(String, String)>[];

  @override
  Future<void> registerWithEmail({
    required String email,
    required String password,
  }) async {
    registrations.add((email, password));
  }
}

void main() {
  setUpAll(() async {
    final sdk =
        Platform.environment['FLUTTER_ROOT'] ??
        File(
          Platform.resolvedExecutable,
        ).parent.parent.parent.parent.parent.path;
    final loader = FontLoader('Roboto');
    loader.addFont(
      File(
        '$sdk/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
      ).readAsBytes().then(ByteData.sublistView),
    );
    await loader.load();
  });

  test('only the dev flavor can expose TEST email authentication', () {
    expect(testEmailAuthEnabledForFlavor('dev'), isTrue);
    for (final flavor in [null, '', 'prod', 'production', 'debug', 'test']) {
      expect(testEmailAuthEnabledForFlavor(flavor), isFalse);
    }
  });

  Future<(GoRouter, RecordingAuth)> openAuth(
    WidgetTester tester, {
    required bool dev,
    String location = AuthScreen.route,
  }) async {
    final auth = RecordingAuth();
    GoRouter? router;
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          providerOfTestEmailAuthEnabled.overrideWithValue(dev),
          providerOfAuth.overrideWith(() => auth),
        ],
        child: Consumer(
          builder: (context, ref, child) {
            router ??= AppRouter.buildRouter(ref)..go(location);
            return ScreenUtilInit(
              designSize: const Size(375, 812),
              builder: (_, __) => MaterialApp.router(routerConfig: router),
            );
          },
        ),
      ),
    );
    addTearDown(() => router?.dispose());
    await tester.pumpAndSettle();
    return (router!, auth);
  }

  testWidgets('production hides test entry and rejects its direct route', (
    tester,
  ) async {
    final (router, auth) = await openAuth(
      tester,
      dev: false,
      location: EmailAuthScreen.route,
    );
    expect(router.routeInformationProvider.value.uri.path, AuthScreen.route);
    expect(find.text('TEST ONLY: Create a test account'), findsNothing);
    expect(find.byType(EmailAuthScreen), findsNothing);
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('ALRT never creates or stores a password'),
      findsOneWidget,
    );
    expect(find.text('TEST ONLY: Create a test account'), findsNothing);
    expect(auth.registrations, isEmpty);
  });

  testWidgets('TEST entry opens real registration and Back returns to auth', (
    tester,
  ) async {
    final (router, auth) = await openAuth(tester, dev: true);
    final entry = find.text('TEST ONLY: Create a test account');
    expect(entry, findsOneWidget);
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(EmailAuthScreen), findsOneWidget);
    expect(find.text('TEST ONLY'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    expect(find.textContaining('@email.test'), findsOneWidget);
    expect(auth.registrations, isEmpty);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, AuthScreen.route);
  });

  testWidgets('TEST registration validates then calls the existing auth flow', (
    tester,
  ) async {
    final (_, auth) = await openAuth(
      tester,
      dev: true,
      location: EmailAuthScreen.route,
    );
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'new@example.test',
    );
    await tester.enterText(find.byType(TextFormField).at(1), 'short');
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(find.text('Use at least 6 characters'), findsOneWidget);
    expect(auth.registrations, isEmpty);
    await tester.enterText(find.byType(TextFormField).at(1), 'fresh-test-pass');
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();
    expect(auth.registrations, [('new@example.test', 'fresh-test-pass')]);
    expect(tester.takeException(), isNull);
  });
}
