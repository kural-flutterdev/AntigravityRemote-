import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Authentic Google Material 3 semantic color tokens + Google 4-color accents
/// for both Light (Gmail/Drive/Gemini crisp white + #F0F4F9) and Dark (#131314/#1E1F20).
@immutable
class GoogleColors extends ThemeExtension<GoogleColors> {
  final Color blue;
  final Color red;
  final Color yellow;
  final Color green;
  final Color blueContainer;
  final Color redContainer;
  final Color yellowContainer;
  final Color greenContainer;
  final Color codeBg;

  const GoogleColors({
    required this.blue,
    required this.red,
    required this.yellow,
    required this.green,
    required this.blueContainer,
    required this.redContainer,
    required this.yellowContainer,
    required this.greenContainer,
    required this.codeBg,
  });

  static const light = GoogleColors(
    blue: Color(0xFF0B57D0),
    red: Color(0xFFD93025),
    yellow: Color(0xFFE37400),
    green: Color(0xFF1E8E3E),
    blueContainer: Color(0xFFD3E3FD),
    redContainer: Color(0xFFFCE8E6),
    yellowContainer: Color(0xFFFEF7E0),
    greenContainer: Color(0xFFE6F4EA),
    codeBg: Color(0xFFF0F4F9),
  );

  static const dark = GoogleColors(
    blue: Color(0xFFA8C7FA),
    red: Color(0xFFF28B82),
    yellow: Color(0xFFFDD663),
    green: Color(0xFF81C995),
    blueContainer: Color(0xFF0842A0),
    redContainer: Color(0xFF5C1916),
    yellowContainer: Color(0xFF4A3700),
    greenContainer: Color(0xFF0F5223),
    codeBg: Color(0xFF0E0E0E),
  );

  @override
  GoogleColors copyWith({
    Color? blue,
    Color? red,
    Color? yellow,
    Color? green,
    Color? blueContainer,
    Color? redContainer,
    Color? yellowContainer,
    Color? greenContainer,
    Color? codeBg,
  }) {
    return GoogleColors(
      blue: blue ?? this.blue,
      red: red ?? this.red,
      yellow: yellow ?? this.yellow,
      green: green ?? this.green,
      blueContainer: blueContainer ?? this.blueContainer,
      redContainer: redContainer ?? this.redContainer,
      yellowContainer: yellowContainer ?? this.yellowContainer,
      greenContainer: greenContainer ?? this.greenContainer,
      codeBg: codeBg ?? this.codeBg,
    );
  }

  @override
  GoogleColors lerp(ThemeExtension<GoogleColors>? other, double t) {
    if (other is! GoogleColors) return this;
    return GoogleColors(
      blue: Color.lerp(blue, other.blue, t)!,
      red: Color.lerp(red, other.red, t)!,
      yellow: Color.lerp(yellow, other.yellow, t)!,
      green: Color.lerp(green, other.green, t)!,
      blueContainer: Color.lerp(blueContainer, other.blueContainer, t)!,
      redContainer: Color.lerp(redContainer, other.redContainer, t)!,
      yellowContainer: Color.lerp(yellowContainer, other.yellowContainer, t)!,
      greenContainer: Color.lerp(greenContainer, other.greenContainer, t)!,
      codeBg: Color.lerp(codeBg, other.codeBg, t)!,
    );
  }
}

extension GoogleThemeContext on BuildContext {
  ColorScheme get cs => Theme.of(this).colorScheme;
  TextTheme get tt => Theme.of(this).textTheme;
  GoogleColors get google =>
      Theme.of(this).extension<GoogleColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? GoogleColors.dark
          : GoogleColors.light);
}

class GoogleBrand {
  static const blue = Color(0xFF4285F4);
  static const red = Color(0xFFEA4335);
  static const yellow = Color(0xFFFBBC04);
  static const green = Color(0xFF34A853);
}

/// Signature subtle 4-color Google pill dots.
class GoogleFourDotMark extends StatelessWidget {
  final double size;
  final double spacing;

  const GoogleFourDotMark({super.key, this.size = 6, this.spacing = 4});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _dot(GoogleBrand.blue),
        SizedBox(width: spacing),
        _dot(GoogleBrand.red),
        SizedBox(width: spacing),
        _dot(GoogleBrand.yellow),
        SizedBox(width: spacing),
        _dot(GoogleBrand.green),
      ],
    );
  }

  Widget _dot(Color color) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

class AppTheme {
  static ThemeData light() {
    const scheme = ColorScheme(
      brightness: Brightness.light,
      primary: Color(0xFF0B57D0),
      onPrimary: Color(0xFFFFFFFF),
      primaryContainer: Color(0xFFD3E3FD),
      onPrimaryContainer: Color(0xFF041E49),
      secondary: Color(0xFF00639B),
      onSecondary: Color(0xFFFFFFFF),
      secondaryContainer: Color(0xFFC2E7FF),
      onSecondaryContainer: Color(0xFF001D35),
      tertiary: Color(0xFF146C2E),
      onTertiary: Color(0xFFFFFFFF),
      tertiaryContainer: Color(0xFFC4EED0),
      onTertiaryContainer: Color(0xFF072711),
      error: Color(0xFFB3261E),
      onError: Color(0xFFFFFFFF),
      errorContainer: Color(0xFFF9DEDC),
      onErrorContainer: Color(0xFF410E0B),
      surface: Color(0xFFFFFFFF),
      onSurface: Color(0xFF1F1F1F),
      surfaceContainerLowest: Color(0xFFFFFFFF),
      surfaceContainerLow: Color(0xFFF8FAFD),
      surfaceContainer: Color(0xFFF0F4F9),
      surfaceContainerHigh: Color(0xFFE9EEF6),
      surfaceContainerHighest: Color(0xFFDDE3EA),
      onSurfaceVariant: Color(0xFF444746),
      outline: Color(0xFF747775),
      outlineVariant: Color(0xFFC4C7C5),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFF303030),
      onInverseSurface: Color(0xFFF2F2F2),
      inversePrimary: Color(0xFFA8C7FA),
    );

    return _buildTheme(scheme, GoogleColors.light, isDark: false);
  }

  static ThemeData dark() {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: Color(0xFFA8C7FA),
      onPrimary: Color(0xFF062E6F),
      primaryContainer: Color(0xFF0842A0),
      onPrimaryContainer: Color(0xFFD3E3FD),
      secondary: Color(0xFF7FCFFF),
      onSecondary: Color(0xFF003355),
      secondaryContainer: Color(0xFF004A77),
      onSecondaryContainer: Color(0xFFC2E7FF),
      tertiary: Color(0xFF6DD58C),
      onTertiary: Color(0xFF0A3818),
      tertiaryContainer: Color(0xFF0F5223),
      onTertiaryContainer: Color(0xFFC4EED0),
      error: Color(0xFFF2B8B5),
      onError: Color(0xFF601410),
      errorContainer: Color(0xFF8C1D18),
      onErrorContainer: Color(0xFFF9DEDC),
      surface: Color(0xFF131314),
      onSurface: Color(0xFFE3E3E3),
      surfaceContainerLowest: Color(0xFF0E0E0E),
      surfaceContainerLow: Color(0xFF1B1C1D),
      surfaceContainer: Color(0xFF1E1F20),
      surfaceContainerHigh: Color(0xFF282A2C),
      surfaceContainerHighest: Color(0xFF333537),
      onSurfaceVariant: Color(0xFFC4C7C5),
      outline: Color(0xFF8E918F),
      outlineVariant: Color(0xFF444746),
      shadow: Color(0xFF000000),
      scrim: Color(0xFF000000),
      inverseSurface: Color(0xFFE3E3E3),
      onInverseSurface: Color(0xFF303030),
      inversePrimary: Color(0xFF0B57D0),
    );

    return _buildTheme(scheme, GoogleColors.dark, isDark: true);
  }

  static ThemeData _buildTheme(
    ColorScheme scheme,
    GoogleColors google, {
    required bool isDark,
  }) {
    return ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      dividerColor: scheme.outlineVariant.withValues(alpha: 0.6),
      extensions: [google],
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: isDark ? 0.35 : 0.45),
            width: 0.8,
          ),
        ),
        margin: EdgeInsets.zero,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w500,
          letterSpacing: -0.2,
        ),
        systemOverlayStyle: SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: scheme.surfaceContainer,
          systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 74,
        backgroundColor: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.secondaryContainer,
        elevation: 0,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
            size: 24,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
          );
        }),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13.5),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: scheme.outline),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        selectedColor: scheme.secondaryContainer,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.8)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: scheme.onSurface,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: scheme.onSecondaryContainer,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.secondaryContainer;
            }
            return Colors.transparent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return scheme.onSecondaryContainer;
            }
            return scheme.onSurfaceVariant;
          }),
          side: WidgetStatePropertyAll(
            BorderSide(color: scheme.outlineVariant),
          ),
        ),
      ),
    );
  }
}

Color projectAccentColor(
  String nameOrId, {
  Brightness brightness = Brightness.light,
}) {
  const lightPalette = [
    Color(0xFF1A73E8), // Google Blue
    Color(0xFF1E8E3E), // Google Green
    Color(0xFFE37400), // Google Yellow-Orange
    Color(0xFF9334E6), // Google Purple
    Color(0xFFD93025), // Google Red
    Color(0xFF00897B), // Google Teal
    Color(0xFF3949AB), // Google Indigo
  ];
  const darkPalette = [
    Color(0xFF8AB4F8),
    Color(0xFF81C995),
    Color(0xFFFDD663),
    Color(0xFFC58AF9),
    Color(0xFFF28B82),
    Color(0xFF78D9EC),
    Color(0xFF9AA0A6),
  ];
  var hash = 0;
  for (final code in nameOrId.codeUnits) {
    hash = (hash * 31 + code) & 0x7FFFFFFF;
  }
  final palette = brightness == Brightness.dark ? darkPalette : lightPalette;
  return palette[hash % palette.length];
}

String projectMonogram(String name) {
  final cleaned = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9]+'), ' ').trim();
  if (cleaned.isEmpty) return 'AG';
  final parts = cleaned.split(RegExp(r'\s+'));
  if (parts.length >= 2) {
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }
  return cleaned.substring(0, cleaned.length >= 2 ? 2 : 1).toUpperCase();
}
