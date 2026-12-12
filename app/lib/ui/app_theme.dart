import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Connect colors for a Telegram-inspired Android interface.
/// Material roles keep light and dark presentation consistent across screens.
abstract final class AppTokens {
  static const lightBg = Color(0xFFF1F3F5);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightSurface2 = Color(0xFFF0F2F5);
  static const lightSurface3 = Color(0xFFE4E9EE);
  static const lightText = Color(0xFF202B36);
  static const lightText2 = Color(0xFF5F6F7C);
  static const lightText3 = Color(0xFF9AA8B5);
  static const lightSeparator = Color(0xFFE6EBEF);
  static const lightAccent = Color(0xFF1F70B5);
  static const lightAccentSoft = Color(0xFFE6F2FD);
  static const lightCall = Color(0xFF229760);
  static const lightEnd = Color(0xFFD53B3B);

  static const darkBg = Color(0xFF0A0A0A);
  static const darkSurface = Color(0xFF171717);
  static const darkSurface2 = Color(0xFF171717);
  static const darkSurface3 = Color(0xFF171717);
  static const darkText = Color(0xFFFAFAFA);
  static const darkText2 = Color(0xFFB3B3B3);
  static const darkText3 = Color(0xFF858585);
  static const darkSeparator = Color(0xFF2A2A2A);
  static const darkAccent = Color(0xFF6AB3F3);
  static const darkAccentSoft = Color(0xFF252525);
  static const darkCall = Color(0xFF5CCF9A);
  static const darkEnd = Color(0xFFFF6B6B);

  /// Avatar background/foreground pairs, light then dark.
  static const avatarLight = [
    (Color(0xFFDFF3E7), Color(0xFF0B6B3A)),
    (Color(0xFFFBEBD6), Color(0xFF8A4B08)),
    (Color(0xFFECE7FB), Color(0xFF5A3FB0)),
    (Color(0xFFDDEBFA), Color(0xFF1F5E9E)),
    (Color(0xFFFBE2E6), Color(0xFFA3243B)),
  ];
  static const avatarDark = [
    (Color(0xFF12301F), Color(0xFF7EE2A8)),
    (Color(0xFF3A2810), Color(0xFFF5C27A)),
    (Color(0xFF261E45), Color(0xFFB9A6FF)),
    (Color(0xFF13283F), Color(0xFF8EC1FF)),
    (Color(0xFF3D1820), Color(0xFFFF9DAE)),
  ];

  /// The call screens keep their own night palette in both themes.
  static const callTop = Color(0xFF24394D);
  static const callBottom = Color(0xFF0A1017);
  static const callGlow = Color(0xFF3B8BFF);
}

abstract final class AppTheme {
  static const callColor = AppTokens.lightCall;
  static const endColor = AppTokens.darkEnd;
  // Use Android's native Roboto; retain bundled Inter for other platforms.
  static String get fontFamily => switch (defaultTargetPlatform) {
    TargetPlatform.android => 'Roboto',
    TargetPlatform.iOS || TargetPlatform.macOS => '.SF Pro Text',
    _ => 'Inter',
  };
  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static (Color, Color) avatarColors(BuildContext context, int tint) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tones = dark ? AppTokens.avatarDark : AppTokens.avatarLight;
    return tones[tint.abs() % tones.length];
  }

  static ThemeData _build(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final bg = dark ? AppTokens.darkBg : AppTokens.lightBg;
    final card = dark ? AppTokens.darkSurface : AppTokens.lightSurface;
    final surface2 = dark ? AppTokens.darkSurface2 : AppTokens.lightSurface2;
    final surface3 = dark ? AppTokens.darkSurface3 : AppTokens.lightSurface3;
    final text = dark ? AppTokens.darkText : AppTokens.lightText;
    final text2 = dark ? AppTokens.darkText2 : AppTokens.lightText2;
    final text3 = dark ? AppTokens.darkText3 : AppTokens.lightText3;
    final separator = dark ? AppTokens.darkSeparator : AppTokens.lightSeparator;
    final accent = dark ? AppTokens.darkAccent : AppTokens.lightAccent;
    final accentSoft = dark
        ? AppTokens.darkAccentSoft
        : AppTokens.lightAccentSoft;
    final end = dark ? AppTokens.darkEnd : AppTokens.lightEnd;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: accent,
      onPrimary: dark ? AppTokens.darkBg : Colors.white,
      primaryContainer: accentSoft,
      onPrimaryContainer: accent,
      secondary: accent,
      onSecondary: dark ? AppTokens.darkBg : Colors.white,
      secondaryContainer: accentSoft,
      onSecondaryContainer: text,
      tertiary: dark ? AppTokens.darkCall : AppTokens.lightCall,
      onTertiary: Colors.white,
      error: end,
      onError: Colors.white,
      errorContainer: end.withValues(alpha: .14),
      onErrorContainer: end,
      surface: bg,
      onSurface: text,
      onSurfaceVariant: text2,
      surfaceDim: bg,
      surfaceBright: card,
      surfaceContainerLowest: card,
      surfaceContainerLow: card,
      surfaceContainer: card,
      surfaceContainerHigh: surface2,
      surfaceContainerHighest: surface3,
      outline: text3,
      outlineVariant: separator,
      inverseSurface: text,
      onInverseSurface: bg,
      inversePrimary: accentSoft,
      shadow: Colors.black,
      scrim: Colors.black,
      surfaceTint: Colors.transparent,
    );
    TextStyle style(double size, double height, FontWeight weight) => TextStyle(
      fontFamily: fontFamily,
      fontSize: size,
      height: height / size,
      fontWeight: weight,
      letterSpacing: 0,
    );
    final textTheme = TextTheme(
      displaySmall: style(40, 48, FontWeight.w300),
      headlineLarge: style(28, 36, FontWeight.w500),
      headlineMedium: style(24, 30, FontWeight.w500),
      headlineSmall: style(20, 26, FontWeight.w500),
      titleLarge: style(20, 26, FontWeight.w500),
      titleMedium: style(16, 22, FontWeight.w500),
      titleSmall: style(14, 20, FontWeight.w500),
      bodyLarge: style(16, 22, FontWeight.w400),
      bodyMedium: style(14, 20, FontWeight.w400),
      bodySmall: style(12, 18, FontWeight.w400),
      labelLarge: style(15, 20, FontWeight.w500),
      labelMedium: style(12, 16, FontWeight.w500),
      labelSmall: style(13, 18, FontWeight.w500),
    ).apply(bodyColor: text, displayColor: text);
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide.none,
    );
    return ThemeData(
      useMaterial3: true,
      splashFactory: InkRipple.splashFactory,
      splashColor: accent.withValues(alpha: .12),
      highlightColor: Colors.transparent,
      hoverColor: accent.withValues(alpha: .04),
      focusColor: accent.withValues(alpha: .10),
      brightness: brightness,
      fontFamily: fontFamily,
      colorScheme: scheme,
      textTheme: textTheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      dividerColor: separator,
      appBarTheme: AppBarTheme(
        backgroundColor: card,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 4,
        titleTextStyle: textTheme.headlineSmall,
        iconTheme: IconThemeData(color: accent, size: 24),
        actionsIconTheme: IconThemeData(color: accent, size: 24),
        systemOverlayStyle: overlay(brightness, card),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: accent,
        foregroundColor: scheme.onPrimary,
        elevation: 2,
        focusElevation: 2,
        hoverElevation: 3,
        highlightElevation: 2,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 52),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: buttonShape,
          textStyle: textTheme.titleMedium,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accent,
          minimumSize: const Size(64, 52),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          shape: buttonShape,
          side: BorderSide(color: separator),
          textStyle: textTheme.titleMedium,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accent,
          minimumSize: const Size(48, 44),
          shape: buttonShape,
          textStyle: textTheme.titleSmall,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: text),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
        titleTextStyle: textTheme.bodyLarge,
        subtitleTextStyle: textTheme.bodySmall?.copyWith(color: text2),
        leadingAndTrailingTextStyle: textTheme.bodyMedium?.copyWith(
          color: text2,
        ),
        iconColor: text2,
        minVerticalPadding: 12,
        minLeadingWidth: 24,
        horizontalTitleGap: 16,
      ),
      expansionTileTheme: ExpansionTileThemeData(
        shape: const Border(),
        collapsedShape: const Border(),
        iconColor: text2,
        collapsedIconColor: text2,
        textColor: text,
        collapsedTextColor: text,
      ),
      dividerTheme: DividerThemeData(color: separator, thickness: 1, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        floatingLabelBehavior: FloatingLabelBehavior.always,
        filled: true,
        fillColor: card,
        hintStyle: textTheme.bodyLarge?.copyWith(color: text2),
        prefixIconColor: text2,
        suffixIconColor: text2,
        border: fieldBorder,
        enabledBorder: fieldBorder,
        disabledBorder: fieldBorder,
        focusedBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: accent, width: 2),
        ),
        errorBorder: fieldBorder.copyWith(borderSide: BorderSide(color: end)),
        focusedErrorBorder: fieldBorder.copyWith(
          borderSide: BorderSide(color: end, width: 2),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionHandleColor: accent,
        selectionColor: accent.withValues(alpha: .25),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
      bannerTheme: MaterialBannerThemeData(
        backgroundColor: accentSoft,
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: text),
        dividerColor: Colors.transparent,
        padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 12, 4),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: textTheme.bodyLarge,
        elevation: 4,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: dark ? card : text,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: dark ? text : bg,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        titleTextStyle: textTheme.headlineSmall,
        contentTextStyle: textTheme.bodyMedium?.copyWith(color: text2),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: card,
        modalBackgroundColor: card,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: text3,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }

  /// Status and navigation bar icons that stay readable on [background].
  static SystemUiOverlayStyle overlay(Brightness brightness, Color background) {
    final dark = brightness == Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: brightness,
      systemNavigationBarColor: background,
      systemNavigationBarIconBrightness: dark
          ? Brightness.light
          : Brightness.dark,
    );
  }
}
