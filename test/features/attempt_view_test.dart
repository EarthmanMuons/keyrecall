import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:crisp_notation/crisp_notation.dart' as crisp;

import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keyrecall_domain/keyrecall_domain.dart';
import 'package:keyrecall_input/keyrecall_input.dart';
import 'package:keyrecall_journal/keyrecall_journal.dart';
import 'package:keyrecall_measurement/keyrecall_measurement.dart';
import 'package:keyrecall_scheduler/keyrecall_scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'package:keyrecall/features/audio/pulse_clicker.dart';
import 'package:keyrecall/features/demo_input/demo_input.dart';
import 'package:keyrecall/features/input/input.dart';
import 'package:keyrecall/features/piano/piano.dart';
import 'package:keyrecall/features/practice/attempt_screen.dart';
import 'package:keyrecall/features/practice/attempt_transcript.dart';
import 'package:keyrecall/features/practice/screen_wake_lock.dart';
import 'package:keyrecall/features/practice/staff_cue.dart';
import 'package:keyrecall/features/practice/presentation_policy.dart';
import 'package:keyrecall/features/practice/staff_score.dart';
import 'package:keyrecall/motion.dart';

import '../support/synthetic_instrument.dart';

void main() {
  /// Two octaves, so the task statement under test is the plural one. Every
  /// other exercise here takes the one-octave default.
  Exercise exerciseUnder(GuidanceContext guidance) => Exercise.linear(
    material: TechnicalMaterial('C', ScaleForm.major),
    hands: HandConfiguration.right,
    octaves: 2,
    guidance: guidance,
  );

  /// Pumps one attempt and returns how many times it was finished.
  Future<List<AttemptTermination>> pumpAttempt(
    WidgetTester tester,
    GuidanceContext guidance, {
    PresentationConditions? presentation,
    bool? observing,
  }) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final finished = <AttemptTermination>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syntheticInstrument,
          if (observing != null)
            inputObservationProvider.overrideWith(
              (ref) => (
                isLive: observing,
                observationId: observing ? 'test-1' : null,
                fault: observing ? null : InputIntegrityFault.sourceClosed,
              ),
            ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AttemptView(
              // A fresh view per rung: pumping the same type without a key
              // would keep the previous attempt's phase.
              key: ValueKey(guidance.independence),
              exercise: exerciseUnder(guidance),
              presentation:
                  presentation ??
                  presentationFor(guidance, exercise: exerciseUnder(guidance)),
              onFinish: (completion) async =>
                  finished.add(completion.termination),
            ),
          ),
        ),
      ),
    );
    return finished;
  }

  /// How many notes the staff on screen is showing, across every row of it.
  int staffNotes(WidgetTester tester) => [
    for (final staff in tester.widgetList<crisp.MultiSystemView>(
      find.byType(crisp.MultiSystemView),
    ))
      for (final measure in staff.score.measures)
        for (final element in measure.elements)
          if (element is crisp.NoteElement) element,
  ].length;

  /// The notes the diagram is marking right now, or none when the keyboard is
  /// not on screen at all.
  Set<int> markers(WidgetTester tester) {
    final keyboard = find.byType(PianoKeyboard);
    return keyboard.evaluate().isEmpty
        ? const {}
        : tester.widget<PianoKeyboard>(keyboard).scaleNoteNumbers;
  }

  /// Taps Ready and lets the whole count-in run out.
  Future<void> readyAndCountIn(WidgetTester tester) async {
    await tester.tap(find.text('Ready'));
    await tester.pump();
    // Four beats at the default 80 bpm, plus a beat of margin.
    await tester.pump(const Duration(milliseconds: 750 * 5));
  }

  testWidgets('two-hand staff is visible on a phone', (tester) async {
    crisp.MusicFonts.debugReset();
    await tester.runAsync(() async {
      final loader = FontLoader('packages/crisp_notation/Bravura')
        ..addFont(
          rootBundle.load('packages/crisp_notation/assets/fonts/Bravura.otf'),
        );
      await loader.load();
    });
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    tester.view.padding = const FakeViewPadding(top: 177, bottom: 102);
    addTearDown(tester.view.reset);
    final exercise = Exercise.linear(
      material: TechnicalMaterial('F#', ScaleForm.harmonicMinor),
      hands: HandConfiguration.together,
      guidance: GuidanceContext.continuouslyCued,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [syntheticInstrument],
        child: RepaintBoundary(
          key: const ValueKey('phone-frame'),
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: AttemptView(
                exercise: exercise,
                presentation: presentationFor(
                  exercise.guidance,
                  exercise: exercise,
                ),
                onFinish: (_) async {},
              ),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final finder = find.byType(crisp.InteractiveGrandStaffView);
    expect(finder, findsOneWidget);
    final render = tester.renderObject<crisp.RenderInteractiveGrandStaffView>(
      finder,
    );
    expect(render.grandStaffSystems, isNotNull);
    expect(render.grandStaffSystems!.systems, isNotEmpty);
    expect(
      tester.getRect(finder).overlaps(const Rect.fromLTWH(0, 0, 393, 852)),
      isTrue,
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('phone-frame')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final origin = render.localToGlobal(render.upperOrigin(0));
      final width =
          render.grandStaffSystems!.systems.first.layout.width * render.scale;
      final color = render.theme.staffColor;
      var staffPixels = 0;
      for (
        var y = origin.dy.floor();
        y <= (origin.dy + 4 * render.scale).ceil();
        y++
      ) {
        for (var x = origin.dx.ceil(); x < (origin.dx + width).floor(); x++) {
          if (x < 0 || x >= image.width || y < 0 || y >= image.height) continue;
          final offset = (y * image.width + x) * 4;
          if ((bytes!.getUint8(offset) - (color.r * 255).round()).abs() < 8 &&
              (bytes.getUint8(offset + 1) - (color.g * 255).round()).abs() <
                  8 &&
              (bytes.getUint8(offset + 2) - (color.b * 255).round()).abs() <
                  8) {
            staffPixels++;
          }
        }
      }
      expect(staffPixels, greaterThan(100));
      image.dispose();
    });
  });

  group('what the attempt says it ran under', () {
    testWidgets('carries the resolved conditions to the close', (tester) async {
      tester.view.physicalSize = const Size(1400, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final exercise = exerciseUnder(GuidanceContext.continuouslyCued);
      final completions = <AttemptCompletion>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [syntheticInstrument],
          child: MaterialApp(
            home: Scaffold(
              body: AttemptView(
                exercise: exercise,
                presentation: presentationFor(
                  exercise.guidance,
                  exercise: exercise,
                ),
                onFinish: (completion) async => completions.add(completion),
              ),
            ),
          ),
        ),
      );
      await readyAndCountIn(tester);
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();

      final presentation = completions.single.presentation!;
      expect(presentation.policyVersion, presentationPolicyVersion);
      expect(presentation.conditions.pitchCue, PitchCue.full);
      expect(
        presentation.conditions.locatorFeedback,
        LocatorFeedback.positionTracking,
      );
    });

    testWidgets('counts the beats it drew, not the beats that passed', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final exercise = exerciseUnder(GuidanceContext.unguided);
      final completions = <AttemptCompletion>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syntheticInstrument,
            pulseClickerProvider.overrideWithValue(
              PulseClicker(sink: _DrainingSink()),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AttemptView(
                exercise: exercise,
                presentation: presentationFor(
                  exercise.guidance,
                  exercise: exercise,
                  admittedBy: ChallengeBypass.pulseSupport,
                ),
                onFinish: (completion) async => completions.add(completion),
              ),
            ),
          ),
        ),
      );
      // One frame on the first beat after the count-in, then one frame three
      // beats later: two beats drawn, four passed.
      await readyAndCountIn(tester);
      expect(find.byType(PulseBeat), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 750 * 3));
      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final delivery = completions.single.presentation!.delivery;
      expect(delivery.shownContinuingBeats, 2);
      expect(delivery.suppliedPulseDuringAttempt, isTrue);
    });

    testWidgets('records a count-in the engine took as delivered', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final exercise = exerciseUnder(GuidanceContext.unguided);
      final completions = <AttemptCompletion>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syntheticInstrument,
            // An engine that takes everything offered, which a test binding
            // otherwise has none of. Without it the only count-in this suite
            // can observe is a failed one.
            pulseClickerProvider.overrideWithValue(
              PulseClicker(sink: _DrainingSink()),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AttemptView(
                exercise: exercise,
                presentation: presentationFor(
                  exercise.guidance,
                  exercise: exercise,
                ),
                onFinish: (completion) async => completions.add(completion),
              ),
            ),
          ),
        ),
      );
      await readyAndCountIn(tester);
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();

      final tempo = completions.single.presentation!.delivery.tempo;
      expect(
        tempo.deliveredBeats,
        greaterThan(0),
        reason:
            'the engine took the pulse, and a record saying it took none '
            'describes a silent count-in that did not happen',
      );
      expect(tempo.requestedBeats, 4);
    });

    testWidgets('records a count-in no engine sounded as silence', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final exercise = exerciseUnder(GuidanceContext.unguided);
      final completions = <AttemptCompletion>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [syntheticInstrument],
          child: MaterialApp(
            home: Scaffold(
              body: AttemptView(
                exercise: exercise,
                presentation: presentationFor(
                  exercise.guidance,
                  exercise: exercise,
                ),
                onFinish: (completion) async => completions.add(completion),
              ),
            ),
          ),
        ),
      );
      await readyAndCountIn(tester);
      await tester.pump(const Duration(minutes: 5));
      await tester.pumpAndSettle();

      final presentation = completions.single.presentation!;
      expect(presentation.conditions.tempoSupport, TempoSupport.countInOnly);
      expect(
        presentation.delivery.tempo.delivery,
        ChannelDelivery.unavailable,
        reason:
            'the test binding has no audio engine, and an attempt that heard '
            'nothing did not get the count-in it was resolved to have',
      );
    });
  });

  group('what a screen reader is given', () {
    setUp(() {
      // The tree is only built while something is listening for it.
      final handle = TestWidgetsFlutterBinding.instance.ensureSemantics();
      addTearDown(handle.dispose);
    });

    /// Every label in the semantics tree, in traversal order.
    String semanticsOf(WidgetTester tester) {
      final labels = <String>[];
      void visit(SemanticsNode node) {
        if (node.label.isNotEmpty) labels.add(node.label);
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      visit(tester.getSemantics(find.byType(MaterialApp)));
      return labels.join(' | ');
    }

    testWidgets('carries the cue, the echo and the locator while playing', (
      tester,
    ) async {
      await pumpAttempt(tester, GuidanceContext.continuouslyCued);
      await readyAndCountIn(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AttemptView)),
      );

      final expected = realize(exerciseUnder(GuidanceContext.continuouslyCued))
          .moments
          .first
          .noteFor(Hand.right)!
          .midiNote;
      container.read(demoInputProvider.notifier).playChord({expected});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final said = semanticsOf(tester);
      expect(said, contains('C major'), reason: 'the cue');
      expect(said, contains('Played so far'), reason: 'the echo');
      expect(said, contains('on note 1 of'), reason: 'the locator');
    });

    testWidgets('echoes a note the exercise did not ask for', (tester) async {
      await pumpAttempt(tester, GuidanceContext.continuouslyCued);
      await readyAndCountIn(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AttemptView)),
      );

      // A semitone above the first note, which is in no C major scale.
      container.read(demoInputProvider.notifier).playChord({61});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final said = semanticsOf(tester);
      expect(
        said,
        contains('Played so far: C♯'),
        reason: 'the echo shows what was played, judged or not',
      );
      expect(
        said,
        isNot(contains('on note')),
        reason:
            'the locator places arrivals that match, and this one matched '
            'nothing; saying otherwise would be a verdict',
      );
    });

    testWidgets('withdraws the cue at Ready and keeps the echo', (
      tester,
    ) async {
      await pumpAttempt(tester, GuidanceContext.notesPreviewedOnly);
      expect(
        semanticsOf(tester),
        contains('C major, right hand'),
        reason: 'the notes are previewed, so they are said',
      );

      await readyAndCountIn(tester);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AttemptView)),
      );
      container.read(demoInputProvider.notifier).playChord({60});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final said = semanticsOf(tester);
      expect(
        said,
        isNot(contains('C major, right hand, up and down')),
        reason:
            'the words withdraw with the cue, or the previewed rung would '
            'supply the material throughout for a screen-reader user',
      );
      expect(said, contains('Played so far'));
    });

    testWidgets('says nothing of the material at the unguided rung', (
      tester,
    ) async {
      await pumpAttempt(tester, GuidanceContext.unguided);

      expect(semanticsOf(tester), isNot(contains('C major, right hand,')));
    });
  });

  testWidgets('the task statement is there at every rung', (tester) async {
    for (final guidance in GuidanceContext.ladder) {
      await pumpAttempt(tester, guidance);

      expect(find.text('C major'), findsOneWidget);
      // Where the hand goes is part of the task, not a cue: an unguided
      // attempt cannot infer the register the exercise placed the scale in,
      // and playing it correctly an octave away scores as every note wrong.

      for (final fact in const [
        'RIGHT HAND',
        'Up and down · 2 octaves · 80 bpm',
      ]) {
        expect(
          find.text(fact),
          findsOneWidget,
          reason:
              'the conditions are the task, not a cue, so guidance does '
              'not take them away',
        );
      }
    }
  });

  // The hardware trace: backgrounding interrupts the capture, that attempt
  // ends on it, and the screen for the next exercise is built while the
  // interrupted capture is still in the provider. It used to read that
  // capture as its own and finish before a note was played, which committed
  // an attempt nobody made and put a second review on screen.
  // An attempt started while nothing is being observed is interrupted before a
  // note is played. Refusing it costs nothing; playing a whole exercise into a
  // capture that was never going to count costs the exercise.
  group('when nothing is being observed', () {
    testWidgets('Ready does not start an attempt', (tester) async {
      final finished = await pumpAttempt(
        tester,
        GuidanceContext.unguided,
        observing: false,
      );

      final ready = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Ready'),
      );
      expect(ready.onPressed, isNull);

      await tester.tap(find.text('Ready'), warnIfMissed: false);
      await tester.pump();

      expect(find.text('Ready'), findsOneWidget, reason: 'still at Ready');
      expect(find.text('Counting in'), findsNothing);
      expect(finished, isEmpty);
    });

    testWidgets('and says why', (tester) async {
      await pumpAttempt(tester, GuidanceContext.unguided, observing: false);

      expect(
        find.text('Waiting for the instrument. Nothing is being observed yet.'),
        findsOneWidget,
      );
    });

    testWidgets('a live observation starts normally', (tester) async {
      await pumpAttempt(tester, GuidanceContext.unguided, observing: true);

      await tester.tap(find.text('Ready'));
      await tester.pump();

      expect(find.text('Counting in'), findsOneWidget);
    });
  });

  testWidgets('a new attempt does not end on the last one interruption', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final finished = <AttemptTermination>[];
    final container = ProviderContainer(overrides: [syntheticInstrument]);
    addTearDown(container.dispose);

    // The attempt before this one, ended by an input fault.
    final notifier = container.read(attemptTranscriptProvider.notifier);
    notifier.start(TechnicalMaterial('C', ScaleForm.major));
    notifier.interruptForTest(InputIntegrityFault.observationGap);
    expect(container.read(attemptTranscriptProvider).isInterrupted, isTrue);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: AttemptView(
              exercise: exerciseUnder(GuidanceContext.unguided),
              presentation: presentationFor(GuidanceContext.unguided),
              onFinish: (completion) async =>
                  finished.add(completion.termination),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(
      finished,
      isEmpty,
      reason: 'the attempt before this one is not this one to end',
    );
    expect(find.text('Ready'), findsOneWidget);
  });

  testWidgets('keeps the screen awake while an exercise is visible', (
    tester,
  ) async {
    final wakeLock = _RecordingScreenWakeLock();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syntheticInstrument,
          screenWakeLockProvider.overrideWithValue(wakeLock),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AttemptView(
              exercise: exerciseUnder(GuidanceContext.unguided),
              presentation: presentationFor(GuidanceContext.unguided),
              onFinish: (_) async {},
            ),
          ),
        ),
      ),
    );

    expect(wakeLock.states, [true]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(wakeLock.states, [true, true]);

    await tester.pumpWidget(const SizedBox());

    expect(wakeLock.states, [true, true, false]);
  });

  testWidgets('leaving the app lets go of the audio engine', (tester) async {
    final sink = _CountingSink();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syntheticInstrument,
          screenWakeLockProvider.overrideWithValue(_RecordingScreenWakeLock()),
          pulseClickerProvider.overrideWithValue(PulseClicker(sink: sink)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AttemptView(
              exercise: exerciseUnder(GuidanceContext.unguided),
              presentation: presentationFor(GuidanceContext.unguided),
              onFinish: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(sink.releases, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(sink.releases, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('leaving the app before the count-in starts pauses it', (
    tester,
  ) async {
    final sink = _CountingSink();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          syntheticInstrument,
          screenWakeLockProvider.overrideWithValue(_RecordingScreenWakeLock()),
          pulseClickerProvider.overrideWithValue(PulseClicker(sink: sink)),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AttemptView(
              exercise: exerciseUnder(GuidanceContext.unguided),
              presentation: presentationFor(GuidanceContext.unguided),
              onFinish: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ready'));
    await tester.pump();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump(attemptSettle * 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();

    expect(sink.feeds, 0);
    expect(find.text('Paused'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a view the next attempt replaced leaves it the shared '
      'resources', (tester) async {
    final wakeLock = _RecordingScreenWakeLock();
    final sink = _CountingSink();
    Widget attempt(String id) => ProviderScope(
      overrides: [
        syntheticInstrument,
        screenWakeLockProvider.overrideWithValue(wakeLock),
        pulseClickerProvider.overrideWithValue(PulseClicker(sink: sink)),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: AnimatedSwitcher(
            duration: attemptTransition,
            child: AttemptView(
              key: ValueKey(id),
              exercise: exerciseUnder(GuidanceContext.unguided),
              presentation: presentationFor(GuidanceContext.unguided),
              onFinish: (_) async {},
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(attempt('a'));
    await tester.pumpWidget(attempt('b'));
    await tester.pump(attemptTransition * 2);

    expect(find.byType(AttemptView), findsOneWidget);
    expect(wakeLock.states.last, isTrue);
    expect(sink.releases, 0);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(wakeLock.states.last, isFalse);
    expect(sink.releases, 1);
  });

  testWidgets('a view replaced during its count-in starts nothing', (
    tester,
  ) async {
    final sink = _CountingSink();
    final container = ProviderContainer(
      overrides: [
        syntheticInstrument,
        screenWakeLockProvider.overrideWithValue(_RecordingScreenWakeLock()),
        pulseClickerProvider.overrideWithValue(PulseClicker(sink: sink)),
      ],
    );
    addTearDown(container.dispose);
    Widget attempt(String id) => UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: AnimatedSwitcher(
            duration: attemptTransition,
            child: AttemptView(
              key: ValueKey(id),
              exercise: exerciseUnder(GuidanceContext.unguided),
              presentation: presentationFor(GuidanceContext.unguided),
              onFinish: (_) async {},
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(attempt('a'));
    await tester.tap(find.text('Ready'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(attempt('b'));
    await tester.pump(attemptSettle);

    expect(sink.feeds, 0, reason: 'no pulse from the replaced view');
    expect(
      container.read(attemptTranscriptProvider).recording,
      0,
      reason: 'no recording opened by the replaced view',
    );

    await tester.pump(attemptTransition * 2);
    expect(find.text('Ready'), findsOneWidget);
  });

  testWidgets('a surface for playing is on screen at every rung and phase', (
    tester,
  ) async {
    for (final guidance in GuidanceContext.ladder) {
      await pumpAttempt(tester, guidance);
      expect(find.byType(PianoKeyboard), findsOneWidget);

      await readyAndCountIn(tester);
      expect(
        find.byType(PianoKeyboard).evaluate().length +
            find.byType(crisp.MultiSystemView).evaluate().length,
        greaterThan(0),
        reason:
            'withdrawal takes information away, not the surfaces: the '
            'keyboard carries the echo, or the staff carries the transcript',
      );
    }
  });

  testWidgets('continuous cues stay marked through the attempt', (
    tester,
  ) async {
    await pumpAttempt(tester, GuidanceContext.continuouslyCued);
    expect(markers(tester), isNotEmpty);

    await readyAndCountIn(tester);

    expect(markers(tester), isNotEmpty);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('a preview is withdrawn at Ready and does not come back', (
    tester,
  ) async {
    await pumpAttempt(tester, GuidanceContext.notesPreviewedOnly);
    expect(markers(tester), isNotEmpty);

    await tester.tap(find.text('Ready'));
    await tester.pump();

    expect(
      markers(tester),
      isEmpty,
      reason:
          'the cue goes at Ready, which is what separates studying it '
          'from playing from memory',
    );
    await tester.pump(const Duration(milliseconds: 750 * 5));
    expect(markers(tester), isEmpty);
    expect(
      find.byType(crisp.MultiSystemView),
      findsWidgets,
      reason:
          'with the cue withdrawn, the staff is free to carry what is '
          'actually played',
    );
  });

  testWidgets('an unguided attempt never marks the notes', (tester) async {
    await pumpAttempt(tester, GuidanceContext.unguided);

    expect(markers(tester), isEmpty);
    await readyAndCountIn(tester);
    expect(markers(tester), isEmpty);
    expect(
      find.byType(crisp.MultiSystemView),
      findsWidgets,
      reason:
          'what the learner sees of the attempt is what they played, '
          'which says nothing about what was asked for',
    );
  });

  group('a cue written on a staff', () {
    PresentationConditions onStaff(GuidanceContext guidance) =>
        PresentationConditions(
          pitchCue: guidance.isMaterialSupplied ? PitchCue.full : PitchCue.none,
          cueModality: guidance.isMaterialSupplied ? CueModality.staff : null,
          motorCue: MotorCue.none,
          performanceFeedback: PerformanceFeedback.neutralEcho,
          tempoSupport: TempoSupport.countInOnly,
        );

    testWidgets('is drawn instead of marking the keys', (tester) async {
      await pumpAttempt(
        tester,
        GuidanceContext.continuouslyCued,
        presentation: onStaff(GuidanceContext.continuouslyCued),
      );

      expect(find.byType(crisp.MultiSystemView), findsWidgets);
      expect(
        markers(tester),
        isEmpty,
        reason:
            'the cue is on one surface at a time, and the keyboard is '
            'here to echo playing rather than to repeat the cue',
      );
    });

    testWidgets('is withdrawn like any other cue', (tester) async {
      await pumpAttempt(
        tester,
        GuidanceContext.notesPreviewedOnly,
        presentation: onStaff(GuidanceContext.notesPreviewedOnly),
      );
      expect(find.byType(crisp.MultiSystemView), findsWidgets);

      await readyAndCountIn(tester);

      expect(
        staffNotes(tester),
        0,
        reason:
            'the written notes go at Ready; the staff that remains is '
            'carrying the transcript, which is empty until something is '
            'played',
      );
    });

    testWidgets('never appears when nothing is supplied', (tester) async {
      await pumpAttempt(
        tester,
        GuidanceContext.unguided,
        presentation: onStaff(GuidanceContext.unguided),
      );

      expect(find.byType(crisp.MultiSystemView), findsNothing);
      expect(find.byType(crisp.GrandStaffView), findsNothing);
    });
  });

  testWidgets('an unguided attempt writes down what was played', (
    tester,
  ) async {
    await pumpAttempt(tester, GuidanceContext.unguided);
    await readyAndCountIn(tester);
    expect(staffNotes(tester), 0);

    final container = ProviderScope.containerOf(
      tester.element(find.byType(AttemptView)),
    );
    // The wrong notes, in a descending order the exercise never asks for:
    // the transcript says what arrived, not what was expected.
    container.read(demoInputProvider.notifier).playSequence(const [
      66,
      63,
      61,
      61,
    ]);
    await tester.pump(const Duration(seconds: 3));

    expect(
      staffNotes(tester),
      4,
      reason: 'a repeated note was played twice, so it is written twice',
    );
    expect(
      markers(tester),
      isEmpty,
      reason: 'nothing about the exercise appears next to what was played',
    );
  });

  testWidgets('input that recovers during the count-in does not end it', (
    tester,
  ) async {
    final finished = await pumpAttempt(tester, GuidanceContext.unguided);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AttemptView)),
    );
    await tester.tap(find.text('Ready'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    container
        .read(attemptTranscriptProvider.notifier)
        .interruptForTest(InputIntegrityFault.observationGap);
    await tester.pump();
    expect(finished, isEmpty, reason: 'not while the count-in runs');

    await tester.pump(const Duration(milliseconds: 500));
    container.invalidate(demoTemporalEventsProvider);
    await tester.pump();
    // Past the downbeat, which falls 3.4 s after Ready.
    await tester.pump(const Duration(seconds: 2));
    container.read(demoInputProvider.notifier).playChord({60});
    await tester.pump();

    expect(finished, isEmpty);
    expect(container.read(attemptTranscriptProvider).isInterrupted, isFalse);
    expect(container.read(attemptTranscriptProvider).transcript.length, 1);
  });

  testWidgets('a fault still there at the downbeat ends the attempt', (
    tester,
  ) async {
    final finished = await pumpAttempt(tester, GuidanceContext.unguided);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AttemptView)),
    );
    await tester.tap(find.text('Ready'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    container
        .read(attemptTranscriptProvider.notifier)
        .interruptForTest(InputIntegrityFault.observationGap);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();

    expect(finished, [AttemptTermination.inputInterrupted]);
  });

  testWidgets('an input reset interrupts the attempt', (tester) async {
    final finished = await pumpAttempt(tester, GuidanceContext.unguided);
    await readyAndCountIn(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AttemptView)),
    );
    container.read(demoInputProvider.notifier).playChord({60});
    await tester.pump();

    container.invalidate(demoTemporalEventsProvider);
    await tester.pump();
    await tester.pump();

    expect(finished, [AttemptTermination.inputInterrupted]);
    expect(container.read(attemptTranscriptProvider).isInterrupted, isTrue);
  });

  group('playing before the attempt', () {
    /// What the transcript holds right now.
    PerformanceTranscript transcriptIn(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(AttemptView)))
            .read(attemptTranscriptProvider)
            .transcript;

    testWidgets('is visible and is not evidence', (tester) async {
      await pumpAttempt(tester, GuidanceContext.unguided);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AttemptView)),
      );

      container.read(demoInputProvider.notifier).playSequence(const [60, 62]);
      await tester.pump(const Duration(seconds: 2));

      expect(
        container.read(inputActivityProvider).eventCount,
        greaterThan(0),
        reason: 'warming up is visible, and the keyboard reacts',
      );
      expect(
        transcriptIn(tester).isEmpty,
        isTrue,
        reason: 'an attempt that has not begun cannot have been played',
      );
    });

    testWidgets('does not make a later attempt look started', (tester) async {
      await pumpAttempt(tester, GuidanceContext.unguided);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AttemptView)),
      );
      container.read(demoInputProvider.notifier).playSequence(const [60, 62]);
      await tester.pump(const Duration(seconds: 2));

      await readyAndCountIn(tester);

      expect(
        transcriptIn(tester).isEmpty,
        isTrue,
        reason:
            'the transcript begins after the count-in, so noodling '
            'beforehand is not the opening of the performance',
      );
    });

    testWidgets('a note just after the downbeat counts before any frame', (
      tester,
    ) async {
      await pumpAttempt(tester, GuidanceContext.unguided);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AttemptView)),
      );
      await tester.tap(find.text('Ready'));
      await tester.pump();
      // The count-in starts once the screen settles, and its downbeat is four
      // beats of 750 ms later. The last frame lands just short of it.
      const downbeat = Duration(milliseconds: 400 + 750 * 4);
      await tester.pump(downbeat - const Duration(milliseconds: 6));

      // Struck 2 ms after the downbeat, with the next frame 5 ms after it.
      Timer(
        const Duration(milliseconds: 8),
        () => container.read(demoInputProvider.notifier).playChord({60}),
      );
      await tester.pump(const Duration(milliseconds: 11));

      expect(transcriptIn(tester).length, 1);
    });

    testWidgets('what arrives after the downbeat is', (tester) async {
      await pumpAttempt(tester, GuidanceContext.unguided);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AttemptView)),
      );

      await readyAndCountIn(tester);
      container.read(demoInputProvider.notifier).playSequence(const [60, 62]);
      await tester.pump(const Duration(seconds: 2));

      expect(transcriptIn(tester).length, 2);
    });
  });

  testWidgets('an attempt ends when the traversal is covered, not counted', (
    tester,
  ) async {
    final finished = await pumpAttempt(tester, GuidanceContext.unguided);
    await readyAndCountIn(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AttemptView)),
    );

    // C major, right hand, two octaves up and down: 29 positions, played here
    // with one extra note partway. Counting arrivals would stop at 29 and cut
    // off the last note of the scale. Realized from the exercise that was
    // actually pumped, so the two cannot drift apart.
    final realization = realize(exerciseUnder(GuidanceContext.unguided));
    final expectedNotes = [
      for (final moment in realization.moments)
        moment.noteFor(Hand.right)!.midiNote,
    ];
    container
        .read(demoInputProvider.notifier)
        .playSequence(
          [...expectedNotes]..insert(4, 61),
          tempo: DemoInputTempo.brisk,
        );
    await tester.pump(const Duration(seconds: 2));
    expect(finished, isEmpty, reason: 'the last note is held on screen first');

    await tester.pump(attemptResolve);
    expect(
      finished,
      hasLength(1),
      reason: 'the attempt ended once, after the whole traversal was covered',
    );
  });

  testWidgets('every rung counts in', (tester) async {
    for (final guidance in GuidanceContext.ladder) {
      await pumpAttempt(tester, guidance);
      await tester.tap(find.text('Ready'));
      await tester.pump();

      expect(
        find.text('Counting in'),
        findsOneWidget,
        reason:
            'tempo support is its own axis: the pulse is established '
            'whether or not the notes were shown',
      );
      expect(find.text('4'), findsOneWidget);

      // The count waits for the screen to hand the task to the bar before it
      // sounds anything.
      await tester.pump(attemptSettle);
      await tester.pump(const Duration(milliseconds: 750));
      expect(find.text('3'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 750 * 4));
      expect(find.text('Counting in'), findsNothing);
    }
  });

  testWidgets('tapping the count-in pauses before the attempt begins', (
    tester,
  ) async {
    final finished = await pumpAttempt(tester, GuidanceContext.unguided);
    await tester.tap(find.text('Ready'));
    await tester.pump(attemptSettle);
    await tester.pump(const Duration(milliseconds: 750 * 2));
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.text('Counting in'));
    await tester.pump();

    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Resume'), findsOneWidget);
    expect(find.text('Back to Ready'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Paused'), findsOneWidget);
    expect(finished, isEmpty);
  });

  testWidgets('resuming starts a fresh count-in', (tester) async {
    await pumpAttempt(tester, GuidanceContext.unguided);
    await tester.tap(find.text('Ready'));
    await tester.pump(attemptSettle);
    await tester.pump(const Duration(milliseconds: 750 * 2));
    await tester.tap(find.text('Counting in'));
    await tester.pump();

    await tester.tap(find.text('Resume'));
    await tester.pump();

    expect(find.text('Counting in'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 399));
    await tester.pump(const Duration(milliseconds: 750));
    expect(
      find.text('4'),
      findsOneWidget,
      reason: 'Resume leaves the same 400 ms to return to the keyboard',
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('back from a paused count-in restores Ready', (tester) async {
    await pumpAttempt(tester, GuidanceContext.notesPreviewedOnly);
    expect(markers(tester), isNotEmpty);
    await tester.tap(find.text('Ready'));
    await tester.pump();
    expect(markers(tester), isEmpty);
    await tester.tap(find.text('Counting in'));
    await tester.pump();

    await tester.tap(find.text('Back to Ready'));
    await tester.pump(attemptTransition);

    expect(find.text('Ready'), findsOneWidget);
    expect(markers(tester), isNotEmpty);
  });

  testWidgets('the count-in is outside the evidence window', (tester) async {
    await pumpAttempt(tester, GuidanceContext.unguided);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AttemptView)),
    );
    await tester.tap(find.text('Ready'));
    await tester.pump(attemptSettle);
    container.read(demoInputProvider.notifier).playChord({60});
    await tester.pump();

    expect(container.read(attemptTranscriptProvider).isEmpty, isTrue);

    await tester.pump(const Duration(milliseconds: 750 * 4));
    container.read(demoInputProvider.notifier).playChord({62});
    await tester.pump();
    expect(container.read(attemptTranscriptProvider).length, 1);
  });

  testWidgets('finishing commits what was played, asking nothing', (
    tester,
  ) async {
    final finished = await pumpAttempt(tester, GuidanceContext.unguided);
    await readyAndCountIn(tester);

    await tester.tap(find.text('Done'));
    await tester.pump();

    expect(
      finished,
      hasLength(1),
      reason: 'what arrived on the wire is the evidence',
    );
    expect(
      find.text('Clean'),
      findsNothing,
      reason: 'nobody is asked how it went once the app can read it',
    );
  });

  testWidgets('a new attempt does not inherit the last one\'s notes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(overrides: [syntheticInstrument]);
    addTearDown(container.dispose);

    Future<void> mount(Key key) => tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: AttemptView(
              key: key,
              exercise: exerciseUnder(GuidanceContext.unguided),
              presentation: presentationFor(GuidanceContext.unguided),
              onFinish: (_) async {},
              onDecline: (_) async {},
            ),
          ),
        ),
      ),
    );

    await mount(const ValueKey('first'));
    await readyAndCountIn(tester);
    container.read(demoInputProvider.notifier).playSequence(const [60, 62, 64]);
    await tester.pump(const Duration(seconds: 3));
    expect(container.read(attemptTranscriptProvider).length, 3);

    // Closing an attempt reads the transcript after recording has stopped, so
    // those notes are still here when the next attempt is put on screen.
    await mount(const ValueKey('second'));
    await tester.pump();

    expect(
      container.read(attemptTranscriptProvider).length,
      0,
      reason:
          'those notes belong to the attempt that recorded them, and this '
          'screen can be asked about its own before it has played any',
    );
  });

  group('the probe an acquisition attempt earned', () {
    final probe = Exercise.linear(
      material: TechnicalMaterial('C', ScaleForm.major),
      hands: HandConfiguration.right,
      octaves: 1,
      direction: ExerciseDirection.up,
      tempoBpm: 60,
      guidance: GuidanceContext.continuouslyCued,
    );

    Future<void> pumpProbe(
      WidgetTester tester, {
      ChallengeBypass? admittedBy,
    }) async {
      tester.view.physicalSize = const Size(1400, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [syntheticInstrument],
          child: MaterialApp(
            home: Scaffold(
              body: AttemptView(
                key: ValueKey(admittedBy),
                exercise: probe,
                presentation: presentationFor(probe.guidance, exercise: probe),
                admittedBy: admittedBy,
                onFinish: (_) async {},
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('says the tempo is back, on its own screen', (tester) async {
      await pumpProbe(tester, admittedBy: ChallengeBypass.acquisitionProbe);

      // Read off the probe rather than handed forward, so it is still right
      // when the probe arrives long after the work that earned it.
      expect(find.textContaining('60 bpm'), findsOneWidget);
      expect(find.text('Back at 60 BPM this time.'), findsOneWidget);
    });

    testWidgets('says nothing extra for ordinary work', (tester) async {
      await pumpProbe(tester);

      expect(find.textContaining('60 bpm'), findsOneWidget);
      expect(find.text('Back at 60 BPM this time.'), findsNothing);
    });
  });

  testWidgets(
    'a repeated arpeggio follows the second traversal on the same staff',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final parent = Exercise.linear(
        material: ArpeggioMaterial('C', ArpeggioQuality.major),
        hands: HandConfiguration.right,
        octaves: 1,
        direction: ExerciseDirection.up,
        guidance: GuidanceContext.continuouslyCued,
      );
      final task = AcquisitionScaffold.unmeteredRepetitions(2).taskFor(parent);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [syntheticInstrument],
          child: MaterialApp(
            home: Scaffold(
              body: AttemptView(
                exercise: parent,
                presentation: presentationFor(
                  parent.guidance,
                  exercise: parent,
                  acquisition: task,
                ),
                acquisition: task,
                onFinish: (_) async {},
              ),
            ),
          ),
        ),
      );
      expect(find.textContaining('Play this twice'), findsOneWidget);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(AttemptView)),
      );
      await tester.tap(find.text('Ready'));
      await tester.pump();
      for (final moment in realizeAcquisition(task).moments) {
        container.read(demoInputProvider.notifier).playChord({
          moment.notes.single.midiNote,
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final staff = tester.widget<FittedStaff>(find.byType(FittedStaff));
        expect(staff.highlightedIds!.value, {
          staffElementId(Hand.right, moment.position % 4),
        });
      }
      expect(find.text('Done'), findsOneWidget);
    },
  );

  group('a supported acquisition attempt', () {
    final parent = Exercise.linear(
      material: TechnicalMaterial('C', ScaleForm.major),
      hands: HandConfiguration.right,
      octaves: 1,
      direction: ExerciseDirection.up,
      tempoBpm: 60,
      guidance: GuidanceContext.continuouslyCued,
    );
    final task = AcquisitionTask.unmeteredTraversal(parent);

    Future<List<AttemptTermination>> pumpAcquisition(
      WidgetTester tester, {
      Stream<InputTemporalEvent>? events,
    }) async {
      tester.view.physicalSize = const Size(1400, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final finished = <AttemptTermination>[];
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            syntheticInstrument,
            if (events != null)
              inputTemporalEventsProvider.overrideWith((ref) => events),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AttemptView(
                key: const ValueKey('acquisition'),
                exercise: parent,
                presentation: presentationFor(
                  parent.guidance,
                  exercise: parent,
                  acquisition: task,
                ),
                acquisition: task,
                onFinish: (completion) async =>
                    finished.add(completion.termination),
              ),
            ),
          ),
        ),
      );
      return finished;
    }

    testWidgets('states the task without stating a tempo', (tester) async {
      await pumpAcquisition(tester);

      // A tempo on screen reads as a target, and this task removed the
      // obligation rather than lowering it.
      expect(find.text('C major'), findsOneWidget);
      expect(find.text('RIGHT HAND'), findsOneWidget);
      expect(find.textContaining('bpm'), findsNothing);
      expect(
        find.text('Practice this at your own pace. Tap Done when finished.'),
        findsOneWidget,
      );
    });

    testWidgets('goes from Ready straight to playing', (tester) async {
      await pumpAcquisition(tester);
      await tester.tap(find.text('Ready'));
      await tester.pump();

      // No count-in state at all, not even an empty one: a pulse of zero beats
      // would be a fiction, and the screen must not look like a count-in that
      // failed to start.
      expect(find.text('Counting in'), findsNothing);
      expect(find.text('Ready'), findsNothing);
      expect(find.text('Playing at your own pace'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
    });

    testWidgets('silence never ends it', (tester) async {
      final finished = await pumpAcquisition(tester);
      await tester.tap(find.text('Ready'));
      await tester.pump();

      // Long past every window an ordinary attempt has. A wait is the reading
      // this task exists to take, so nothing may treat it as a signal to stop.
      await tester.pump(const Duration(minutes: 10));

      expect(finished, isEmpty);
      expect(find.text('Playing at your own pace'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
    });

    for (final repairLastNote in [false, true]) {
      testWidgets(
        repairLastNote
            ? 'keeps recording a final-note repair until Done'
            : 'a clean traversal still waits for Done',
        (tester) async {
          final events = StreamController<InputTemporalEvent>();
          addTearDown(events.close);
          final finished = await pumpAcquisition(tester, events: events.stream);
          // The source opens its observation; nothing can be recorded before
          // one is live.
          events.add(
            InputTemporalResetEvent(
              timestampMs: 0,
              snapshot: InputTemporalSnapshot.silent,
            ),
          );
          await tester.pump();
          final container = ProviderScope.containerOf(
            tester.element(find.byType(AttemptView)),
          );
          final notes = [
            for (final moment in realizeAcquisition(task).moments)
              moment.notes.single.midiNote,
          ];
          await tester.tap(find.text('Ready'));
          await tester.pump();

          Future<void> play(int note, int index) async {
            events.add(
              InputTemporalNoteOnEvent(
                timestampMs: 1000 + index * 600,
                timing: TimingAvailable((1000 + index * 600) * 1000),
                noteNumber: note,
                velocity: 100,
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 600));
          }

          for (final (index, note) in notes.indexed) {
            await play(
              repairLastNote && index == notes.length - 1 ? note + 1 : note,
              index,
            );
          }
          expect(finished, isEmpty);
          if (repairLastNote) await play(notes.last, notes.length);
          await tester.tap(find.text('Done'));
          await tester.pumpAndSettle();

          expect(finished, [AttemptTermination.learnerStopped]);
          final capture = container.read(attemptTranscriptProvider);
          expect(capture.length, notes.length + (repairLastNote ? 1 : 0));
          final observation = observeAcquisition(
            task: task,
            transcript: capture.transcript,
          );
          expect(
            observation.completion,
            repairLastNote
                ? AcquisitionCompletion.completedWithCorrections
                : AcquisitionCompletion.completedCleanly,
          );
          expect(observation.earnsParentProbe, !repairLastNote);
        },
      );
    }

    testWidgets('ends when the learner says so', (tester) async {
      final finished = await pumpAcquisition(tester);
      await tester.tap(find.text('Ready'));
      await tester.pump();
      await tester.pump(const Duration(minutes: 3));
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(finished, [AttemptTermination.learnerStopped]);
    });
  });
}

class _RecordingScreenWakeLock implements ScreenWakeLock {
  final states = <bool>[];

  @override
  Future<void> setEnabled(bool enabled) async => states.add(enabled);
}

/// An audio engine that counts what it is handed and how often it is let go.
class _CountingSink implements PulseAudioSink {
  int feeds = 0;
  int releases = 0;

  @override
  void setInterruptionCallback(void Function()? callback) {}

  @override
  void setFeedCallback(void Function(int)? callback) {}

  @override
  Future<void> prepare({
    required int sampleRate,
    required int feedThreshold,
  }) async {}

  @override
  Future<void> feed(PcmArrayInt16 frames) async => feeds++;

  @override
  Future<void> release() async => releases++;
}

/// An audio engine that accepts everything it is offered, asking for the next
/// chunk as soon as it has taken one.
class _DrainingSink implements PulseAudioSink {
  void Function(int)? _onFeed;

  @override
  void setInterruptionCallback(void Function()? callback) {}

  @override
  void setFeedCallback(void Function(int)? callback) => _onFeed = callback;

  @override
  Future<void> prepare({
    required int sampleRate,
    required int feedThreshold,
  }) async {}

  @override
  Future<void> feed(PcmArrayInt16 frames) async {
    scheduleMicrotask(() => _onFeed?.call(0));
  }

  @override
  Future<void> release() async {}
}
