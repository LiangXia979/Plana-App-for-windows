import 'package:flutter/material.dart';

/// The visible swatch and the colors used for its controls are separate.
/// Similar seed hues can resolve to nearly identical Material tonal palettes.
class ThemePaletteColors {
  const ThemePaletteColors({
    required this.primary,
    required this.container,
    required this.onContainer,
    this.onPrimary = Colors.white,
    this.surface = const Color(0xFFF3F4F6),
    this.card = Colors.white,
  });
  final Color primary, onPrimary, container, onContainer, surface, card;
}

class FloatAccent {
  const FloatAccent(
    this.key,
    this.label, {
    required this.lightColors,
    required this.darkColors,
  });
  final String key, label;
  final ThemePaletteColors lightColors, darkColors;
  Color get light => lightColors.primary;
  Color get dark => darkColors.primary;
  Color get onLight => lightColors.onPrimary;
  Color get onDark => darkColors.onPrimary;
}

class ThemeSeed {
  const ThemeSeed(
    this.key,
    this.label,
    this.color, {
    required this.lightColors,
    required this.darkColors,
  });
  final String key, label;
  final Color color;
  final ThemePaletteColors lightColors, darkColors;
}

const kFloatBlue = FloatAccent(
  'blue',
  '蓝',
  lightColors: ThemePaletteColors(
    primary: Color(0xFF1F80C6),
    container: Color(0xFFCEE5FF),
    onContainer: Color(0xFF00466E),
  ),
  darkColors: ThemePaletteColors(
    primary: Color(0xFF6CB8F6),
    container: Color(0xFF004A76),
    onContainer: Color(0xFFD0E5FD),
    onPrimary: Color(0xFF06223D),
    surface: Color(0xFF0B1220),
    card: Color(0xFF141D2E),
  ),
);

const floatAccents = <FloatAccent>[
  FloatAccent(
    'orange',
    '橙',
    lightColors: ThemePaletteColors(
      primary: Color(0xFFC15F36),
      container: Color(0xFFFBE4DA),
      onContainer: Color(0xFF5A220A),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFF966C),
      container: Color(0xFF5A2613),
      onContainer: Color(0xFFFFDCC9),
      onPrimary: Color(0xFF3A1708),
      surface: Color(0xFF18110E),
      card: Color(0xFF241915),
    ),
  ),
  FloatAccent(
    'rose',
    '粉',
    lightColors: ThemePaletteColors(
      primary: Color(0xFFBF5A7C),
      container: Color(0xFFFADEE8),
      onContainer: Color(0xFF581931),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFA92B2),
      container: Color(0xFF5A2136),
      onContainer: Color(0xFFFFD9E5),
      onPrimary: Color(0xFF391521),
      surface: Color(0xFF181014),
      card: Color(0xFF24181E),
    ),
  ),
  FloatAccent(
    'violet',
    '紫',
    lightColors: ThemePaletteColors(
      primary: Color(0xFF896AC7),
      container: Color(0xFFEDE4FF),
      onContainer: Color(0xFF362063),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFC0A3FA),
      container: Color(0xFF3D2C66),
      onContainer: Color(0xFFEAE0FF),
      onPrimary: Color(0xFF261B3C),
      surface: Color(0xFF13101B),
      card: Color(0xFF1D1829),
    ),
  ),
  kFloatBlue,
  FloatAccent(
    'green',
    '绿',
    lightColors: ThemePaletteColors(
      primary: Color(0xFF008D62),
      container: Color(0xFFCCF2E3),
      onContainer: Color(0xFF003D28),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFF5CC497),
      container: Color(0xFF094B35),
      onContainer: Color(0xFFC5F5DF),
      onPrimary: Color(0xFF002718),
      surface: Color(0xFF0B1612),
      card: Color(0xFF14231D),
    ),
  ),
  FloatAccent(
    'sakura',
    '樱浅粉',
    lightColors: ThemePaletteColors(
      primary: Color(0xFFF4A5BE),
      container: Color(0xFFFDEAF0),
      onContainer: Color(0xFF691B38),
      onPrimary: Color(0xFF4D1429),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFFB8CE),
      container: Color(0xFF5E243B),
      onContainer: Color(0xFFFFE0EA),
      onPrimary: Color(0xFF421022),
      surface: Color(0xFF1B1216),
      card: Color(0xFF271A20),
    ),
  ),
  FloatAccent(
    'blush',
    '甜桃粉',
    lightColors: ThemePaletteColors(
      primary: Color(0xFFDC658D),
      container: Color(0xFFFCE7EF),
      onContainer: Color(0xFF631A35),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFFA6C4),
      container: Color(0xFF5E2038),
      onContainer: Color(0xFFFFDAE7),
      onPrimary: Color(0xFF3F1122),
      surface: Color(0xFF1A1115),
      card: Color(0xFF26191F),
    ),
  ),
  FloatAccent(
    'peach',
    '蜜桃杏',
    lightColors: ThemePaletteColors(
      primary: Color(0xFFF3B09A),
      container: Color(0xFFFDECE6),
      onContainer: Color(0xFF692713),
      onPrimary: Color(0xFF4C1B0D),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFFC0AC),
      container: Color(0xFF5E2C1D),
      onContainer: Color(0xFFFFE2D8),
      onPrimary: Color(0xFF42160A),
      surface: Color(0xFF1B1310),
      card: Color(0xFF271C18),
    ),
  ),
  FloatAccent(
    'ice',
    '冰晴青',
    lightColors: ThemePaletteColors(
      primary: Color(0xFF2D9BB8),
      container: Color(0xFFD9F3FA),
      onContainer: Color(0xFF0A4454),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFF7CD7EE),
      container: Color(0xFF104B5C),
      onContainer: Color(0xFFCEF2FC),
      onPrimary: Color(0xFF052A36),
      surface: Color(0xFF0B161A),
      card: Color(0xFF132329),
    ),
  ),
  FloatAccent(
    'amber',
    '奶霜金',
    lightColors: ThemePaletteColors(
      primary: Color(0xFFE6BC63),
      container: Color(0xFFFAF0D7),
      onContainer: Color(0xFF563906),
      onPrimary: Color(0xFF3D2804),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFF2CC7E),
      container: Color(0xFF523C10),
      onContainer: Color(0xFFFCEBC4),
      onPrimary: Color(0xFF352202),
      surface: Color(0xFF19150D),
      card: Color(0xFF241E13),
    ),
  ),
];

const themeSeeds = <ThemeSeed>[
  ThemeSeed(
    'gold',
    '金',
    Color(0xFFD4A72C),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF755B00),
      container: Color(0xFFFDE186),
      onContainer: Color(0xFF241A00),
      surface: Color(0xFFF8F5EE),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFE8C349),
      container: Color(0xFF584400),
      onContainer: Color(0xFFFDE186),
      onPrimary: Color(0xFF3D2E00),
      surface: Color(0xFF12100B),
      card: Color(0xFF1E1B13),
    ),
  ),
  ThemeSeed(
    'orange',
    '橙',
    Color(0xFFEF6C00),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF964900),
      container: Color(0xFFFFDCC5),
      onContainer: Color(0xFF311300),
      surface: Color(0xFFF9F4F0),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFFB783),
      container: Color(0xFF723600),
      onContainer: Color(0xFFFFDCC5),
      onPrimary: Color(0xFF512400),
      surface: Color(0xFF140F0B),
      card: Color(0xFF211913),
    ),
  ),
  ThemeSeed(
    'red',
    '红',
    Color(0xFFC62828),
    lightColors: ThemePaletteColors(
      primary: Color(0xFFB3261E),
      container: Color(0xFFFFDAD6),
      onContainer: Color(0xFF410002),
      surface: Color(0xFFFAF3F3),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFFB4AB),
      container: Color(0xFF8C1D18),
      onContainer: Color(0xFFFFDAD6),
      onPrimary: Color(0xFF690005),
      surface: Color(0xFF150E0E),
      card: Color(0xFF221717),
    ),
  ),
  ThemeSeed(
    'rose',
    '粉',
    Color(0xFFD81B60),
    lightColors: ThemePaletteColors(
      primary: Color(0xFFB12054),
      container: Color(0xFFFFD9E2),
      onContainer: Color(0xFF3E001B),
      surface: Color(0xFFFAF3F6),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFFB1C7),
      container: Color(0xFF8C1141),
      onContainer: Color(0xFFFFD9E2),
      onPrimary: Color(0xFF65002D),
      surface: Color(0xFF150E11),
      card: Color(0xFF23171C),
    ),
  ),
  ThemeSeed(
    'plum',
    '梅',
    Color(0xFF8E24AA),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF81249C),
      container: Color(0xFFFAD8FF),
      onContainer: Color(0xFF310040),
      surface: Color(0xFFF8F3FA),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFEFAFFF),
      container: Color(0xFF670082),
      onContainer: Color(0xFFFAD8FF),
      onPrimary: Color(0xFF4F0065),
      surface: Color(0xFF140E16),
      card: Color(0xFF201723),
    ),
  ),
  ThemeSeed(
    'violet',
    '紫',
    Color(0xFF6750A4),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF6750A4),
      container: Color(0xFFEADDFF),
      onContainer: Color(0xFF21005D),
      surface: Color(0xFFF6F4FA),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFD0BCFF),
      container: Color(0xFF4F378B),
      onContainer: Color(0xFFEADDFF),
      onPrimary: Color(0xFF381E72),
      surface: Color(0xFF121017),
      card: Color(0xFF1D1A25),
    ),
  ),
  ThemeSeed(
    'indigo',
    '靛',
    Color(0xFF3949AB),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF3B4DA8),
      container: Color(0xFFDDE1FF),
      onContainer: Color(0xFF00115A),
      surface: Color(0xFFF3F4FA),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFB8C4FF),
      container: Color(0xFF24378F),
      onContainer: Color(0xFFDDE1FF),
      onPrimary: Color(0xFF0E2478),
      surface: Color(0xFF0E1018),
      card: Color(0xFF181B27),
    ),
  ),
  ThemeSeed(
    'sky',
    '浅蓝',
    Color(0xFF4FA3E3),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF1E6495),
      container: Color(0xFFCEE5FF),
      onContainer: Color(0xFF001D33),
      surface: Color(0xFFF2F6FA),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFF93CCFF),
      container: Color(0xFF004B76),
      onContainer: Color(0xFFCEE5FF),
      onPrimary: Color(0xFF003353),
      surface: Color(0xFF0D1217),
      card: Color(0xFF161F27),
    ),
  ),
  ThemeSeed(
    'teal',
    '青',
    Color(0xFF00897B),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF006B60),
      container: Color(0xFF9CF2E4),
      onContainer: Color(0xFF00201C),
      surface: Color(0xFFF1F7F6),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFF7FD6C8),
      container: Color(0xFF005048),
      onContainer: Color(0xFF9CF2E4),
      onPrimary: Color(0xFF003731),
      surface: Color(0xFF0C1413),
      card: Color(0xFF152120),
    ),
  ),
  ThemeSeed(
    'green',
    '绿',
    Color(0xFF2E7D32),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF2D6B2F),
      container: Color(0xFFB1F1B0),
      onContainer: Color(0xFF002204),
      surface: Color(0xFFF2F7F2),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFF95D596),
      container: Color(0xFF125219),
      onContainer: Color(0xFFB1F1B0),
      onPrimary: Color(0xFF00390B),
      surface: Color(0xFF0D140E),
      card: Color(0xFF172118),
    ),
  ),
  ThemeSeed(
    'brown',
    '棕',
    Color(0xFF795548),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF755346),
      container: Color(0xFFFFDBD0),
      onContainer: Color(0xFF2B150E),
      surface: Color(0xFFF7F4F2),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFE6BDB0),
      container: Color(0xFF5C3D32),
      onContainer: Color(0xFFFFDBD0),
      onPrimary: Color(0xFF43281F),
      surface: Color(0xFF141110),
      card: Color(0xFF211C1A),
    ),
  ),
  ThemeSeed(
    'grey',
    '灰',
    Color(0xFF607D8B),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF496370),
      container: Color(0xFFCDE6F4),
      onContainer: Color(0xFF051F2A),
      surface: Color(0xFFF3F5F7),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFB1CBD8),
      container: Color(0xFF324B57),
      onContainer: Color(0xFFCDE6F4),
      onPrimary: Color(0xFF1C3440),
      surface: Color(0xFF0F1315),
      card: Color(0xFF192023),
    ),
  ),
  ThemeSeed(
    'sakura',
    '樱浅粉',
    Color(0xFFF5A9C1),
    lightColors: ThemePaletteColors(
      primary: Color(0xFFA84467),
      container: Color(0xFFFFDCE7),
      onContainer: Color(0xFF420B20),
      surface: Color(0xFFFCF5F7),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFFB5CD),
      container: Color(0xFF7A2949),
      onContainer: Color(0xFFFFDCE7),
      onPrimary: Color(0xFF5D1532),
      surface: Color(0xFF181114),
      card: Color(0xFF241A1E),
    ),
  ),
  ThemeSeed(
    'peach',
    '蜜桃粉',
    Color(0xFFF4A698),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF9C483A),
      container: Color(0xFFFFDFD8),
      onContainer: Color(0xFF3D120A),
      surface: Color(0xFFFCF6F4),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFFFB8AA),
      container: Color(0xFF762E22),
      onContainer: Color(0xFFFFDFD8),
      onPrimary: Color(0xFF581D13),
      surface: Color(0xFF181110),
      card: Color(0xFF241B19),
    ),
  ),
  ThemeSeed(
    'lilac',
    '淡丁香',
    Color(0xFFC2A6E8),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF6B4E9E),
      container: Color(0xFFEFE3FF),
      onContainer: Color(0xFF240E4B),
      surface: Color(0xFFF8F5FC),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFD8C2FF),
      container: Color(0xFF513782),
      onContainer: Color(0xFFEFE3FF),
      onPrimary: Color(0xFF3B2069),
      surface: Color(0xFF131018),
      card: Color(0xFF1F1A27),
    ),
  ),
  ThemeSeed(
    'ice',
    '冰雾蓝',
    Color(0xFF7EC8E3),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF196883),
      container: Color(0xFFD2F0FB),
      onContainer: Color(0xFF00202B),
      surface: Color(0xFFF3F9FB),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFF8FD6F0),
      container: Color(0xFF004E66),
      onContainer: Color(0xFFD2F0FB),
      onPrimary: Color(0xFF003647),
      surface: Color(0xFF0C1417),
      card: Color(0xFF152126),
    ),
  ),
  ThemeSeed(
    'mint',
    '薄荷青',
    Color(0xFF68C7A5),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF0D6D52),
      container: Color(0xFFC9F2E2),
      onContainer: Color(0xFF002116),
      surface: Color(0xFFF2F9F6),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFF82DBB9),
      container: Color(0xFF00513B),
      onContainer: Color(0xFFC9F2E2),
      onPrimary: Color(0xFF003828),
      surface: Color(0xFF0B1512),
      card: Color(0xFF15221D),
    ),
  ),
  ThemeSeed(
    'latte',
    '奶茶杏',
    Color(0xFFD6AC8E),
    lightColors: ThemePaletteColors(
      primary: Color(0xFF7E5438),
      container: Color(0xFFF8E2D2),
      onContainer: Color(0xFF2E1606),
      surface: Color(0xFFFAF6F2),
    ),
    darkColors: ThemePaletteColors(
      primary: Color(0xFFE9C1A4),
      container: Color(0xFF613D24),
      onContainer: Color(0xFFF8E2D2),
      onPrimary: Color(0xFF472812),
      surface: Color(0xFF15120F),
      card: Color(0xFF221D18),
    ),
  ),
];
