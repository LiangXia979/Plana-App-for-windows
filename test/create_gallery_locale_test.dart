import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'support/automation_notice.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/gallery/albums/gallery_transfer_dialog.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/widgets/save_sheet.dart';
import 'package:plana_app/features/gallery/widgets/gallery_trash_content.dart';
import 'package:plana_app/features/gallery/widgets/history_image_picker.dart';
import 'package:plana_app/features/generate/widgets/advanced_sheet.dart';
import 'package:plana_app/features/generate/widgets/loop_sheet.dart';
import 'package:plana_app/features/generate/widgets/resolution_sheet.dart';
import 'package:plana_app/features/generate/widgets/char_ref_card.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/l10n/l10n.dart';

import 'support/desktop_capture.dart';
import 'support/pump_until.dart';

void main() {
  setUpAll(loadDesktopCaptureFonts);
  for (final language in ['en', 'ja']) {
    for (final narrow in [false, true]) {
      testWidgets('Create and Gallery dialogs in $language, narrow=$narrow', (
        tester,
      ) async {
        final locale = Locale(language);
        final l = lookupAppLocalizations(locale);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = narrow
            ? const Size(460, 760)
            : const Size(1180, 820);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final stores = (await tester.runAsync(storesWithAutomationNotice))!;
        final c = ProviderContainer(
          overrides: [
            appStoresProvider.overrideWithValue(stores),
            desktopModeProvider.overrideWithValue(true),
          ],
        );
        final gen = c.read(generateProvider.notifier);
        gen.setModel('NAI 5.0 Full');
        final nav = GlobalKey<NavigatorState>();
        final scale = narrow ? 1.3 : 1.0;
        final capture = GlobalKey();
        final sample = img.encodePng(img.Image(width: 8, height: 8));
        await tester.pumpWidget(
          RepaintBoundary(
            key: capture,
            child: UncontrolledProviderScope(
              container: c,
              child: MaterialApp(
                navigatorKey: nav,
                locale: locale,
                supportedLocales: kSupportedLocales,
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                theme: AppTheme.light().copyWith(
                  textTheme: AppTheme.light().textTheme.apply(
                    fontFamily: 'Microsoft YaHei',
                  ),
                ),
                builder: (context, child) {
                  syncL10nNow(context);
                  return MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: child!,
                  );
                },
                home: Scaffold(
                  body: Builder(
                    builder: (context) => Wrap(
                      children: [
                        TextButton(
                          onPressed: () =>
                              showHistoryImagePicker(context, multiple: true),
                          child: const Text('history'),
                        ),
                        TextButton(
                          onPressed: () => showGalleryTransfer(context, {
                            'sample',
                          }, copy: true),
                          child: const Text('copy-gallery'),
                        ),
                        TextButton(
                          onPressed: () => showGalleryTrash(context),
                          child: const Text('trash'),
                        ),
                        TextButton(
                          onPressed: () => showAdvancedSheet(context),
                          child: const Text('advanced'),
                        ),
                        TextButton(
                          onPressed: () => showLoopSheet(context),
                          child: const Text('loop'),
                        ),
                        TextButton(
                          onPressed: () => showResolutionSheet(context),
                          child: const Text('resolution'),
                        ),
                        TextButton(
                          onPressed: () => showSaveSheet(
                            context,
                            bytes: sample,
                            image: const ResultImage(
                              id: 'sample',
                              width: 256,
                              height: 256,
                              seed: 1,
                            ),
                          ),
                          child: const Text('save-options'),
                        ),
                        const SizedBox(width: 320, child: CharRefCard()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> open(String trigger) async {
          await tester.tap(find.text(trigger));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: trigger);
        }

        Future<void> close() async {
          nav.currentState!.pop();
          await tester.pumpAndSettle();
        }

        void visible(String text) {
          final finder = find.text(text);
          expect(finder, findsWidgets);
          final render = tester.renderObject<RenderParagraph>(finder.first);
          expect(render.didExceedMaxLines, isFalse, reason: text);
        }

        await open('history');
        visible(l.desktopChooseFromHistory);
        visible(l.galleryHistoryMulti(0, 0));
        visible(l.galleryAddImages(0));
        await close();
        await open('copy-gallery');
        visible(l.galleryCopyTo);
        visible(l.galleryCopyHint);
        if (narrow) {
          await captureDesktop(
            tester,
            capture,
            'create-gallery-copy-$language',
          );
        }
        await close();
        await open('trash');
        visible(l.galleryTrashRetention(30));
        visible(l.restoreAll);
        visible(l.emptyTrash);
        await close();
        await open('save-options');
        visible(l.saveOnce);
        visible(l.setAsDefault);
        await close();
        await open('resolution');
        visible(l.sizeNormal);
        visible(l.sizeCustom);
        await close();
        await open('advanced');
        visible(l.sectionSampling);
        await close();
        await open('loop');
        visible(l.sizeCustom);
        await tester.tap(find.text(l.sizeCustom));
        await tester.pumpAndSettle();
        visible(l.createLoopRange(kMaxCustomLoopCount));
        if (narrow) {
          await captureDesktop(
            tester,
            capture,
            'create-gallery-loop-$language',
          );
        }
        await close();

        final bytes = Uint8List(4);
        final id = gen.addCharRef(image: bytes, name: 'Sample');
        final job = InpaintJob(image: bytes, mask: bytes, strength: .5);
        // Start the mask before painting the synthetic reference thumbnail.
        gen.setInpaint(job, width: 512, height: 512);
        await tester.pumpAndSettle();
        visible(l.v5ReferenceInpaint);
        expect(find.byTooltip(l.importCharRef), findsNothing);
        expect(c.read(generateProvider).enabledCharRefs, 0);
        expect(c.read(generateProvider).usableCharRefs(), isEmpty);
        expect(gen.addCharRef(image: bytes, name: 'Blocked'), isEmpty);
        gen.clearInpaint();
        expect(c.read(generateProvider).usableCharRefs().single.id, id);
        await tester.pumpWidget(const SizedBox());
        await pumpUntilComplete(tester, stores.flushForExit());
        c.dispose();
        await tester.pump(const Duration(seconds: 5));
        await tester.runAsync(
          () => stores.prefs.supportDirectory.delete(recursive: true),
        );
      });
    }
  }
}
