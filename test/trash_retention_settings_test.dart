import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/ui_prefs.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/profile/gallery_save_page.dart';
import 'package:plana_app/l10n/l10n.dart';

void main() {
  for (final locale in ['zh', 'en', 'ja']) {
    testWidgets(
      'trash button opens above the row and persists the choice ($locale)',
      (tester) async {
        final stores = AppStores.ephemeral();
        final c = ProviderContainer(
          overrides: [
            appStoresProvider.overrideWithValue(stores),
            desktopModeProvider.overrideWithValue(true),
          ],
        );
        addTearDown(c.dispose);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(locale == 'ja' ? 510 : 1200, 1100);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              locale: Locale(locale),
              theme: AppTheme.light(),
              supportedLocales: kSupportedLocales,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              home: const GallerySavePage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byKey(const ValueKey('gallery-trash-retention'));
        // Leave room above the button for the drop-up to open.
        await Scrollable.ensureVisible(tester.element(button), alignment: .65);
        await tester.pumpAndSettle();
        final r = tester.getRect(button);
        expect(r.width, lessThanOrEqualTo(180));
        final label = find.text(tester.element(button).l10n.trashRetention);
        expect(tester.getRect(label).right, lessThan(r.left));
        expect(c.read(uiPrefsProvider).galleryTrashKeepDays, 30);
        await tester.tap(button);
        await tester.pumpAndSettle();
        final target = find.byKey(
          const ValueKey('gallery-trash-retention-option-7'),
        );
        expect(tester.getRect(target).bottom, lessThanOrEqualTo(r.top));
        expect(tester.getRect(target).left, closeTo(r.left, 3));
        await tester.tap(target);
        await tester.pumpAndSettle();
        expect(c.read(uiPrefsProvider).galleryTrashKeepDays, 7);
        await tester.tap(button);
        await tester.pumpAndSettle();
        final never = find.byKey(
          const ValueKey('gallery-trash-retention-option-0'),
        );
        await tester.ensureVisible(never);
        await tester.pumpAndSettle();
        await tester.tap(never);
        await tester.pumpAndSettle();
        expect(c.read(uiPrefsProvider).galleryTrashKeepDays, 0);
        await tester.pumpWidget(const SizedBox.shrink());
        stores.flushNow();
        await tester.pump(const Duration(seconds: 2));
      },
    );
  }
}
