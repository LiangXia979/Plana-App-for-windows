import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/auth/auth_mode.dart';
import 'package:plana_app/core/auth/bot_session_store.dart';
import 'package:plana_app/core/auth/extended_access.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/profile/about_page.dart';

import 'support/pump_until.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'fresh Windows profile, legacy membership, and explicit hide survive restart',
    () async {
      final prefs = AppStores.ephemeral().prefs;
      final stored = <String, String>{};
      Future<bool> resolve() => loadWindowsExtendedAccess(
        prefs,
        readCredential: (key) async => stored[key],
      );
      expect(await resolve(), isFalse);
      stored[storedAuthModeKey] = 'token';
      stored[storedBotSessionKey] = 'invalid';
      expect(await resolve(), isFalse);
      stored[storedBotSessionKey] = jsonEncode({
        'sessionId': 'test-session',
        'expiresAtMs': 1,
      });
      expect(await resolve(), isTrue);
      stored.clear();
      expect(await resolve(), isTrue);
      await prefs.write(key: extendedAccessKey, value: '0');
      stored[storedAuthModeKey] = 'bot';
      expect(await resolve(), isFalse);
      final legacy = AppStores.ephemeral().prefs;
      expect(
        await loadWindowsExtendedAccess(
          legacy,
          readCredential: (key) async => stored[key],
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'the About gesture persists visibility and preserves the stored session',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final stores = AppStores.ephemeral();
      final container = ProviderContainer(
        overrides: [appStoresProvider.overrideWithValue(stores)],
      );
      final session = jsonEncode({'sessionId': 'fixture', 'expiresAtMs': 1});
      FlutterSecureStorage.setMockInitialValues({
        storedAuthModeKey: 'bot',
        storedBotSessionKey: session,
      });
      try {
        expect(container.read(extendedAccessProvider), isFalse);
        expect(await container.read(botSessionProvider.future), isNull);
        expect(await container.read(authModeProvider.future), AuthMode.token);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AboutPage()),
          ),
        );
        final version = find.byKey(const ValueKey('about-version'));
        for (var i = 0; i < 6; i++) {
          await tester.tap(version);
        }
        await tester.pump(const Duration(seconds: 2));
        await tester.tap(version);
        expect(container.read(extendedAccessProvider), isFalse);
        for (var i = 0; i < 6; i++) {
          await tester.tap(version);
        }
        await tester.pump();
        expect(container.read(extendedAccessProvider), isTrue);
        expect(stores.prefs.get(extendedAccessKey), '1');
        expect(
          (await container.read(botSessionProvider.future))?.expired,
          isTrue,
        );
        await pumpUntilComplete(
          tester,
          container.read(extendedAccessProvider.notifier).setEnabled(false),
        );
        expect(await container.read(botSessionProvider.future), isNull);
        await container.read(authModeProvider.notifier).set(AuthMode.bot);
        expect(await container.read(authModeProvider.future), AuthMode.token);
        expect(
          await const FlutterSecureStorage().read(key: storedBotSessionKey),
          session,
        );
        expect(stores.prefs.get(extendedAccessKey), '0');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      } finally {
        container.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
