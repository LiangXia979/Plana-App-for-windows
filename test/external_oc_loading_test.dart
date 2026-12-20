import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/inspiration/external/oc_browser.dart';
import 'package:plana_app/features/inspiration/external/oc_catalog.dart';
import 'package:plana_app/features/inspiration/external/oc_sources.dart';
import 'package:plana_app/features/inspiration/inspiration_page.dart';
import 'package:plana_app/features/inspiration/public_tags.dart';
import 'package:plana_app/features/inspiration/tag_library.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'package:plana_app/features/inspiration/widgets/inspiration_entry_card.dart';

class _Source extends OcSource {
  _Source()
    : super(
        Uri.parse('https://example.invalid/'),
        'Test catalog',
        OcCatalog(
          'Sample',
          [
            for (var i = 0; i < 1000; i++)
              OcCharacter('$i', 'Actor-$i', 'Studio', [], [], [
                OcForm('a$i', 'Day', null, '', [], []),
                OcForm('b$i', 'Night', null, '', [], []),
              ], updatedAt: 1001 - i),
          ],
          true,
          'r1',
        ),
        false,
      );

  int comparisons = 0;
  @override
  int timeOf(OcCharacter c) {
    comparisons++;
    return super.timeOf(c);
  }
}

class _SlowRepository extends OcRepository {
  _SlowRepository(super.root)
    : super(
        readSecret: (_) async => null,
        saveSecret: (_, _) async {},
        deleteSecret: (_) async {},
      );

  late final screen = Completer<void>();
  late final idle = Completer<void>();
  final foreground = <String>[];
  final background = <String>[];

  @override
  Future<List<TagEntry>> character(
    OcSource source,
    OcCharacter character, {
    bool withImages = true,
    String? coverEntryId,
    OcRead? schedule,
  }) async {
    for (final form in character.forms) {
      Future<Uint8List> read() async {
        (withImages ? foreground : background).add(form.id);
        await (withImages ? screen : idle).future;
        return Uint8List(0);
      }

      await (schedule == null ? read() : schedule(read));
    }
    return groupOcForms(source.id, character, [
      for (final form in character.forms)
        (positive: form.id, negative: '', images: <String>[]),
    ]);
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory root;
  late _Source source;
  late _SlowRepository repo;
  late AppStores stores;
  late ProviderContainer c;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    root = Directory.systemTemp.createTempSync('plana-oc-load-');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (_) async => root.path,
    );
    repo = _SlowRepository(root);
    source = _Source();
    stores = AppStores.ephemeral();
    c = ProviderContainer(
      overrides: [
        appStoresProvider.overrideWithValue(stores),
        desktopModeProvider.overrideWithValue(true),
        ocRepositoryProvider.overrideWithValue(repo),
        ocSourcesProvider.overrideWith((_) async => [source]),
        publicTagsProvider.overrideWith((_, _) async => []),
        tagAuthorNamesProvider.overrideWith((_) async => {}),
      ],
    );
    await c.read(tagLibraryProvider.future);
    await c.read(ocSourcesProvider.future);
  });
  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    c.dispose();
    repo.close();
    stores.flushNow();
    root.deleteSync(recursive: true);
  });
  for (final embedded in [false, true]) {
    testWidgets(
      'prioritize visible forms and reuse catalog order (sidebar=$embedded)',
      (tester) async {
        tester.view.physicalSize = Size(embedded ? 400 : 1250, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        Future<void> show({required bool active}) => tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              theme: AppTheme.light(),
              home: embedded
                  ? InspirationPage(embedded: true, paneVisible: active)
                  : TickerMode(enabled: active, child: const InspirationPage()),
            ),
          ),
        );
        await show(active: true);
        await tester.pumpAndSettle();
        Finder key(String s) => find.byKey(ValueKey(s));
        if (embedded) {
          await tester.tap(key('sidebar-remote-picker'));
          await tester.pumpAndSettle();
        }
        await tester.tap(
          key(embedded ? 'sidebar-scope-2' : 'inspiration-source-${source.id}'),
        );
        await tester.pumpAndSettle();
        final sorted = source.comparisons;
        expect(sorted, greaterThan(0));
        await tester.pump(const Duration(seconds: 1));
        expect(repo.foreground, isNotEmpty);
        expect(repo.foreground.length, lessThan(40));
        expect(repo.background, isEmpty);
        final beforeHide = repo.foreground.length;
        await show(active: false);
        repo.screen.complete();
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        await tester.pump(const Duration(seconds: 1));
        expect(repo.foreground.length, beforeHide);
        expect(repo.background, isEmpty);
        await show(active: true);
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(find.byType(InspirationEntryCard), findsWidgets);
        expect(source.comparisons, sorted);

        final grid = tester.widget<ScrollView>(key('external-library-list'));
        grid.controller!.jumpTo(grid.controller!.position.maxScrollExtent);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 175));
        expect(repo.background, isEmpty);
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        expect(source.comparisons, sorted);
        expect(repo.foreground, contains('a999'));
        final end = grid.controller!.offset;
        await show(active: false);
        await show(active: true);
        await tester.pump();
        expect(grid.controller!.offset, closeTo(end, 1));
        await tester.pump(const Duration(seconds: 1));
        expect(repo.background.length, embedded ? 0 : 1);
        // Cancel the old count while its very first form is still in flight.
        await tester.tap(
          key(embedded ? 'sidebar-scope-0' : 'inspiration-scope-mine'),
        );
        await tester.pumpAndSettle();
        repo.idle.complete();
        await tester.pump(const Duration(seconds: 1));
        expect(repo.background.length, embedded ? 0 : 1);
        expect(find.byType(ExternalOcBrowser), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
      },
    );
  }
}
