import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/app_theme.dart';
import '../theme/theme_settings.dart';
import '../../l10n/l10n.dart';

/// 主题色色板:上行浮卡各档,下行种子档位,点选即时换肤。外观页和欢迎页共用。
class ThemeSwatches extends ConsumerWidget {
  const ThemeSwatches({
    super.key,
    this.size = 44,
    this.alignment = WrapAlignment.start,
  });

  final double size;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ts = ref.watch(themeSettingsProvider);
    final notifier = ref.read(themeSettingsProvider.notifier);
    final current = ts.float ? ts.seedKey : ts.seed.key;
    void pick(String key) => notifier.patch((x) => x.copyWith(seedKey: key));
    final floating = <Widget>[];
    for (final accent in floatAccents) {
      final name = themeColorName(
        context.l10n,
        accent.key,
        accent.label,
        floating: true,
      );
      final key = floatThemeKey(accent);
      floating.add(
        ThemeSwatch(
          label: context.l10n.floatCardsColor(name),
          size: size,
          selected: current == key,
          fill: floatSwatchFill(accent),
          checkColor: accent.onLight,
          onTap: () => pick(key),
        ),
      );
    }
    final material = <Widget>[];
    for (final seed in themeSeeds) {
      final name = themeColorName(context.l10n, seed.key, seed.label);
      material.add(
        ThemeSwatch(
          label: name,
          size: size,
          selected: current == seed.key,
          fill: BoxDecoration(color: seed.color, shape: BoxShape.circle),
          checkColor:
              ThemeData.estimateBrightnessForColor(seed.color) ==
                  Brightness.dark
              ? Colors.white
              : Colors.black87,
          onTap: () => pick(seed.key),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        // Keep both groups on the same grid. Use a slightly tighter gap if
        // it allows all seed colors to fit on one line at desktop widths.
        final availableGap =
            (bounds.maxWidth - material.length * size) / (material.length - 1);
        final gap = availableGap >= 6 ? availableGap.clamp(6.0, 12.0) : 12.0;
        Widget row(List<Widget> dots) => Wrap(
          spacing: gap,
          runSpacing: 10,
          alignment: alignment,
          children: dots,
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: alignment == WrapAlignment.center
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Semantics(
              container: true,
              explicitChildNodes: true,
              label: context.l10n.floatingPalette,
              child: row(floating),
            ),
            const SizedBox(height: 14),
            Semantics(
              container: true,
              explicitChildNodes: true,
              label: context.l10n.materialPalette,
              child: row(material),
            ),
          ],
        );
      },
    );
  }
}

/// 浮卡档位的色块:斜分两半,深色 / 浅色两套主色。
BoxDecoration floatSwatchFill(FloatAccent a) => BoxDecoration(
  shape: BoxShape.circle,
  gradient: LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    stops: const [.5, .5],
    colors: [a.dark, a.light],
  ),
);

class ThemeSwatch extends StatelessWidget {
  const ThemeSwatch({
    super.key,
    required this.label,
    required this.size,
    required this.selected,
    required this.fill,
    required this.checkColor,
    required this.onTap,
  });

  final String label;
  final double size;
  final bool selected;
  final BoxDecoration fill;
  final Color checkColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.scheme;
    final dot = AnimatedContainer(
      duration: Motion.fast,
      width: size,
      height: size,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          width: 2,
          color: selected ? scheme.onSurface : Colors.transparent,
        ),
      ),
      child: DecoratedBox(
        decoration: fill,
        child: selected ? Icon(Icons.check, size: 18, color: checkColor) : null,
      ),
    );
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: ExcludeSemantics(child: dot),
        ),
      ),
    );
  }
}

/// 主题色 / 浮卡色名按界面语言取([key] 是存档用的英文名)。
String themeColorName(
  AppLocalizations l,
  String key,
  String fallback, {
  bool floating = false,
}) => switch (key) {
  'blue' => l.colorBlue,
  'orange' => l.colorOrange,
  'rose' => l.colorPink,
  'violet' => l.colorPurple,
  'green' => l.colorGreen,
  'gold' => l.colorGold,
  'sky' => l.colorLightBlue,
  'teal' => l.colorTeal,
  'sakura' => l.colorSakura,
  'blush' => l.colorBlush,
  'peach' => floating ? l.colorPeachApricot : l.colorPeachPink,
  'ice' => floating ? l.colorIceCyan : l.colorIceBlue,
  'amber' => l.colorCreamGold,
  'lilac' => l.colorLilac,
  'mint' => l.colorMint,
  'latte' => l.colorLatte,
  'red' => l.colorSeedRed,
  'plum' => l.colorSeedPlum,
  'indigo' => l.colorSeedIndigo,
  'brown' => l.colorSeedBrown,
  'grey' => l.colorSeedGrey,
  _ => fallback,
};
