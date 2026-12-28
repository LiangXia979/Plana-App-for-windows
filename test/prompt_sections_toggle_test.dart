import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plana_app/core/platform/desktop.dart';
import 'package:plana_app/core/store/app_stores.dart';
import 'package:plana_app/core/store/gen_settings.dart';
import 'package:plana_app/core/theme/app_theme.dart';
import 'package:plana_app/features/assistant/assistant_settings.dart';
import 'package:plana_app/features/editor/editor_models.dart'
    show PromptFoldLink, outputOf, pickEditorText;
import 'package:plana_app/features/generate/canvas_state.dart';
import 'package:plana_app/features/generate/generate_state.dart';
import 'package:plana_app/features/generate/models.dart';
import 'package:plana_app/features/generate/prompt_sections.dart';
import 'package:plana_app/features/inspiration/tag_models.dart';
import 'package:plana_app/features/profile/gen_settings_page.dart';
import 'package:plana_app/l10n/l10n.dart';

import 'support/desktop_capture.dart';

Widget _app(ProviderContainer container, Widget home) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.light(const Color(0xffac4163)).copyWith(
          textTheme: AppTheme.light(
            const Color(0xffac4163),
          ).textTheme.apply(fontFamily: 'Microsoft YaHei'),
        ),
        home: home,
      ),
    );

void main() {
  setUpAll(loadDesktopCaptureFonts);
  group('GenSettings.promptSections 持久化与纯函数', () {
    test('默认开启，缺省与异常类型回退开启，false 正常回环', () {
      expect(const GenSettings().promptSections, isTrue);
      expect(GenSettings.fromJson({}).promptSections, isTrue);
      expect(
        GenSettings.fromJson({'promptSections': 'off'}).promptSections,
        isTrue,
      );
      const off = GenSettings(promptSections: false);
      expect(GenSettings.fromJson(off.toJson()), off);
      expect(GenSettings.fromJson(off.toJson()).promptSections, isFalse);
    });

    test('flattenSectionsIn 按行序合并，停用分区标为禁用，主体负面保持启用', () {
      final state = GenerateState.initial().copyWith(
        prompt: '1girl',
        promptRaw: '1girl, ~hat~',
        negativePrompt: 'lowres',
        sections: const [
          PromptSection(
            id: 's1',
            name: '画风',
            positive: 'artist:wlop',
            negative: 'blurry',
            artist: true,
          ),
          PromptSection.main(),
          PromptSection(
            id: 's2',
            name: '场景',
            positive: 'sunset, rain',
            negative: 'daytime',
            enabled: false,
          ),
        ],
      );

      final flat = flattenSectionsIn(state);
      expect(flat.sections, isEmpty);
      expect(flat.prompt, 'artist:wlop,\n\n\n1girl');
      expect(
        flat.promptRaw,
        'artist:wlop,\n\n\n1girl, ~hat~,\n\n\n~sunset~, ~rain~',
      );
      expect(flat.negativePrompt, 'blurry,\n\n\nlowres');
      expect(flat.negativePromptRaw, 'blurry,\n\n\nlowres,\n\n\n~daytime~');
      expect(pickEditorText(flat.promptRaw, flat.prompt), flat.promptRaw);
    });

    test('手动合并与关闭分区都按正负面跳过空段，保留段内换行和重复词', () {
      final state = GenerateState.initial().copyWith(
        prompt: 'sky,\nrain, ',
        negativePrompt: 'text',
        sections: const [
          PromptSection.main(),
          PromptSection(id: '1', name: '空', positive: '， '),
          PromptSection(id: '2', name: '排除', negative: 'fog'),
          PromptSection(id: '3', name: '画风', positive: '<artist>\nrain'),
          PromptSection(id: '4', name: '场景', positive: '1.2::sea::'),
        ],
      );
      final flat = flattenSectionsIn(state);
      expect(flat.prompt, 'sky,\nrain,\n\n\n<artist>\nrain,\n\n\n1.2::sea::');
      expect(flat.negativePrompt, 'text,\n\n\nfog');
      expect(flat.promptRaw, isEmpty);
      expect(flat.negativePromptRaw, isEmpty);
      expect(
        composeSections(state).prompt,
        'sky,\nrain, <artist>\nrain, 1.2::sea::',
      );
      final joined = mergeSectionsIn(state, {
        for (final s in state.sections) s.id,
      })!;
      expect(joined.prompt, flat.prompt);
      expect(joined.negativePrompt, flat.negativePrompt);
    });

    test('紧邻命名块的边界保持紧凑，两侧的普通段落独立换行，保留块关联', () {
      final state = GenerateState.initial().copyWith(
        prompt: 'start',
        negativePrompt: 'one',
        sections: const [
          PromptSection.main(),
          PromptSection(
            id: '1',
            name: '场景',
            positive: 'sea, sky',
            positiveRaw: '<#景: sea#>, sky',
            negative: 'text, fog',
            negativeRaw: 'text, <#景: fog#>',
            foldLinks: [
              PromptFoldLink(
                id: 'link',
                positiveName: '景',
                positiveBody: 'sea',
                negativeName: '景',
                negativeBody: 'fog',
              ),
            ],
          ),
          PromptSection(id: '2', name: '结尾', positive: 'end', negative: 'two'),
        ],
      );
      final flat = flattenSectionsIn(state);
      expect(flat.promptRaw, 'start, <#景: sea#>, sky,\n\n\nend');
      expect(flat.negativePromptRaw, 'one,\n\n\ntext, <#景: fog#>, two');
      expect(flat.prompt, 'start, sea, sky,\n\n\nend');
      expect(flat.negativePrompt, 'one,\n\n\ntext, fog, two');
      expect(flat.promptFoldLinks.single.id, 'link');
      final joined = mergeSectionsIn(state, {'main', '1', '2'})!;
      expect(joined.promptRaw, flat.promptRaw);
      expect(joined.negativePromptRaw, flat.negativePromptRaw);
      expect(joined.promptFoldLinks.single.id, 'link');
    });

    test('去除首尾及连续停用段后仍只保留相邻有效段之间的一处分隔', () {
      expect(
        outputOf('~x~,\n\n\na, ~y~,\n\n\n~b~, ~c~,\n\n\nd,\n\n\n~e~'),
        'a,\n\n\nd',
      );
      expect(outputOf('a,\n\n\n~b~,\n\n\n~c~'), 'a');
      expect(outputOf('a,\n\n\n~b~, c'), 'a,\n\n\nc');
    });

    test('flattenSectionsIn 全部分区(含主体)停用时，主体正向也标为禁用且不复活', () {
      final state = GenerateState.initial().copyWith(
        prompt: '1girl',
        negativePrompt: 'lowres',
        sections: const [
          PromptSection.main(enabled: false),
          PromptSection(id: 's1', name: '画风', positive: 'wlop', enabled: false),
        ],
      );

      final flat = flattenSectionsIn(state);
      expect(flat.sections, isEmpty);
      expect(flat.prompt, isEmpty);
      expect(flat.promptRaw, '~1girl~,\n\n\n~wlop~');
      expect(flat.negativePrompt, isEmpty);
      expect(flat.negativePromptRaw, '~lowres~');
    });

    test('flattenSectionsIn 主体行已删时只合并剩余分区', () {
      final state = GenerateState.initial().copyWith(
        prompt: '',
        negativePrompt: 'lowres',
        sections: const [
          PromptSection(
            id: 's1',
            name: '场景',
            positive: 'night',
            negative: 'blurry',
          ),
        ],
      );

      final flat = flattenSectionsIn(state);
      expect(flat.sections, isEmpty);
      expect(flat.prompt, 'night');
      expect(flat.negativePrompt, 'blurry');
    });
  });

  group('外观与体验开关与存量分区确认弹窗', () {
    testWidgets('无存量分区时直接切换，不弹确认窗', (tester) async {
      final container = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(AppStores.ephemeral()),
          desktopModeProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 1450);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(container, const GenSettingsPage()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('分区提示词'));
      await tester.pumpAndSettle();

      expect(find.text('关闭分区提示词？'), findsNothing);
      expect(container.read(promptSectionsEnabledProvider), isFalse);

      // 重新开启
      await tester.tap(find.text('分区提示词'));
      await tester.pumpAndSettle();
      expect(container.read(promptSectionsEnabledProvider), isTrue);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('有存量分区时弹窗确认，取消不动，确认后合并全部画布分区', (tester) async {
      final container = ProviderContainer(
        overrides: [
          appStoresProvider.overrideWithValue(AppStores.ephemeral()),
          desktopModeProvider.overrideWithValue(true),
        ],
      );
      addTearDown(container.dispose);

      final gen = container.read(generateProvider.notifier);
      final canvases = container.read(canvasWorkspaceProvider.notifier);

      // 画布 1(非当前):带启用和停用分区
      gen.setPrompts(positive: '1girl', negative: 'lowres');
      gen.addPromptSection(positive: 'wlop', negative: 'blurry');
      gen.addPromptSection(positive: 'rain');
      gen.updateSection(gen.state.sections.last.id, enabled: false);
      final firstId = container.read(canvasWorkspaceProvider).activeId;

      // 切到画布 2(当前):也建一个分区
      canvases.create();
      gen.setPrompts(positive: '1boy');
      gen.addPromptSection(positive: 'sunset');

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1250, 840);
      addTearDown(tester.view.reset);
      final capture = GlobalKey();
      await tester.pumpWidget(
        _app(
          container,
          RepaintBoundary(key: capture, child: const GenSettingsPage()),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('appearance-prompt-sections'));
      final before = find.text('提示词与导入规则');
      final after = find.byKey(
        const ValueKey('appearance-fold-library-imports'),
      );
      await tester.scrollUntilVisible(
        row,
        240,
        scrollable: find
            .descendant(
              of: find.byType(GenSettingsPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await Scrollable.ensureVisible(tester.element(row), alignment: .59);
      await tester.pumpAndSettle();
      await captureDesktop(tester, capture, 'upstream127-sections');
      expect(tester.getTopLeft(before).dy, lessThan(tester.getTopLeft(row).dy));
      expect(tester.getTopLeft(row).dy, lessThan(tester.getTopLeft(after).dy));
      await tester.tap(find.text('分区提示词'));
      await tester.pumpAndSettle();
      expect(find.text('关闭分区提示词？'), findsOneWidget);

      // 点取消 → 保持开启、分区不动
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(container.read(promptSectionsEnabledProvider), isTrue);
      expect(container.read(generateProvider).sections, hasLength(2));

      // 再次点击关闭 → 确认合并
      await tester.tap(find.text('分区提示词'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认关闭'));
      await tester.pumpAndSettle();

      expect(container.read(promptSectionsEnabledProvider), isFalse);
      final active = container.read(generateProvider);
      expect(active.sections, isEmpty);
      expect(active.prompt, '1boy,\n\n\nsunset');

      final firstCanvas = container
          .read(canvasWorkspaceProvider)
          .find(firstId)!;
      expect(firstCanvas.prompts.sections, isEmpty);
      expect(firstCanvas.prompts.prompt, '1girl,\n\n\nwlop');
      expect(firstCanvas.prompts.promptRaw, '1girl,\n\n\nwlop,\n\n\n~rain~');
      expect(firstCanvas.prompts.negativePrompt, 'lowres,\n\n\nblurry');

      await tester.pump(const Duration(seconds: 5));
    });
  });
  test('冷启动读取关闭状态时，画布不会先创建隐藏分区', () async {
    final stores = AppStores.ephemeral();
    await stores.prefs.write(
      key: 'gen_settings',
      value: '{"promptSections":false}',
    );
    final c = ProviderContainer(
      overrides: [appStoresProvider.overrideWithValue(stores)],
    );
    addTearDown(c.dispose);
    c.read(generateProvider.notifier).addSection();
    expect(c.read(generateProvider).sections, isEmpty);
    expect(c.read(promptSectionsEnabledProvider), isFalse);
  });

  test('关闭分区保留 AI 偏好，灵感导入和历史恢复不会创建隐藏分区', () async {
    final stores = AppStores.ephemeral();
    final container = ProviderContainer(
      overrides: [appStoresProvider.overrideWithValue(stores)],
    );
    addTearDown(container.dispose);
    await container.read(genSettingsProvider.future);
    await container.read(assistantSettingsProvider.future);
    final saved = container.read(assistantSettingsProvider).requireValue;
    final settings = container.read(genSettingsProvider.notifier);
    await settings.patch((s) => s.copyWith(promptSections: false));
    expect(
      container.read(effectiveAssistantSettingsProvider).importTo,
      SectionImport.clear,
    );
    final gen = container.read(generateProvider.notifier);
    gen.setPrompts(
      positive: 'sky',
      positiveRaw: 'sky, ~hat~',
      negative: 'blur',
    );
    gen.addSection();
    expect(container.read(generateProvider).sections, isEmpty);
    gen.addEntrySections(const [
      TagEntry(
        id: 'scene',
        category: TagCategory.scene,
        name: '小雨',
        positive: 'field, rain',
        negative: 'fog',
      ),
    ]);
    var state = container.read(generateProvider);
    expect(state.sections, isEmpty);
    expect(state.promptRaw, contains('~hat~'));
    expect(state.prompt, 'sky, field, rain');
    expect(state.negativePrompt, 'blur, fog');
    expect(state.promptFoldLinks.single.paired, isTrue);
    gen.addPromptSection(positive: 'clouds', negative: 'text');
    state = container.read(generateProvider);
    expect(state.sections, isEmpty);
    expect(state.prompt, endsWith('rain, clouds'));
    expect(state.negativePrompt, endsWith('fog, text'));
    const past = CanvasPrompts(
      prompt: 'old',
      sections: [
        PromptSection.main(),
        PromptSection(
          id: '1',
          name: '风格',
          positive: 'oil',
          negative: 'watercolor',
        ),
      ],
    );
    final workspace = container.read(canvasWorkspaceProvider.notifier);
    final old = container.read(canvasWorkspaceProvider).activeId;
    workspace.createFrom(past, from: 'previous');
    workspace.replace(old, past);
    for (final canvas in container.read(canvasWorkspaceProvider).canvases) {
      expect(canvas.prompts.sections, isEmpty);
      expect(canvas.prompts.prompt, 'old,\n\n\noil');
      expect(canvas.prompts.negativePrompt, 'watercolor');
    }
    gen.importPrompts('night', 'glare', SectionImport.newSection);
    expect(container.read(generateProvider).sections, isEmpty);
    expect(container.read(generateProvider).prompt, 'night');
    container.invalidate(genSettingsProvider);
    expect(container.read(promptSectionsEnabledProvider), isFalse);
    expect(
      (await container.read(genSettingsProvider.future)).promptSections,
      isFalse,
    );
    await container
        .read(genSettingsProvider.notifier)
        .patch((s) => s.copyWith(promptSections: true));
    expect(
      container.read(effectiveAssistantSettingsProvider).importTo,
      saved.importTo,
    );
    expect(container.read(generateProvider).sections, isEmpty);
    gen.addSection();
    expect(container.read(generateProvider).sections, hasLength(2));
  });
}
