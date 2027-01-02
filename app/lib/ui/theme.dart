// Material Design 3 design tokens and theme (dark-first).
//
// References (m3.material.io):
//  - Color roles: primary / secondary / tertiary / error / surface + the five
//    surface container roles (Lowest → Highest) used to separate regions by tone
//    instead of stacking borders.
//  - Accessibility: body text ≥ 4.5:1 on its surface; large display text ≥ 3:1.
//  - Layout: 4 / 8 / 16 / 24 dp spacing scale; shape scale 12 / 16 / 24 dp.
//  - Touch: minimum target 48 × 48 dp.
//
// The dark scheme is tuned for a dim worship room: near-black OLED surfaces
// (low glare) with warm amber `primary`, cool sky `tertiary` (pending jumps) and
// a soft red `error`.
import 'package:flutter/material.dart';

/// 4 / 8 / 16 / 24 dp spacing scale.
abstract final class Spacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
}

/// M3 shape scale: 12 / 16 / 24 dp (+ full pill).
abstract final class Radii {
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double full = 999;
}

/// Sizes shared by every interactive control.
abstract final class Sizes {
  /// Minimum touch target (M3 accessibility).
  static const double minTouchTarget = 48;
}

/// Dark M3 tokens — near-black surface ramp with clear accent roles.
abstract final class DarkTokens {
  // Surface roles (deep dark, low glare on OLED).
  static const surface = Color(0xFF07080C);
  static const surfaceContainerLowest = Color(0xFF07080C);
  static const surfaceContainerLow = Color(0xFF0E1017);
  static const surfaceContainer = Color(0xFF151822);
  static const surfaceContainerHigh = Color(0xFF1D212D);
  static const surfaceContainerHighest = Color(0xFF262B39);
  static const onSurface = Color(0xFFF2F1EC);
  static const onSurfaceVariant = Color(0xFFB4B7C4);
  static const outline = Color(0xFF737A8F);
  static const outlineVariant = Color(0xFF2E3342);

  // Primary — warm amber light (chords, play, selected).
  static const primary = Color(0xFFFFD36B);
  static const onPrimary = Color(0xFF2B1F00);
  static const primaryContainer = Color(0xFF5C4500);
  static const onPrimaryContainer = Color(0xFFFFE4A8);

  // Secondary — neutral slate.
  static const secondary = Color(0xFFC3C8DC);
  static const onSecondary = Color(0xFF2A2E3D);
  static const secondaryContainer = Color(0xFF333B50);
  static const onSecondaryContainer = Color(0xFFDEE3F5);

  // Tertiary — cool sky (pending / armed).
  static const tertiary = Color(0xFF56D0FF);
  static const onTertiary = Color(0xFF003547);
  static const tertiaryContainer = Color(0xFF0C4A61);
  static const onTertiaryContainer = Color(0xFFC4E8FF);

  // Error.
  static const error = Color(0xFFFF8A7A);
  static const onError = Color(0xFF3B0904);
  static const errorContainer = Color(0xFF5F1D14);
  static const onErrorContainer = Color(0xFFFFDAD4);

  // Inverse (snackbars).
  static const inverseSurface = Color(0xFFE9E9EF);
  static const onInverseSurface = Color(0xFF1B1D24);
  static const inversePrimary = Color(0xFF7A5B00);

  // App-specific extras (not M3 roles).
  static const success = Color(0xFF5FE38F);
  static const onSuccess = Color(0xFF06301A);
  static const nowCell = Color(0xFFC9CCD6);
  static const faint = Color(0xFF9297A8);
  static const onFill = Color(0xFF0E0F14);
}

/// Light M3 tokens — same roles and accent meanings on warm paper white.
abstract final class LightTokens {
  static const surface = Color(0xFFF6F4EF);
  static const surfaceContainerLowest = Color(0xFFFFFFFF);
  static const surfaceContainerLow = Color(0xFFFBFAF5);
  static const surfaceContainer = Color(0xFFF6F4EF);
  static const surfaceContainerHigh = Color(0xFFEFECE4);
  static const surfaceContainerHighest = Color(0xFFE6E2D8);
  static const onSurface = Color(0xFF1B1C22);
  static const onSurfaceVariant = Color(0xFF55576A);
  static const outline = Color(0xFF77747A);
  static const outlineVariant = Color(0xFFD9D5CC);

  static const primary = Color(0xFF8A5300);
  static const onPrimary = Color(0xFFFFFFFF);
  static const primaryContainer = Color(0xFFFFDF9E);
  static const onPrimaryContainer = Color(0xFF3A2800);

  static const secondary = Color(0xFF6B6151);
  static const onSecondary = Color(0xFFFFFFFF);
  static const secondaryContainer = Color(0xFFF0E4CE);
  static const onSecondaryContainer = Color(0xFF251A00);

  static const tertiary = Color(0xFF00658A);
  static const onTertiary = Color(0xFFFFFFFF);
  static const tertiaryContainer = Color(0xFFBFE9FF);
  static const onTertiaryContainer = Color(0xFF001E2B);

  static const error = Color(0xFFB3261E);
  static const onError = Color(0xFFFFFFFF);
  static const errorContainer = Color(0xFFFFDAD6);
  static const onErrorContainer = Color(0xFF410002);

  static const inverseSurface = Color(0xFF2F3033);
  static const onInverseSurface = Color(0xFFF1F0F4);
  static const inversePrimary = Color(0xFFFFD36B);

  static const success = Color(0xFF1B6E3C);
  static const onSuccess = Color(0xFFFFFFFF);
  static const nowCell = Color(0xFF3A3D4A);
  static const faint = Color(0xFF8A8D9C);
  static const onFill = Color(0xFFFFFFFF);
}

ColorScheme darkColorScheme() =>
    ColorScheme.fromSeed(
      seedColor: DarkTokens.primary,
      brightness: Brightness.dark,
    ).copyWith(
      primary: DarkTokens.primary,
      onPrimary: DarkTokens.onPrimary,
      primaryContainer: DarkTokens.primaryContainer,
      onPrimaryContainer: DarkTokens.onPrimaryContainer,
      secondary: DarkTokens.secondary,
      onSecondary: DarkTokens.onSecondary,
      secondaryContainer: DarkTokens.secondaryContainer,
      onSecondaryContainer: DarkTokens.onSecondaryContainer,
      tertiary: DarkTokens.tertiary,
      onTertiary: DarkTokens.onTertiary,
      tertiaryContainer: DarkTokens.tertiaryContainer,
      onTertiaryContainer: DarkTokens.onTertiaryContainer,
      error: DarkTokens.error,
      onError: DarkTokens.onError,
      errorContainer: DarkTokens.errorContainer,
      onErrorContainer: DarkTokens.onErrorContainer,
      surface: DarkTokens.surface,
      onSurface: DarkTokens.onSurface,
      onSurfaceVariant: DarkTokens.onSurfaceVariant,
      surfaceContainerLowest: DarkTokens.surfaceContainerLowest,
      surfaceContainerLow: DarkTokens.surfaceContainerLow,
      surfaceContainer: DarkTokens.surfaceContainer,
      surfaceContainerHigh: DarkTokens.surfaceContainerHigh,
      surfaceContainerHighest: DarkTokens.surfaceContainerHighest,
      outline: DarkTokens.outline,
      outlineVariant: DarkTokens.outlineVariant,
      inverseSurface: DarkTokens.inverseSurface,
      onInverseSurface: DarkTokens.onInverseSurface,
      inversePrimary: DarkTokens.inversePrimary,
      surfaceTint: Colors.transparent,
      surfaceDim: DarkTokens.surfaceContainerLowest,
      surfaceBright: DarkTokens.surfaceContainerHighest,
    );

ColorScheme lightColorScheme() =>
    ColorScheme.fromSeed(
      seedColor: LightTokens.primary,
      brightness: Brightness.light,
    ).copyWith(
      primary: LightTokens.primary,
      onPrimary: LightTokens.onPrimary,
      primaryContainer: LightTokens.primaryContainer,
      onPrimaryContainer: LightTokens.onPrimaryContainer,
      secondary: LightTokens.secondary,
      onSecondary: LightTokens.onSecondary,
      secondaryContainer: LightTokens.secondaryContainer,
      onSecondaryContainer: LightTokens.onSecondaryContainer,
      tertiary: LightTokens.tertiary,
      onTertiary: LightTokens.onTertiary,
      tertiaryContainer: LightTokens.tertiaryContainer,
      onTertiaryContainer: LightTokens.onTertiaryContainer,
      error: LightTokens.error,
      onError: LightTokens.onError,
      errorContainer: LightTokens.errorContainer,
      onErrorContainer: LightTokens.onErrorContainer,
      surface: LightTokens.surface,
      onSurface: LightTokens.onSurface,
      onSurfaceVariant: LightTokens.onSurfaceVariant,
      surfaceContainerLowest: LightTokens.surfaceContainerLowest,
      surfaceContainerLow: LightTokens.surfaceContainerLow,
      surfaceContainer: LightTokens.surfaceContainer,
      surfaceContainerHigh: LightTokens.surfaceContainerHigh,
      surfaceContainerHighest: LightTokens.surfaceContainerHighest,
      outline: LightTokens.outline,
      outlineVariant: LightTokens.outlineVariant,
      inverseSurface: LightTokens.inverseSurface,
      onInverseSurface: LightTokens.onInverseSurface,
      inversePrimary: LightTokens.inversePrimary,
      surfaceTint: Colors.transparent,
      surfaceDim: LightTokens.surfaceContainerHigh,
      surfaceBright: LightTokens.surfaceContainerLowest,
    );

/// Builds the app theme (M3) from a [scheme]: dark by default, light on request.
/// Typography numbers use tabular figures everywhere they are rendered with
/// `fontFeatures: Palette.tabular`.
ThemeData buildAppTheme(ColorScheme scheme, {required bool light}) {
  final base = ThemeData(colorScheme: scheme, useMaterial3: true);
  final onSurface = scheme.onSurface;
  final onSurfaceVariant = scheme.onSurfaceVariant;
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    textTheme: base.textTheme.apply(
      bodyColor: onSurface,
      displayColor: onSurface,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      modalBackgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: onSurfaceVariant,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: base.textTheme.titleLarge?.copyWith(color: onSurface),
      contentTextStyle: base.textTheme.bodyMedium?.copyWith(
        color: onSurfaceVariant,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(color: scheme.onInverseSurface),
      behavior: SnackBarBehavior.floating,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.surfaceContainerHighest,
      thumbColor: scheme.primary,
      overlayColor: scheme.primary.withValues(alpha: 0.12),
      trackHeight: 4,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
    ),
    // Selector: la opción elegida es un relleno tonal con su texto «on».
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(
          Size(Sizes.minTouchTarget, Sizes.minTouchTarget),
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? scheme.primaryContainer
              : scheme.surfaceContainerHigh,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled)
              ? scheme.onSurface.withValues(alpha: 0.38)
              : s.contains(WidgetState.selected)
              ? scheme.onPrimaryContainer
              : onSurface,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
      ),
    ),
    // Chips: 48 dp touch target, tonal selected state, 12 dp corners.
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      selectedColor: scheme.primaryContainer,
      disabledColor: scheme.surfaceContainerLow,
      side: BorderSide(color: scheme.outlineVariant),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Radii.sm),
      ),
      elevation: 0,
      pressElevation: 0,
      showCheckmark: true,
      labelStyle: TextStyle(color: onSurface, fontWeight: FontWeight.w700),
      secondaryLabelStyle: TextStyle(
        color: scheme.onPrimaryContainer,
        fontWeight: FontWeight.w800,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(
          Size(Sizes.minTouchTarget, Sizes.minTouchTarget),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(
          Size(Sizes.minTouchTarget, Sizes.minTouchTarget),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.md)),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(
          Size(Sizes.minTouchTarget, Sizes.minTouchTarget),
        ),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.sm)),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(
          Size(Sizes.minTouchTarget, Sizes.minTouchTarget),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.sm)),
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? scheme.onPrimary
            : scheme.outline,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.surfaceContainerHighest,
      ),
      trackOutlineColor: WidgetStatePropertyAll(scheme.outline),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: onSurfaceVariant,
      textColor: onSurface,
      minTileHeight: Sizes.minTouchTarget,
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: 0.35),
      selectionHandleColor: scheme.primary,
    ),
    tabBarTheme: TabBarThemeData(
      dividerColor: Colors.transparent,
      labelColor: scheme.onPrimary,
      unselectedLabelColor: onSurfaceVariant,
    ),
  );
}
