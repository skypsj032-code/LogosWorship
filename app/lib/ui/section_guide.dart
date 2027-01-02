// 섹션 구분 «?» 쉬운 가이드: 인·절·프리·후렴(싸비)·브릿지·아웃이 뭔지 한눈에 읽는 시트.
//
// SectionMarkerBar와 Stage Mode의 48 dp «?» 버튼이 이 시트를 연다. 어두운 예배실에서도
// 읽히도록 M3 테마 토큰(surfaceContainerLow 카드 · onSurface/onSurfaceVariant)만 쓴다.
import '../i18n.dart';

import 'package:flutter/material.dart';

import '../engine/section_markers.dart';
import 'theme.dart';

/// 가이드 한 줄: 섹션 종류, 제목, 설명.
class SectionGuideEntry {
  const SectionGuideEntry(this.type, this.title, this.desc);

  final SectionType type;
  final String title;
  final String desc;
}

/// 지금 언어로 된 6줄 가이드.
List<SectionGuideEntry> sectionGuideEntries() => [
  SectionGuideEntry(
    SectionType.intro,
    tr('Intro · preludio', 'Intro', '인(Intro · 전주)'),
    tr(
      'Antes de entrar en la canción: solo suena el acompañamiento',
      'Before the song starts: the backing plays on its own',
      '노래 들어가기 전, 반주만 나오는 도입부',
    ),
  ),
  SectionGuideEntry(
    SectionType.verse,
    tr('Verso · 1.ª/2.ª estrofa', 'Verse · 1st/2nd', '절(Verse · 1절/2절)'),
    tr(
      'Empieza la historia, parte tranquila (la letra suele cambiar en cada verso)',
      'The story begins, calm section (lyrics usually change each verse)',
      '이야기 시작, 잔잔하게 가는 구간 (보통 절마다 가사가 바뀜)',
    ),
  ),
  SectionGuideEntry(
    SectionType.preChorus,
    tr('Pre-coro', 'Pre-Chorus', '프리(Pre-Chorus)'),
    tr(
      'Justo antes de que estalle el coro: va subiendo la energía',
      'Right before the chorus hits: builds the mood',
      '후렴 터지기 직전, 분위기 점점 올리는 연결 구간',
    ),
  ),
  SectionGuideEntry(
    SectionType.chorus,
    tr('Coro · estribillo', 'Chorus · hook', '후렴(Chorus · 싸비)'),
    tr(
      '¡La parte más grande y pegadiza! (la letra se repite igual)',
      'The biggest, catchiest main part! (the same lyrics repeat)',
      '제일 크고 귀에 박히는 메인! (가사가 똑같이 반복됨)',
    ),
  ),
  SectionGuideEntry(
    SectionType.bridge,
    tr('Puente', 'Bridge', '브릿지(Bridge)'),
    tr(
      'Al final de la canción cambia el ambiente y sube (suele seguir un coro grande)',
      'Late in the song it changes the mood and lifts it (usually a big chorus follows)',
      '곡 후반에 분위기 확 바꾸고 쭉 끌어올리는 구간 (보통 뒤에 큰 후렴)',
    ),
  ),
  SectionGuideEntry(
    SectionType.outro,
    tr('Outro · final', 'Outro', '아웃(Outro · 후주)'),
    tr(
      'El cierre: se va apagando hasta el final',
      'The ending: it fades out to the finish',
      '마무리, 점점 잦아들면서 끝나는 부분',
    ),
  ),
];

/// 하단 팁 한 줄.
String sectionGuideTip() => tr(
  'Cómo distinguirlas de oído: más fuerte = coro · el ambiente cambia de golpe = puente · '
      'si pones la letra, verás las líneas que se repiten ¡y es más fácil!',
  'Listening tips: louder = chorus · mood suddenly changes = bridge · '
      'add the lyrics and the repeated lines stand out!',
  '듣고 구분하기: 커진다=후렴(싸비) · 분위기 확 바뀐다=브릿지 · '
      '가사를 붙이면 반복되는 줄이 보여 더 쉬워요!',
);

/// «?» 버튼: 최소 48×48 dp, 탭하면 가이드 시트를 연다.
class SectionGuideButton extends StatelessWidget {
  const SectionGuideButton({
    super.key,
    this.iconKey = const ValueKey('section-guide-button'),
    this.color,
  });

  /// 안쪽 IconButton의 키(화면마다 다르게 둘 수 있다).
  final Key iconKey;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      key: iconKey,
      tooltip: tr(
        '¿Qué es cada sección?',
        'What is each section?',
        '섹션 구분이 뭐예요?',
      ),
      constraints: const BoxConstraints.tightFor(
        width: Sizes.minTouchTarget,
        height: Sizes.minTouchTarget,
      ),
      padding: EdgeInsets.zero,
      color: color ?? cs.onSurfaceVariant,
      icon: const Icon(Icons.help_outline_rounded, size: 22),
      onPressed: () => showSectionGuideSheet(context),
    );
  }
}

/// 섹션 구분 가이드 바텀시트를 연다.
Future<void> showSectionGuideSheet(BuildContext context) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      builder: (context) => const SectionGuideSheet(),
    );

/// 6줄 가이드 + 팁. 좁은 화면(320×568)에서도 넘치지 않게 스크롤된다.
class SectionGuideSheet extends StatelessWidget {
  const SectionGuideSheet({super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final entries = sectionGuideEntries();
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        key: const ValueKey('section-guide-sheet'),
        padding: const EdgeInsets.fromLTRB(
          Spacing.md,
          0,
          Spacing.md,
          Spacing.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(
                tr(
                  '¿Qué es cada sección?',
                  'What is each section?',
                  '섹션 구분이 뭐예요?',
                ),
                style: t.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: cs.onSurface,
                ),
              ),
            ),
            const SizedBox(height: Spacing.xs),
            Text(
              tr(
                'Seis partes para marcar una canción de un toque',
                'Six parts to mark a song with one tap',
                '찬양 한 곡을 한 번씩 눌러 여섯 구간으로 나눠요',
              ),
              style: t.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: Spacing.md),
            for (final e in entries) ...[
              _row(context, e),
              const SizedBox(height: Spacing.sm),
            ],
            Container(
              key: const ValueKey('section-guide-tip'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(Radii.sm),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.lightbulb_outline_rounded,
                    size: 20,
                    color: cs.onPrimaryContainer,
                  ),
                  const SizedBox(width: Spacing.sm),
                  Expanded(
                    child: Text(
                      sectionGuideTip(),
                      style: t.bodySmall?.copyWith(
                        color: cs.onPrimaryContainer,
                        fontWeight: FontWeight.w700,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, SectionGuideEntry e) {
    final t = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final accent = switch (e.type) {
      SectionType.chorus => cs.primaryContainer,
      SectionType.bridge => cs.tertiaryContainer,
      _ => cs.surfaceContainerHighest,
    };
    final onAccent = switch (e.type) {
      SectionType.chorus => cs.onPrimaryContainer,
      SectionType.bridge => cs.onTertiaryContainer,
      _ => cs.onSurface,
    };
    return Container(
      key: ValueKey('section-guide-${e.type.id}'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(Radii.sm),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                e.type.label,
                maxLines: 1,
                style: TextStyle(
                  color: onAccent,
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.title,
                  style: t.titleSmall?.copyWith(
                    color: cs.onSurface,
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  e.desc,
                  style: t.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
