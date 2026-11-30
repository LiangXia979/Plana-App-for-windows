import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/features/generate/display_names.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'package:plana_app/features/inspiration/widgets/inspiration_entry_card.dart';
import 'package:plana_app/features/tools/tools_page.dart';
import 'package:plana_app/l10n/l10n.dart';

void main() {
  test('every supported locale supplies every interface message', () {
    Set<String> keysFor(Locale locale) {
      final file = File('lib/l10n/app_${locale.languageCode}.arb');
      final messages =
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      return messages.keys.where((key) => !key.startsWith('@')).toSet();
    }

    final expected = keysFor(const Locale('zh'));
    for (final locale in kSupportedLocales) {
      expect(keysFor(locale), expected, reason: locale.languageCode);
    }
  });

  testWidgets(
    'open toolbox follows locale changes without another click and keeps edits',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 920);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final locale = ValueNotifier(const Locale('en'));
      addTearDown(locale.dispose);
      final stores = AppStores.ephemeral();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            desktopModeProvider.overrideWithValue(true),
            appStoresProvider.overrideWithValue(stores),
          ],
          child: ValueListenableBuilder<Locale>(
            valueListenable: locale,
            builder: (_, value, child) => MaterialApp(
              locale: value,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: kSupportedLocales,
              builder: (context, page) {
                syncL10nNow(context);
                return page!;
              },
              home: child,
            ),
            child: const ToolsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final en = lookupAppLocalizations(const Locale('en'));
      final ja = lookupAppLocalizations(const Locale('ja'));
      expect(find.text(en.weightConverter), findsWidgets);
      await tester.enterText(find.byType(TextField).first, 'forest, sky');
      locale.value = const Locale('ja');
      await tester.pumpAndSettle();
      expect(find.text('重み変換'), findsWidgets);
      expect(find.text(ja.imageMetadata), findsWidgets);
      expect(find.text(en.imageMetadata), findsNothing);
      expect(find.text('forest, sky'), findsOneWidget);
      await tester.tap(find.text(ja.imageMetadata).first);
      await tester.pumpAndSettle();
      expect(find.text('現在の画像'), findsOneWidget);
      locale.value = const Locale('zh');
      await tester.pumpAndSettle();
      expect(find.text('图片元数据'), findsWidgets);
      expect(find.text('当前图片'), findsOneWidget);
      expect(find.text(ja.imageMetadata), findsNothing);
      await tester.pumpWidget(const SizedBox());
      stores.flushNow();
    },
  );

  test(
    'generated labels follow locale and imported names survive verbatim',
    () {
      for (final locale in kSupportedLocales) {
        final l = lookupAppLocalizations(locale);
        const section = PromptSection(id: 's', name: '分区 1');
        const char = CharacterPrompt(id: 'c', name: '角色 1');
        expect(promptSectionName(l, section), l.sectionN(1));
        expect(promptCharacterName(l, char), l.characterN(1));
        expect(
          promptSectionName(l, section.copyWith(sources: ['external-id'])),
          '分区 1',
        );
        expect(
          promptCharacterName(l, char.copyWith(source: 'public-id')),
          '角色 1',
        );
      }
    },
  );

  testWidgets('card captions reserve the tag line across text scales', (
    tester,
  ) async {
    for (final scale in [1.0, 1.6]) {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: Row(
                children: [
                  for (final tags in [
                    <String>[],
                    ['风景', 'Night'],
                  ])
                    SizedBox(
                      width: 180,
                      height: 310,
                      child: InspirationEntryCard(
                        entry: TagEntry(
                          id: tags.isEmpty ? 'empty' : 'full',
                          name: tags.isEmpty ? 'A' : '夜色',
                          category: TagCategory.character,
                          tags: tags,
                        ),
                        preview: null,
                        width: 180,
                        selected: false,
                        masked: false,
                        onSelect: () {},
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      final empty = find.byKey(const ValueKey('inspiration-tags-empty'));
      final full = find.byKey(const ValueKey('inspiration-tags-full'));
      expect(tester.getRect(empty).top, tester.getRect(full).top);
      expect(tester.getRect(empty).height, tester.getRect(full).height);
      expect(tester.getRect(empty).height, greaterThan(0));
      expect(tester.widget<Text>(empty).data!.trim(), isEmpty);
      expect(
        tester.getRect(find.text('A').last).top,
        tester.getRect(find.text('夜色').last).top,
      );
    }
  });
}
