// 백그라운드 진행 알림(서비스 브리지) 테스트: 상태 매핑, 중복/스로틀, 완료·실패·취소,
// 알림의 취소 버튼, 수동 작업(곡 가져오기), 재생 세션(숨김/재생/일시정지), 알림 슬롯.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:open_stems/engine/background_service.dart';
import 'package:open_stems/engine/separation_job.dart';
import 'package:open_stems/i18n.dart';

class _FakePlatform implements BackgroundPlatform {
  bool permission = true;
  int permissionRequests = 0;
  int enabledCalls = 0;
  int stops = 0;
  final shown = <BgNotification>[];
  final finished = <(String, String)>[];
  final _actions = StreamController<String>.broadcast();

  @override
  Stream<String> get actions => _actions.stream;

  void action(String action) => _actions.add(action);

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return permission;
  }

  @override
  Future<bool> enabled() async {
    enabledCalls++;
    return permission;
  }

  @override
  Future<void> show(BgNotification n) async => shown.add(n);

  @override
  Future<void> finish({required String title, required String text}) async =>
      finished.add((title, text));

  @override
  Future<void> stop() async => stops++;

  Future<void> close() => _actions.close();
}

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  setUp(() {
    spanish = false;
    korean = true;
    debugLocaleOverride = null;
    resetBackgroundSlot();
  });
  tearDown(() {
    spanish = true;
    korean = false;
    resetBackgroundSlot();
  });

  group('separationNotification — 단계·진행률·문구', () {
    test('모델 불러오기·곡 읽기는 퍼센트 없는 진행 중 상태', () {
      final a = separationNotification(
        const JobState(JobPhase.loadingModel),
        '은혜',
      );
      expect(a.status, BgStatus.running);
      expect(a.mode, BgMode.progress);
      expect(a.title, '은혜');
      expect(a.text, '모델을 불러오는 중…');
      expect(a.percent, isNull);
      expect(a.hasCancel, isTrue);

      final b = separationNotification(const JobState(JobPhase.decoding), '은혜');
      expect(b.text, '곡을 읽는 중…');
      expect(b.percent, isNull);
    });

    test('분리 중: 전체 진행률(0..100)과 퍼센트 문구, 취소 버튼', () {
      final n = separationNotification(
        const JobState(JobPhase.separating, progress: 0.42),
        '은혜',
      );
      expect(n.percent, 42);
      expect(n.text, '트랙 분리… 42 %');
      expect(n.cancelLabel, '취소');
    });

    test('전체(2-pass)는 1차 53% 가중치로 합친 진행률을 보여 준다', () {
      final first = separationNotification(
        const JobState(JobPhase.separating, progress: 0.5, twoPasses: true),
        '은혜',
      );
      expect(first.text, '보컬·드럼·베이스 분리… 26 %');
      expect(first.percent, 26);

      final second = separationNotification(
        const JobState(JobPhase.refining, progress: 0.5, twoPasses: true),
        '은혜',
      );
      // 0.53 + 0.5 * 0.47 = 0.765
      expect(second.percent, 76);
      expect(second.text, '기타·피아노 분리 중… 76 %');
    });

    test('완료·실패·취소 상태', () {
      final done = separationNotification(
        const JobState(JobPhase.done, progress: 1),
        '은혜',
        elapsed: const Duration(minutes: 1, seconds: 32),
      );
      expect(done.status, BgStatus.done);
      expect(done.percent, 100);
      expect(done.text, '1:32 만에 완료');
      expect(done.hasCancel, isFalse);

      final failed = separationNotification(
        const JobState(JobPhase.failed, error: 'oom'),
        '은혜',
      );
      expect(failed.status, BgStatus.failed);
      expect(failed.text, '트랙을 나누지 못했어요');
      expect(failed.percent, isNull);

      final failedRefine = separationNotification(
        const JobState(JobPhase.failed, refineOnly: true),
        '은혜',
      );
      expect(failedRefine.text, '기타와 피아노를 분리하지 못했어요');

      final cancelled = separationNotification(
        const JobState(JobPhase.cancelled),
        '은혜',
      );
      expect(cancelled.status, BgStatus.cancelled);
      expect(cancelled.text, '취소됨');

      final keep = separationNotification(
        const JobState(JobPhase.cancelled, refineOnly: true),
        '은혜',
      );
      expect(keep.text, '취소됨 · 4트랙 유지');
    });

    test('영어·스페인어 문구', () {
      spanish = false;
      korean = false;
      expect(
        separationNotification(
          const JobState(JobPhase.separating, progress: 0.1),
          'Grace',
        ).text,
        'Separating… 10 %',
      );
      spanish = true;
      korean = false;
      expect(
        separationNotification(
          const JobState(JobPhase.done, progress: 1),
          'Gracia',
          elapsed: const Duration(seconds: 65),
        ).text,
        'Lista en 1:05',
      );
    });
  });

  group('BackgroundJobController — 분리 작업', () {
    late _FakePlatform platform;
    late BackgroundJobController c;
    late StreamController<JobState> states;
    late int cancels;

    setUp(() async {
      platform = _FakePlatform();
      c = BackgroundJobController(platform: platform);
      states = StreamController<JobState>.broadcast();
      cancels = 0;
      await c.trackSeparation(
        states: states.stream,
        initial: const JobState(JobPhase.loadingModel),
        song: '은혜',
        onCancel: () => cancels++,
      );
    });

    tearDown(() async {
      c.dispose();
      await states.close();
      await platform.close();
    });

    test('시작하면 권한을 묻고 첫 상태를 알림으로 띄운다', () {
      expect(platform.permissionRequests, 1);
      expect(platform.shown, hasLength(1));
      expect(platform.shown.single.text, '모델을 불러오는 중…');
      expect(c.busy, isTrue);
      expect(c.notification!.title, '은혜');
    });

    test('같은 상태를 다시 받으면 알림을 다시 보내지 않는다', () async {
      states.add(const JobState(JobPhase.loadingModel));
      states.add(const JobState(JobPhase.decoding));
      states.add(const JobState(JobPhase.decoding));
      await _flush();
      expect(platform.shown, hasLength(2));
      expect(platform.shown.last.text, '곡을 읽는 중…');
    });

    test('진행률이 바뀔 때마다(정수 % 기준) 알림을 갱신한다', () async {
      states.add(const JobState(JobPhase.separating, progress: 0.10));
      states.add(const JobState(JobPhase.separating, progress: 0.104));
      states.add(const JobState(JobPhase.separating, progress: 0.20));
      await _flush();
      expect(platform.shown.map((n) => n.percent).toList(), [null, 10, 20]);
      expect(c.notification!.percent, 20);
    });

    test('완료되면 알림을 끄고 «완료» 알림을 남긴다', () async {
      states.add(const JobState(JobPhase.separating, progress: 0.5));
      states.add(const JobState(JobPhase.done, progress: 1));
      await _flush();
      expect(c.notification!.status, BgStatus.done);
      expect(c.busy, isFalse);
      expect(platform.finished, hasLength(1));
      expect(platform.finished.single.$1, '은혜');
      expect(platform.finished.single.$2, contains('완료'));
      expect(platform.stops, 0);
    });

    test('실패하면 «실패» 알림을 남긴다', () async {
      states.add(const JobState(JobPhase.failed, error: 'x'));
      await _flush();
      expect(c.notification!.status, BgStatus.failed);
      expect(platform.finished.single.$2, '트랙을 나누지 못했어요');
    });

    test('취소되면 완료 알림 없이 조용히 내린다', () async {
      states.add(const JobState(JobPhase.cancelled));
      await _flush();
      expect(c.notification!.status, BgStatus.cancelled);
      expect(platform.finished, isEmpty);
      expect(platform.stops, 1);
    });

    test('알림의 «취소» 버튼: 작업에 취소를 알리고 «취소하는 중…»으로 바꾼다', () async {
      states.add(const JobState(JobPhase.separating, progress: 0.3));
      await _flush();
      platform.action('cancel');
      await _flush();
      expect(cancels, 1);
      final n = platform.shown.last;
      expect(n.text, '취소하는 중…');
      expect(n.percent, isNull);
      expect(n.hasCancel, isFalse);

      // 취소를 기다리는 동안 들어오는 진행률은 «취소하는 중…»을 덮어쓰지 않는다.
      states.add(const JobState(JobPhase.separating, progress: 0.35));
      await _flush();
      expect(platform.shown.last.text, '취소하는 중…');

      states.add(const JobState(JobPhase.cancelled));
      await _flush();
      expect(platform.stops, 1);
    });

    test('«취소» 버튼을 두 번 눌러도 한 번만 취소한다', () async {
      platform.action('cancel');
      platform.action('cancel');
      await _flush();
      expect(cancels, 1);
    });

    test('알림 권한을 거부해도 작업 알림 흐름은 그대로 (시스템이 숨길 뿐)', () async {
      final p2 = _FakePlatform()..permission = false;
      final c2 = BackgroundJobController(platform: p2);
      final s2 = StreamController<JobState>.broadcast();
      await c2.trackSeparation(
        states: s2.stream,
        initial: const JobState(JobPhase.decoding),
        song: '곡',
        onCancel: () {},
      );
      expect(p2.shown, hasLength(1));
      c2.dispose();
      await s2.close();
      await p2.close();
    });

    test('dispose하면 진행 중 알림을 내린다', () async {
      final before = platform.stops;
      c.dispose();
      expect(platform.stops, before + 1);
      // tearDown vuelve a llamar a dispose: se reemplaza por uno nuevo sin notificación.
      c = BackgroundJobController(platform: platform);
      await states.close();
      states = StreamController<JobState>.broadcast();
    });
  });

  group('BackgroundJobController — 수동 작업(폴더 가져오기)', () {
    test('시작·갱신·완료', () async {
      final platform = _FakePlatform();
      final c = BackgroundJobController(platform: platform);
      await c.startTask(title: '은혜', text: '트랙 준비 중… 0/4', percent: 0);
      expect(c.notification!.status, BgStatus.running);
      expect(c.notification!.percent, 0);
      expect(c.notification!.hasCancel, isFalse);

      c.updateTask(text: '트랙 준비 중… 2/4', percent: 50);
      c.updateTask(text: '트랙 준비 중… 2/4', percent: 50); // 중복은 무시
      expect(platform.shown.map((n) => n.percent).toList(), [0, 50]);

      c.finishTask(text: '완료 · 트랙 4개');
      expect(c.notification!.status, BgStatus.done);
      expect(platform.finished.single, ('은혜', '완료 · 트랙 4개'));
      c.dispose();
      await platform.close();
    });

    test('실패와 dismiss', () async {
      final platform = _FakePlatform();
      final c = BackgroundJobController(platform: platform);
      await c.startTask(title: '곡', text: '트랙 준비 중… 0/2', percent: 0);
      c.failTask(text: '곡을 열지 못했어요: x');
      expect(c.notification!.status, BgStatus.failed);
      expect(platform.finished.single.$2, contains('열지 못했'));

      await c.startTask(title: '곡2', text: 't', percent: 5);
      await c.dismiss();
      expect(c.notification, isNull);
      expect(platform.stops, 1);
      c.dispose();
      await platform.close();
    });
  });

  group('BackgroundSession — 재생·분석 알림', () {
    late _FakePlatform platform;
    late BackgroundSession s;

    setUp(() {
      platform = _FakePlatform();
      s = BackgroundSession(platform: platform);
    });
    tearDown(() async {
      s.dispose();
      await platform.close();
    });

    BgNotification progress(int p) => BgNotification(
      mode: BgMode.progress,
      status: BgStatus.running,
      title: '은혜',
      text: '박자 분석 중… $p %',
      percent: p,
    );

    BgNotification playback() => const BgNotification(
      mode: BgMode.playback,
      status: BgStatus.running,
      title: '은혜',
      text: '재생 중 · MR',
      pauseLabel: '일시정지',
    );

    test('desired 상태를 표시하고, 같은 값이면 다시 보내지 않는다', () async {
      expect(await s.sync(progress(10)), isTrue);
      expect(await s.sync(progress(10)), isTrue);
      expect(await s.sync(progress(20)), isTrue);
      expect(platform.shown, hasLength(2));
      expect(platform.shown.last.percent, 20);
      expect(platform.permissionRequests, 1);
      expect(s.shown!.percent, 20);
    });

    test('null이면 알림을 내린다', () async {
      await s.sync(progress(10));
      expect(await s.sync(null), isFalse);
      expect(platform.stops, 1);
      expect(s.shown, isNull);
      // 이미 없으면 다시 내리지 않는다.
      await s.sync(null);
      expect(platform.stops, 1);
    });

    test('«Pausa» 버튼은 onPause로, «resume»은 onResume으로 간다', () async {
      var pauses = 0, resumes = 0;
      s.onPause = () => pauses++;
      s.onResume = () => resumes++;
      await s.sync(playback());
      platform.action('pause');
      platform.action('resume');
      await _flush();
      expect(pauses, 1);
      expect(resumes, 1);
    });

    test('빠르게 연달아 불러도 순서대로 반영된다 (보여 주고 → 내리기)', () async {
      final first = s.sync(playback());
      final second = s.sync(null);
      await Future.wait([first, second]);
      expect(platform.shown.single.mode, BgMode.playback);
      expect(platform.stops, 1);
      expect(s.shown, isNull);
    });

    test('dispose하면 표시 중이던 알림을 내린다', () async {
      await s.sync(playback());
      s.dispose();
      expect(platform.stops, 1);
    });
  });

  group('알림 슬롯 — 한 번에 하나', () {
    test('분리 작업이 우선하고, 끝난 뒤에야 재생 세션이 표시된다', () async {
      final platform = _FakePlatform();
      final job = BackgroundJobController(platform: platform);
      final session = BackgroundSession(platform: platform);
      final states = StreamController<JobState>.broadcast();
      await job.trackSeparation(
        states: states.stream,
        initial: const JobState(JobPhase.decoding),
        song: '은혜',
        onCancel: () {},
      );
      final play = const BgNotification(
        mode: BgMode.playback,
        status: BgStatus.running,
        title: '다른 곡',
        text: '재생 중',
        pauseLabel: '일시정지',
      );
      // Ranura ocupada por el trabajo: la reproducción no lo pisa.
      expect(await session.sync(play), isFalse);
      expect(session.shown, isNull);
      expect(platform.shown, hasLength(1));

      states.add(const JobState(JobPhase.done, progress: 1));
      await _flush();
      expect(await session.sync(play), isTrue);
      expect(platform.shown.last.mode, BgMode.playback);
      expect(session.shown, isNotNull);

      job.dispose();
      session.dispose();
      await states.close();
      await platform.close();
    });
  });
}
