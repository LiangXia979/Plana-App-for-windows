import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:plana_app/core/theme/theme_settings.dart';
import 'package:plana_app/core/theme/app_theme.dart';

void main() {
  test(
    'category bar migrates the wheel preference and honors an explicit new choice',
    () {
      expect(
        ThemeSettings.fromJson({
          'inspirationRowSnap': true,
        }).inspirationCategoryBar,
        InspirationCategoryBarMode.scroll,
      );
      expect(
        ThemeSettings.fromJson({
          'inspirationRowSnap': false,
        }).inspirationCategoryBar,
        InspirationCategoryBarMode.more,
      );
      for (final mode in InspirationCategoryBarMode.values) {
        final settings = const ThemeSettings().copyWith(
          inspirationCategoryBar: mode,
        );
        expect(
          ThemeSettings.fromJson({
            ...settings.toJson(),
            'inspirationRowSnap': true,
          }),
          settings,
        );
      }
    },
  );
  test(
    'each new pastel restores the right palette and floating foreground in both modes',
    () {
      for (final key in ['sakura', 'blush', 'peach', 'ice', 'amber']) {
        final settings = ThemeSettings.fromJson({'seed': 'float:$key'});
        final accent = settings.floatAccent!;
        expect(accent.key, key);
        final light = AppTheme.float(Brightness.light, accent).colorScheme;
        final dark = AppTheme.float(Brightness.dark, accent).colorScheme;
        expect(
          (light.primary, light.onPrimary),
          (accent.light, accent.onLight),
        );
        expect((dark.primary, dark.onPrimary), (accent.dark, accent.onDark));
      }
      for (final key in ['sakura', 'peach', 'lilac', 'ice', 'mint', 'latte']) {
        final settings = ThemeSettings.fromJson({'seed': key});
        expect(settings.float, false);
        expect(settings.seed.key, key);
      }
    },
  );
  test('built-in color roles match their palette in both brightness modes', () {
    for (final brightness in Brightness.values) {
      final dark = brightness == Brightness.dark;
      for (final seed in themeSeeds) {
        final scheme =
            (dark ? AppTheme.dark(seed.color) : AppTheme.light(seed.color))
                .colorScheme;
        final colors = dark ? seed.darkColors : seed.lightColors;
        expect(
          (
            scheme.primary,
            scheme.onPrimary,
            scheme.surface,
            scheme.surfaceContainerLow,
          ),
          (colors.primary, colors.onPrimary, colors.surface, colors.card),
          reason: seed.key,
        );
        expect(
          (
            scheme.primaryContainer,
            scheme.secondaryContainer,
            scheme.onSecondaryContainer,
          ),
          (colors.container, colors.container, colors.onContainer),
          reason: seed.key,
        );
      }
      for (final accent in floatAccents) {
        final scheme = AppTheme.float(brightness, accent).colorScheme;
        final colors = dark ? accent.darkColors : accent.lightColors;
        expect(
          (
            scheme.primary,
            scheme.onPrimary,
            scheme.primaryContainer,
            scheme.onPrimaryContainer,
            scheme.surface,
            scheme.surfaceContainerLow,
          ),
          (
            colors.primary,
            colors.onPrimary,
            colors.container,
            colors.onContainer,
            colors.surface,
            colors.card,
          ),
          reason: accent.key,
        );
      }
    }
    for (final (key, swatch, light, dark) in [
      ('rose', 0xFFD81B60, 0xFFB12054, 0xFFFFB1C7),
      ('sakura', 0xFFF5A9C1, 0xFFA84467, 0xFFFFB5CD),
      ('grey', 0xFF607D8B, 0xFF496370, 0xFFB1CBD8),
      ('ice', 0xFF7EC8E3, 0xFF196883, 0xFF8FD6F0),
    ]) {
      final seed = themeSeeds.singleWhere((s) => s.key == key);
      expect(seed.color.toARGB32(), swatch);
      expect(AppTheme.light(seed.color).colorScheme.primary.toARGB32(), light);
      expect(AppTheme.dark(seed.color).colorScheme.primary.toARGB32(), dark);
    }
  });

  test(
    'desktop album drag defaults to smooth and restores all three curves',
    () {
      expect(
        ThemeSettings.fromJson({'galleryDragFeel': 'future'}).galleryDragFeel,
        GalleryDragFeel.smooth,
      );
      for (final feel in GalleryDragFeel.values) {
        final changed = const ThemeSettings().copyWith(galleryDragFeel: feel);
        expect(ThemeSettings.fromJson(changed.toJson()), changed);
      }
    },
  );

  test('法典预览默认开启，关闭后随外观设置持久化', () {
    expect(ThemeSettings.fromJson({}).codexHoverPreview, isTrue);
    final off = const ThemeSettings().copyWith(codexHoverPreview: false);
    expect(off, isNot(const ThemeSettings()));
    expect(
      ThemeSettings.fromJson(
        off.copyWith(textScale: 1.2).toJson(),
      ).codexHoverPreview,
      isFalse,
    );
  });
  test('外观设置 json 回环', () {
    const s = ThemeSettings(
      mode: ThemeMode.dark,
      seedKey: 'teal',
      textScale: 1.2,
    );
    expect(ThemeSettings.fromJson(s.toJson()), s);
  });

  test('脏数据回退默认(未知模式/未知色/类型错)', () {
    expect(
      ThemeSettings.fromJson({'mode': 'neon', 'seed': 'plaid'}),
      const ThemeSettings(),
    );
    expect(
      ThemeSettings.fromJson({'mode': 3, 'seed': 7}),
      const ThemeSettings(),
    );
    expect(ThemeSettings.fromJson({}), const ThemeSettings());
  });

  test('seed 找不到档位时回退默认档(不是列表第一个)', () {
    // 第一个是「金」,回退到那儿等于用户随便点一下就换了个不相干的色。
    expect(const ThemeSettings(seedKey: 'nope').seed.key, kDefaultSeedKey);
  });

  test('下架的档位(旧版深蓝)按脏数据回退', () {
    expect(themeSeeds.any((s) => s.key == 'blue'), isFalse);
    expect(
      ThemeSettings.fromJson({'mode': 'dark', 'seed': 'blue'}).seedKey,
      kDefaultSeedKey,
    );
  });

  test('振动开关:默认开,缺键的老存档也按开', () {
    expect(const ThemeSettings().haptics, isTrue);
    expect(ThemeSettings.fromJson({'mode': 'dark'}).haptics, isTrue);
    const off = ThemeSettings(haptics: false);
    expect(ThemeSettings.fromJson(off.toJson()).haptics, isFalse);
  });

  test('旧外观设置保留默认字号，其他修改不会重置字号', () {
    expect(ThemeSettings.fromJson({'mode': 'dark'}).textScale, 1);
    const settings = ThemeSettings(textScale: 1.2);
    expect(settings.copyWith(seedKey: 'teal').textScale, 1.2);
    expect(settings, isNot(const ThemeSettings()));
  });

  test('字号数据的类型、非有限值与上下限受到保护', () {
    for (final invalid in [null, 'large', true, double.nan, double.infinity]) {
      expect(ThemeSettings.fromJson({'textScale': invalid}).textScale, 1);
    }
    expect(ThemeSettings.fromJson({'textScale': -1}).textScale, .8);
    expect(ThemeSettings.fromJson({'textScale': 9}).textScale, 1.4);
    expect(const ThemeSettings().copyWith(textScale: double.nan).textScale, 1);
  });

  test('工具箱默认在导航栏，关闭和其他修改的偏好可恢复', () {
    expect(const ThemeSettings().showTools, isTrue);
    expect(ThemeSettings.fromJson({'mode': 'dark'}).showTools, isTrue);
    const settings = ThemeSettings(showTools: false, textScale: 1.2);
    final changed = settings.copyWith(seedKey: 'teal');
    expect(changed.showTools, isFalse);
    expect(ThemeSettings.fromJson(changed.toJson()), changed);
    expect(settings, isNot(settings.copyWith(showTools: true)));
  });
}
