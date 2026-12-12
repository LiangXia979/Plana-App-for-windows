import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/desktop/desktop_gallery_browser.dart';
import 'package:plana_app/features/desktop/desktop_image_viewer.dart';
import 'package:plana_app/features/gallery/gallery_page.dart';
import 'package:plana_app/features/gallery/gallery_state.dart';
import 'package:plana_app/features/gallery/models.dart';
import 'package:plana_app/features/gallery/widgets/desktop_canvas_gutters.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_sections.dart';
import 'package:plana_app/features/generate/section_layout.dart';
import 'package:plana_app/features/inspiration/public_tags.dart';
import 'package:plana_app/features/inspiration/tag_editor_page.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';

import 'support/pump_until.dart';

class _Gallery extends GalleryNotifier {
  _Gallery(this.images);
  final List<ResultImage> images;
  @override
  GalleryState build() =>
      GalleryState(results: images, selectedId: images.first.id);
}

class _Library extends TagLibrary {
  @override
  Future<TagLibraryState> build() async => const TagLibraryState();
}

GenerateState _snapshot(String artist) => composeSections(
  GenerateState.initial().copyWith(
    prompt: 'garden',
    sections: [
      const PromptSection.main(),
      PromptSection(
        id: 'style',
        name: artist,
        artist: true,
        positive: 'artist:$artist',
        negative: 'bad lines',
      ),
    ],
  ),
);

void main() {
  late AppStores stores;
  late ProviderContainer container;
  final png = Uint8List.fromList(
    img.encodePng(img.Image(width: 64, height: 80)),
  );
  final current = ResultImage(
    id: 'gen2',
    width: 64,
    height: 80,
    seed: 2,
    bytes: png,
  );
  final past = _snapshot('past').copyWith(promptPresetId: 'none');
  final old = ResultImage(
    id: 'gen1',
    width: 64,
    height: 80,
    seed: 1,
    input: past,
    bytes: withSectionLayout(png, past.composedSections),
  );

  setUp(() {
    stores = AppStores.ephemeral();
    container = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        galleryProvider.overrideWith(() => _Gallery([current, old.stripped()])),
        galleryThumbProvider.overrideWith((_, _) async => png),
        tagLibraryProvider.overrideWith(_Library.new),
        publicTagsProvider.overrideWith((_, _) async => []),
        generateProvider.overrideWithBuild((_, _) => _snapshot('unrelated')),
      ],
    );
  });
  tearDown(() {
    container.dispose();
    stores.flushNow();
  });

  Future<void> mount(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1280, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: child),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<TagEditorPage> openEditor(WidgetTester tester, Finder target) async {
    final click = await tester.startGesture(
      tester.getCenter(target),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await click.up();
    await pumpUntil(tester, () => find.text('保存画风').evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.text('保存画风'), findsOneWidget);
    await tester.tap(find.text('保存画风'));
    final dialog = find.byKey(const ValueKey('tag-editor-dialog'));
    await pumpUntil(tester, () => dialog.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(container.read(galleryProvider).selectedId, current.id);
    expect(
      container.read(generateProvider).prompt,
      contains('artist:unrelated'),
    );
    expect(tester.takeException(), isNull);
    final editor = tester.widget<TagEditorPage>(find.byType(TagEditorPage));
    expect(editor.capture?.image, isNotEmpty);
    return editor;
  }

  testWidgets(
    'right-clicking an old strip image restores its embedded sections',
    (tester) async {
      await tester.runAsync(() => stores.gallery.persistResult(old));
      await mount(tester, const GalleryPage(desktop: true));
      final editor = await openEditor(
        tester,
        find.byKey(const ValueKey('history-thumb-gen1')),
      );
      expect(editor.draft?.positive, 'artist:past');
      expect(editor.draft?.negative, 'bad lines');
      expect(editor.capture?.recipe?.promptPresetId, 'none');
    },
  );

  testWidgets(
    'gallery menu saves the targeted old image without selecting it',
    (tester) async {
      await tester.runAsync(() => stores.gallery.persistResult(old));
      await mount(tester, const DesktopGalleryBrowser());
      await tester.tap(find.byKey(const ValueKey('desktop-library-card-all')));
      await tester.pumpAndSettle();
      final editor = await openEditor(
        tester,
        find.byKey(const ValueKey('desktop-image-gen1')),
      );
      expect(editor.draft?.positive, 'artist:past');
      expect(editor.capture?.recipe?.promptPresetId, 'none');
    },
  );

  testWidgets(
    'canvas without a snapshot opens for manual entry, ignoring current prompts',
    (tester) async {
      await mount(tester, const GalleryPage(desktop: true));
      final editor = await openEditor(
        tester,
        find.byType(DesktopCanvasGutters),
      );
      expect(editor.draft?.positive ?? '', isEmpty);
      expect(editor.draft?.negative ?? '', isEmpty);
      expect(editor.capture?.recipe, isNull);
    },
  );

  testWidgets(
    'viewer uses its own composed snapshot even without embedded sections',
    (tester) async {
      await mount(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showDesktopImageViewer(
              context,
              images: [old.withContent(png, old.input)],
              index: 0,
              libraryName: '测试图库',
            ),
            child: const Text('打开'),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      final preview = find.byKey(const ValueKey('desktop-viewer-image'));
      await pumpUntil(tester, () => preview.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final editor = await openEditor(tester, preview);
      expect(editor.draft?.positive, 'artist:past');
    },
  );
}
