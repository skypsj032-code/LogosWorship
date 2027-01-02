// Material Design 3 토큰·테마 검증: surface container 5단계 역할, 본문 4.5:1 대비,
// 4/8/16/24 간격·12/16/24 모서리·48dp 최소 터치 상수, ThemeData M3 설정.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/ui/palette.dart';
import 'package:open_stems/ui/theme.dart';

double _channel(double c) =>
    c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  final hi = math.max(la, lb), lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

List<Color> _containers(ColorScheme s) => [
  s.surfaceContainerLowest,
  s.surfaceContainerLow,
  s.surfaceContainer,
  s.surfaceContainerHigh,
  s.surfaceContainerHighest,
];

void _expectReadable(Color fg, Color bg, double min, String reason) {
  expect(
    _contrast(fg, bg),
    greaterThanOrEqualTo(min),
    reason: '$reason (${_contrast(fg, bg).toStringAsFixed(2)}:1)',
  );
}

void main() {
  tearDown(() => Palette.light = false);

  group('M3 토큰', () {
    test('간격 4/8/16/24, 모서리 12/16/24, 최소 터치 48', () {
      expect(Spacing.xs, 4);
      expect(Spacing.sm, 8);
      expect(Spacing.md, 16);
      expect(Spacing.lg, 24);
      expect(Radii.sm, 12);
      expect(Radii.md, 16);
      expect(Radii.lg, 24);
      expect(Sizes.minTouchTarget, 48);
    });

    test('다크: surface container 5단계가 서로 다른 톤으로 어둠에서 밝아진다', () {
      final s = darkColorScheme();
      expect(s.brightness, Brightness.dark);
      final cs = _containers(s);
      // 완전히 다른 색 (중복 없음).
      expect(cs.toSet().length, 5);
      // Lowest ≤ Low ≤ Container ≤ High ≤ Highest (밝기 단조 증가).
      for (var i = 1; i < cs.length; i++) {
        expect(
          _luminance(cs[i]),
          greaterThan(_luminance(cs[i - 1])),
          reason: 'container[$i] > container[${i - 1}]',
        );
      }
      // 예배실 눈부심을 줄이는 딥다크: 가장 밝은 컨테이너도 상대 휘도 0.08 미만.
      expect(_luminance(s.surfaceContainerHighest), lessThan(0.08));
      expect(s.surface, DarkTokens.surface);
    });

    test('다크: 본문·보조 텍스트가 모든 surface container에서 4.5:1 이상', () {
      final s = darkColorScheme();
      for (final bg in [s.surface, ..._containers(s)]) {
        _expectReadable(s.onSurface, bg, 4.5, 'onSurface');
        _expectReadable(s.onSurfaceVariant, bg, 4.5, 'onSurfaceVariant');
        _expectReadable(s.primary, bg, 4.5, 'primary');
        _expectReadable(s.error, bg, 4.5, 'error');
        _expectReadable(s.tertiary, bg, 4.5, 'tertiary');
      }
    });

    test('다크: 강조 역할 쌍(primary/tertiary/error 컨테이너)이 4.5:1 이상', () {
      final s = darkColorScheme();
      _expectReadable(s.onPrimary, s.primary, 4.5, 'onPrimary');
      _expectReadable(
        s.onPrimaryContainer,
        s.primaryContainer,
        4.5,
        'onPrimaryContainer',
      );
      _expectReadable(
        s.onSecondaryContainer,
        s.secondaryContainer,
        4.5,
        'onSecondaryContainer',
      );
      _expectReadable(s.onTertiary, s.tertiary, 4.5, 'onTertiary');
      _expectReadable(
        s.onTertiaryContainer,
        s.tertiaryContainer,
        4.5,
        'onTertiaryContainer',
      );
      _expectReadable(s.onError, s.error, 4.5, 'onError');
      _expectReadable(
        s.onErrorContainer,
        s.errorContainer,
        4.5,
        'onErrorContainer',
      );
      // 강조색 세 역할이 서로 뚜렷이 다르다.
      expect({s.primary, s.tertiary, s.error}.length, 3);
    });

    test('라이트: 같은 역할이 모두 4.5:1 이상', () {
      final s = lightColorScheme();
      expect(s.brightness, Brightness.light);
      expect(_containers(s).toSet().length, 5);
      for (final bg in [s.surface, ..._containers(s)]) {
        _expectReadable(s.onSurface, bg, 4.5, 'light onSurface');
        _expectReadable(s.onSurfaceVariant, bg, 4.5, 'light onSurfaceVariant');
        _expectReadable(s.primary, bg, 4.5, 'light primary');
      }
      _expectReadable(s.onPrimary, s.primary, 4.5, 'light onPrimary');
      _expectReadable(
        s.onPrimaryContainer,
        s.primaryContainer,
        4.5,
        'light onPrimaryContainer',
      );
      _expectReadable(
        s.onTertiaryContainer,
        s.tertiaryContainer,
        4.5,
        'light onTertiaryContainer',
      );
      _expectReadable(
        s.onErrorContainer,
        s.errorContainer,
        4.5,
        'light onErrorContainer',
      );
    });

    test('Palette.theme(): 어두움/밝음을 토큰 역할에 연결하고 M3 터치 설정을 켠다', () {
      Palette.light = false;
      final dark = Palette.theme();
      expect(dark.colorScheme.brightness, Brightness.dark);
      expect(
        dark.colorScheme.surfaceContainerLowest,
        DarkTokens.surfaceContainerLowest,
      );
      expect(
        dark.colorScheme.surfaceContainerHighest,
        DarkTokens.surfaceContainerHighest,
      );
      expect(dark.colorScheme.primary, DarkTokens.primary);
      expect(dark.colorScheme.tertiary, DarkTokens.tertiary);
      expect(dark.colorScheme.error, DarkTokens.error);
      expect(dark.scaffoldBackgroundColor, DarkTokens.surface);
      expect(dark.materialTapTargetSize, MaterialTapTargetSize.padded);
      expect(dark.visualDensity, VisualDensity.standard);
      expect(dark.useMaterial3, isTrue);

      Palette.light = true;
      final light = Palette.theme();
      expect(light.colorScheme.brightness, Brightness.light);
      expect(
        light.colorScheme.surfaceContainerLowest,
        LightTokens.surfaceContainerLowest,
      );
      expect(light.colorScheme.primary, LightTokens.primary);
    });

    test('Palette 색 getter가 현재 모드의 토큰을 따른다', () {
      Palette.light = false;
      expect(Palette.bg, DarkTokens.surface);
      expect(Palette.muted, DarkTokens.onSurfaceVariant);
      expect(Palette.chord, DarkTokens.primary);
      expect(Palette.surfaceContainerHigh, DarkTokens.surfaceContainerHigh);
      Palette.light = true;
      expect(Palette.bg, LightTokens.surface);
      expect(Palette.muted, LightTokens.onSurfaceVariant);
      expect(Palette.surfaceContainerHigh, LightTokens.surfaceContainerHigh);
    });
  });
}
