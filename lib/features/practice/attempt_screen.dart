import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keyrecall_domain/keyrecall_domain.dart';
import 'package:keyrecall_input_sources/keyrecall_input_sources.dart';
import 'package:keyrecall_journal/keyrecall_journal.dart';
import 'package:keyrecall_midi/keyrecall_midi.dart';
import 'package:keyrecall_practice/keyrecall_practice.dart';
import 'package:keyrecall_scheduler/keyrecall_scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../../layout.dart';
import '../../motion.dart';
import '../../theme_mode.dart';
import '../../wordmark.dart';
import '../audio/pulse_clicker.dart';
import '../audio/pulse_schedule.dart';
import '../fluency/fluency_screen.dart';
import '../input/input.dart';
import '../piano/piano.dart';
import 'acquisition_review.dart';
import 'attempt_ownership.dart';
import 'attempt_review.dart';
import 'attempt_transcript.dart';
import 'cue_semantics.dart';
import 'goal_progress.dart';
import 'goal_progress_screen.dart';
import 'developer_screen.dart';
import 'exercise_presentation.dart';
import 'fingering.dart';
import 'focus_sheet.dart';
import 'hands_icon.dart';
import 'item_lines.dart';
import 'latency_probe.dart';
import 'loop_failure.dart';
import 'goal_screen.dart';
import 'keyboard_size.dart';
import 'practice_providers.dart';
import 'presentation_exposure.dart';
import 'presentation_policy.dart';
import 'profile_avatar.dart';
import 'scheduler_benchmark.dart';
import 'profiles_screen.dart';
import 'screen_wake_lock.dart';
import 'staff_cue.dart';
import 'task_help.dart';
import 'goal_progress_providers.dart';

/// The pause between pressing Ready and the first counted beat.
///
/// The transition, and a moment on the other side of it. The count-in is the
/// cue to start playing, and sounding it while the screen is still moving asks
/// somebody to read a new layout and catch a beat at the same time.
const Duration attemptSettle = Duration(milliseconds: 400);

/// How long a completed traversal stays on screen before the review replaces
/// it, so the last note is seen to land. Pacing rather than motion, so reduced
/// motion keeps it.
const Duration attemptResolve = Duration(milliseconds: 220);

/// The space under the last thing on the practice screen.
const double _bottomInset = 16;

/// How much taller a text button is than the text in it.
///
/// Material gives one a touch target whatever its text measures, and half of
/// what that adds sits under the words as space nobody asked for.
const double _touchTargetSlack = 14;

/// The app's home: one exercise, presented.
///
/// The screen is the same at every rung. A task statement says what was asked
/// for, an instrument shows what the learner is playing, and guidance controls
/// only what information is placed on that instrument: withdrawal takes the
/// markers away, not the keyboard.
///
/// Tempo is a separate axis, which is why the count-in runs at every rung: it
/// establishes the requested pulse and carries no pitch information. See
/// `presentationFor`.
///
/// The seam this screen must not cross: it presents what an exercise asks for
/// and it echoes what arrived from the instrument, and it never compares them.
/// The markers are a set of pitches with no order, and the echo is the live
/// note state, so neither can say where in the scale the learner is.
class AttemptScreen extends ConsumerStatefulWidget {
  const AttemptScreen({super.key});

  @override
  ConsumerState<AttemptScreen> createState() => _AttemptScreenState();
}

class _AttemptScreenState extends ConsumerState<AttemptScreen> {
  /// The attempt whose review has been read and dismissed.
  ///
  /// Held here rather than in the loop, because whether someone has finished
  /// looking at a screen is not something the practice history should carry.
  String? _reviewed;

  /// The attempt being played right now, if one is.
  ///
  /// The bar keeps its place and changes what it holds: nothing on it is
  /// usable with both hands on the keys, so for the length of the attempt it
  /// carries the task instead, and the screen below it is only what is being
  /// played. It comes back by itself: an attempt that ends puts a different
  /// one on screen.
  String? _playing;

  /// The supported attempt whose transition has been dismissed.
  String? _acquisitionReviewed;

  /// The goal count before the attempt just reviewed covered something, which
  /// the bar counts up from when it comes back.
  ///
  /// An event rather than a state: handed to the bar for the one frame that
  /// builds it, so a bar rebuilt later for any other reason shows the count as
  /// it is.
  int? _countFrom;

  /// What the loop has decided next, as a transition can describe it.
  ///
  /// The scheduler decides ordinary work and supported work alike, so this
  /// answers for both. Orientation only: the material and, where there is one,
  /// the reason the next thing is different. The Ready screen states the task.
  NextPracticePreview? _upNext(PracticeLoopState state, AttemptRecord? after) {
    if (state.presented case final presented?) {
      return NextPracticePreview(
        material: presented.exercise.material,
        direction: challengeDirectionOf(
          presented.decision.decision.challengeBypass,
        ),
        explanation: after == null
            ? (presented.decision.decision.challengeBypass ==
                      ChallengeBypass.acquisitionProbe
                  ? restoredTempoLine(presented.exercise)
                  : metronomeLine(presented.decision.decision.challengeBypass))
            : reasonForNext(
                decision: presented.decision.decision,
                next: presented.exercise,
                previous: after.exercise,
              ),
      );
    }
    if (state.acquisition case final offered?) {
      return NextPracticePreview(
        material: offered.task.parent.material,
        explanation: 'Practice this at your own pace.',
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: attemptTransition,
    switchInCurve: attemptCurve,
    switchOutCurve: attemptCurve,
    child: _screen(),
  );

  /// The attempt, its review, or what stands in for either, keyed by which of
  /// them it is so a change between them is a transition.
  Widget _screen() {
    final loop = ref.watch(practiceLoopProvider);
    final notifier = ref.read(practiceLoopProvider.notifier);

    // The attempt just finished takes the screen until it is dismissed, even
    // though the next exercise is already decided behind it. That is the point:
    // the decision happens while the review is being read, so Continue never
    // waits.
    final committed = loop.value?.lastCommitted;
    if (committed != null && committed.identity.attemptId != _reviewed) {
      final history = loop.value!.session.journal.records;
      final coverage = switch (ref.watch(goalTargetsProvider)) {
        final targets? => coverageProgressFor(
          committed,
          history: history,
          targets: targets,
          focused: loop.value!.plan.focus?.isExclusive ?? false,
        ),
        null => null,
      };
      return Scaffold(
        key: ValueKey(('review', committed.identity.attemptId)),
        // The review is still about the attempt that just ran, so the bar
        // keeps holding it. Continue hands the screen back, and the bar comes
        // back with it.
        appBar: _PracticeAppBar(
          running: _playing == null ? null : committed.exercise,
        ),
        body: AttemptReview(
          record: committed,
          history: history,
          instrument: ref.watch(instrumentReadinessProvider),
          reading: loop.value?.lastReading,
          timingShortfall: loop.value?.lastTimingShortfall,
          coverage: coverage,
          next: _upNext(loop.value!, committed),
          continues: loop.value?.acquisition != null,
          onExposed: (exposure) => notifier.recordFeedbackExposure(
            record: committed,
            postAttemptFeedback: exposure.feedback,
            progress: exposure.progress,
          ),
          onNext: () {
            setState(() {
              _reviewed = committed.identity.attemptId;
              _countFrom = coverage?.coveredBefore;
            });
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => _countFrom = null,
            );
          },
        ),
      );
    }

    // A supported attempt closes the way an ordinary one does. It produces no
    // outcome, so the screen carries none, but going straight to another Ready
    // reads as the app skipping a step and leaves the restored tempo unsaid.
    final closed = loop.value?.lastAcquisition;
    if (closed != null && closed.identity.attemptId != _acquisitionReviewed) {
      return AcquisitionReview(
        key: ValueKey(('acquisitionReview', closed.identity.attemptId)),
        record: closed,
        next: _upNext(loop.value!, null),
        continues: loop.value?.acquisition != null,
        onNext: () =>
            setState(() => _acquisitionReviewed = closed.identity.attemptId),
      );
    }

    // Carried rather than looked up again when the attempt ends: what closes
    // an attempt names the session that issued it, so a completion that
    // arrives after the ground moved lands nowhere instead of on whoever is
    // selected by then.
    final attempt = loop.value?.attempt;
    final attemptId = attempt?.attemptId;
    if (_playing != attemptId) _playing = null;

    final presenting = switch (loop) {
      // Supported acquisition, which is the same screen with one demand
      // removed rather than a mode of its own.
      AsyncData(:final value) when value.acquisition != null => AttemptView(
        // Keyed on the presentation, not the task. Two offers of the same
        // task are two attempts at it, and a shared key would hand the
        // second one the first one's finished state.
        key: ValueKey(value.acquisition!.attemptId),
        exercise: value.acquisition!.task.parent,
        presentation: presentationForTask(value.acquisition!.task),
        acquisition: value.acquisition!.task,
        metBefore: value.hasMet(value.acquisition!.task.parent.material),
        menu: const _PracticeActions(folded: true),
        onFinish: (completion) =>
            notifier.finishAcquisition(completion, attempt: attempt!),
        onUnderWay: () => setState(() => _playing = attemptId),
        onBackToReady: () => setState(() => _playing = null),
      ),
      AsyncData(:final value) when value.exercise != null => AttemptView(
        // A new decision restarts the view at Ready rather than inheriting
        // the previous attempt's phase.
        key: ValueKey(attemptId),
        exercise: value.exercise!,
        presentation: presentationFor(
          value.exercise!.guidance,
          exercise: value.exercise!,
          admittedBy: value.presented?.decision.decision.challengeBypass,
        ),
        metBefore: value.hasMet(value.exercise!.material),
        admittedBy: value.presented?.decision.decision.challengeBypass,
        menu: const _PracticeActions(folded: true),
        onFinish: (completion) =>
            notifier.finish(completion, attempt: attempt!),
        onDecline: (completion) =>
            notifier.decline(completion, attempt: attempt!),
        onUnderWay: () => setState(() => _playing = attemptId),
        onBackToReady: () => setState(() => _playing = null),
      ),
      AsyncData(:final value) => _NothingToPlay(state: value),
      AsyncError(:final error, :final stackTrace) => LoopFailure(
        error: error,
        stackTrace: stackTrace,
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };

    return Scaffold(
      key: ValueKey(('attempt', attemptId)),
      // A short window gives an exercise the bar's height, and the view
      // carries the bar's controls itself.
      appBar: Layout.of(context).isShort && presenting is AttemptView
          ? null
          : _PracticeAppBar(
              countFrom: _countFrom,
              running: _playing == null
                  ? null
                  : loop.value?.exercise ??
                        loop.value?.acquisition?.task.parent,
              // A stated tempo reads as a target, and this task removed the
              // obligation rather than lowering it.
              showsTempo: loop.value?.acquisition == null,
            ),
      // Deciding is not presenting, and building is not presenting either.
      // What discharges a probe earned by supported work is the exercise
      // reaching a learner: drawn, on the route in front, with the app on
      // screen. The session decides whether the report stands, so a refusal
      // leaves the question to be asked again next frame.
      body: attempt == null
          ? presenting
          : ExposureGate(
              presentation: attempt,
              onExposed: () => notifier.acknowledgePresentation(attempt),
              child: presenting,
            ),
    );
  }
}

/// A painted surface and what it says, for a reader who cannot see it.
///
/// The painting contributes nothing of its own: marked keys and engraved
/// noteheads have no semantics, and the ones a renderer does supply would be a
/// second, ungoverned account of what is on screen. A null description leaves
/// the surface out of the tree entirely, which is what a withdrawn cue is.
///
/// A surface that is also something to operate keeps its controls reachable
/// with [keepsControls]. Its painting still says nothing of its own.
class _Described extends StatelessWidget {
  const _Described(
    this.fragments, {
    required this.child,
    this.keepsControls = false,
  });

  /// What this surface is saying, one fragment per channel. Each is null when
  /// its channel is closed, so a withdrawn cue takes its sentence with it and
  /// leaves whatever else the surface is still permitted to say.
  final List<String?> fragments;

  final Widget child;

  /// Whether the controls on the surface stay in the semantics tree.
  final bool keepsControls;

  @override
  Widget build(BuildContext context) {
    final said = fragments.nonNulls.join(' ');
    final painted = keepsControls ? child : ExcludeSemantics(child: child);
    return said.isEmpty
        ? painted
        : Semantics(container: true, label: said, child: painted);
  }
}

/// The bar over every practice state: the app's name, the instrument, and a
/// menu holding everything else.
///
/// The instrument is the one control kept out of the menu, because connecting
/// one is the only setup this app has and it is what somebody reaches for when
/// notes are not arriving. Everything that is a setting goes behind the menu,
/// which is where the settings this app has yet to grow will go too.
class _PracticeAppBar extends StatelessWidget implements PreferredSizeWidget {
  const _PracticeAppBar({this.running, this.showsTempo = true, this.countFrom});

  /// The attempt under way, whose task the bar carries instead of the app's
  /// name and its controls.
  final Exercise? running;

  /// Whether a tempo was asked for at all.
  final bool showsTempo;

  /// The goal count to rise from, after a review that raised it.
  final int? countFrom;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final task = running;
    final reduced = Motion.of(context).reduced;

    return AppBar(
      // Both of them sit where a name sits, against the leading edge.
      centerTitle: false,
      title: AnimatedSwitcher(
        duration: attemptTransition,
        // The name and the controls are gone before the task arrives, so
        // nothing is read through anything else: what animates is the task
        // rising into the room they left.
        //
        // The outgoing child's animation counts down from one, so the interval
        // that clears it early sits at the top of the range and the one that
        // holds the arriving child back sits in the middle. They do not
        // overlap: out by a fifth of the way through, in from a third.
        switchOutCurve: const Interval(0.8, 1),
        switchInCurve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
        // Against the leading edge while both are in the tree. The default
        // centers them, which lands the arriving one in the middle of the bar
        // and slides it left once the other is gone.
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.centerLeft,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: reduced
              ? child
              : SlideTransition(
                  position: Tween(
                    begin: const Offset(0, 0.6),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
        ),
        child: task == null
            ? const Wordmark(key: ValueKey('wordmark'))
            : _RunningTask(
                task,
                showsTempo: showsTempo,
                key: const ValueKey('task'),
              ),
      ),
      actions: [
        // Gone at once rather than animated out. They are what the task is
        // replacing, and a control sliding around underneath it reads as two
        // things happening instead of one.
        if (task == null)
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: attemptTransition,
            curve: const Interval(0.35, 1),
            builder: (context, arrival, child) =>
                Opacity(opacity: arrival, child: child),
            child: _PracticeActions(countFrom: countFrom),
          ),
      ],
    );
  }
}

/// The controls the practice bar holds.
///
/// Folded, they are one menu, for a window with no bar to hold them.
class _PracticeActions extends ConsumerWidget {
  const _PracticeActions({this.folded = false, this.countFrom});

  final bool folded;
  final int? countFrom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roster = ref.watch(profileRosterProvider).value ?? const [];
    final active = roster.where((summary) => summary.isActive).toList();
    final profile = active.isEmpty ? null : active.single.profile;

    if (folded) return _MenuButton(profile: profile, folded: true);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _GoalProgressButton(countFrom: countFrom),
        // First of the controls, because it is the only one of them about
        // what is practiced rather than about the app around it.
        const _FocusButton(),
        // Only when MIDI is the source: reading the connection state starts
        // the Bluetooth stack, which the synthetic instrument has no use for.
        if (ref.watch(inputSourceProvider) == InputSourceKind.midi)
          const _InstrumentButton(),
        _MenuButton(
          profile: profile,
          // Who is practicing is worth saying on the bar only where it is in
          // question. On an install with one profile it is nobody's doubt,
          // and a colored disc where the menu goes would be decoration.
          showsProfile: roster.length > 1,
        ),
      ],
    );
  }
}

/// The task as the bar carries it while it is being played.
///
/// The statement's own words, in the room a bar has: the scale keeps its name,
/// the hand becomes its mark, and the rest runs on one line under it. A
/// learner glancing up mid-scale is checking what they were asked for, which
/// is the same question the statement answers with the whole screen.
class _RunningTask extends StatelessWidget {
  const _RunningTask(this.exercise, {this.showsTempo = true, super.key});

  final Exercise exercise;

  /// Whether a tempo was asked for at all.
  final bool showsTempo;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final conditions = exercise.conditions;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        HandsIcon(conditions.hands, size: 20),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // The tempo rides on the identity's line as a small trailing
              // item, where it takes a predictable amount of room and leaves
              // the name the rest. It is not part of the name: a tempo is an
              // execution condition, and joining the two would say a scale at
              // 60 and the same scale at 100 were different material.
              Row(
                children: [
                  Flexible(
                    child: Text(
                      materialName(exercise.material),
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (showsTempo) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${conditions.tempoBpm.round()} bpm',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
              // The hand is the mark at the front of the row, so the line
              // under the name says what is left: how it runs, and how far.
              Text(
                '${traversalName(conditions)} · '
                '${octavesName(conditions.octaves)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Everything the practice screen offers that is not the instrument.
///
/// Wears the active profile's color where more than one person practices
/// here, so a glance at the bar says whose history the next attempt lands in.
///
/// Folded, it holds the bar's other controls too, ahead of its own.
class _MenuButton extends ConsumerWidget {
  const _MenuButton({
    required this.profile,
    this.showsProfile = false,
    this.folded = false,
  });

  final Profile? profile;
  final bool showsProfile;
  final bool folded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);
    final theme = Theme.of(context);

    return PopupMenuButton<VoidCallback>(
      onSelected: (open) => open(),
      icon: showsProfile && profile != null
          ? ProfileAvatar(profile: profile!, radius: 15)
          : null,
      itemBuilder: (context) => [
        if (folded) ..._barItems(context, ref, theme),
        PopupMenuItem(
          value: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => const ProfilesScreen(),
            ),
          ),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: profile == null
                ? const Icon(Icons.people_outline)
                : ProfileAvatar(profile: profile!, radius: 16),
            title: Text(profile?.displayName ?? 'Profiles'),
          ),
        ),
        PopupMenuItem(
          value: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (context) => const GoalScreen()),
          ),
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.flag_outlined),
            title: Text('Goal'),
          ),
        ),
        PopupMenuItem(
          value: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => const FluencyScreen(),
            ),
          ),
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.insights_outlined),
            title: Text('Fluency'),
          ),
        ),
        // A learner practices at whatever hour they have, and the palette the
        // system picked is not always the one that suits the room.
        PopupMenuItem(
          value: () => ref.read(themeModeProvider.notifier).advance(),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(switch (themeMode) {
              ThemeMode.system => Icons.brightness_auto_outlined,
              ThemeMode.light => Icons.light_mode_outlined,
              ThemeMode.dark => Icons.dark_mode_outlined,
            }),
            title: const Text('Theme'),
            trailing: Text(
              themeModeName(themeMode),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
        // Temporary, and deliberately not behind the build-mode check the
        // developer screen is: what it measures is release-build scheduling cost
        // on real hardware, which is the one thing a profile build cannot say.
        PopupMenuItem(
          value: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => const SchedulerBenchmarkScreen(),
            ),
          ),
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.speed),
            title: Text('Scheduler benchmark'),
          ),
        ),
        // A profile build is how this gets taken to a real instrument across the
        // room, and a release build is what a learner sees.
        if (!kReleaseMode)
          PopupMenuItem(
            value: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) => const DeveloperScreen(),
              ),
            ),
            child: const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.build_outlined),
              title: Text('Developer'),
            ),
          ),
      ],
    );
  }

  /// The controls the bar holds beside this menu, as items of it.
  List<PopupMenuEntry<VoidCallback>> _barItems(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
  ) {
    final progress = ref.watch(goalProgressProvider);
    final plan = ref.watch(practicePlanProvider).value ?? PracticePlan.normal;
    final midi = ref.watch(inputSourceProvider) == InputSourceKind.midi;
    final connection = midi ? ref.watch(midiConnectionStateProvider) : null;
    final quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    return [
      if (progress != null)
        PopupMenuItem(
          value: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => const GoalProgressScreen(),
            ),
          ),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.flag_outlined),
            title: const Text('Progress'),
            trailing: Text(
              '${progress.covered}/${progress.total}',
              style: quiet,
            ),
          ),
        ),
      PopupMenuItem(
        value: () => showFocusSheet(context),
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            Icons.filter_alt,
            color: plan.isFocused ? theme.colorScheme.primary : null,
          ),
          title: const Text('Focus'),
          trailing: Text(plan.focus?.label ?? 'None', style: quiet),
        ),
      ),
      if (connection != null)
        PopupMenuItem(
          value: () => MidiDeviceSheet.show(context),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              connection.isConnected ? Icons.piano : Icons.piano_off,
              color: connection.isConnected ? null : theme.colorScheme.error,
            ),
            title: Text(
              connection.isConnected
                  ? connection.deviceDisplayName ?? 'Instrument'
                  : 'No instrument',
            ),
          ),
        ),
      const PopupMenuDivider(),
    ];
  }
}

/// How much of a goal with a finish line has been demonstrated, and the way
/// to its breakdown.
///
/// A count and nothing else. The practice screen is for practicing, so what is
/// left is one tap away rather than laid out here, and where the goal has no
/// finish line this takes no room at all.
class _GoalProgressButton extends ConsumerStatefulWidget {
  const _GoalProgressButton({this.countFrom});

  /// The count shown first, rising to the current one once the screen has
  /// settled.
  final int? countFrom;

  @override
  ConsumerState<_GoalProgressButton> createState() =>
      _GoalProgressButtonState();
}

class _GoalProgressButtonState extends ConsumerState<_GoalProgressButton> {
  int? _shown;
  Timer? _rise;

  @override
  void initState() {
    super.initState();
    if (widget.countFrom case final from?) {
      _shown = from;
      _rise = Timer(attemptTransition * 2, () => setState(() => _shown = null));
    }
  }

  @override
  void dispose() {
    _rise?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final progress = ref.watch(goalProgressProvider);
    final plan = ref.watch(practiceLoopProvider).value?.plan;
    if (progress == null || plan == null) return const SizedBox.shrink();
    final count = _shown ?? progress.covered;
    final reduced = Motion.of(context).reduced;
    return TextButton.icon(
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => const GoalProgressScreen(),
        ),
      ),
      icon: const Icon(Icons.flag_outlined, size: 18),
      label: Semantics(
        label:
            '${coverageScopeName(plan)}, ${progress.covered} of '
            '${progress.total} demonstrated',
        excludeSemantics: true,
        child: AnimatedSwitcher(
          duration: attemptTransition,
          switchInCurve: attemptCurve,
          switchOutCurve: attemptCurve,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: reduced
                ? child
                : SlideTransition(
                    // Up and out, and up from below in its place.
                    position: Tween(
                      begin: Offset(
                        0,
                        child.key == ValueKey(count) ? 0.5 : -0.5,
                      ),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
          ),
          child: Text('$count/${progress.total}', key: ValueKey(count)),
        ),
      ),
    );
  }
}

/// What practice is drawing from, and the way to change it.
///
/// An icon rather than a row across the screen. A focus is exceptional intent
/// and practicing normally is not a mode anybody has to manage, so the default
/// state should take no room and say nothing. Selected styling is what an
/// active focus gets: somebody returning three days later has to be able to
/// see that something is in force, and the label says which.
class _FocusButton extends ConsumerWidget {
  const _FocusButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plan = ref.watch(practicePlanProvider).value ?? PracticePlan.normal;
    final tooltip = focusButtonLabel(plan);

    // The same glyph either way, so the control keeps one identity. What
    // changes is the container it sits in and the color of the mark, which is
    // two cues for one binary state and no new symbol to learn.
    return plan.isFocused
        ? IconButton.filledTonal(
            tooltip: tooltip,
            color: Theme.of(context).colorScheme.primary,
            onPressed: () => showFocusSheet(context),
            icon: const Icon(Icons.filter_alt),
          )
        : IconButton(
            tooltip: tooltip,
            onPressed: () => showFocusSheet(context),
            icon: const Icon(Icons.filter_alt),
          );
  }
}

/// Whether an instrument is connected, and the way to connect one.
class _InstrumentButton extends ConsumerWidget {
  const _InstrumentButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = ref.watch(midiConnectionStateProvider);
    return IconButton(
      tooltip: connection.isConnected
          ? 'Connected to ${connection.deviceDisplayName ?? 'an instrument'}'
          : 'No instrument connected',
      onPressed: () => MidiDeviceSheet.show(context),
      icon: Icon(connection.isConnected ? Icons.piano : Icons.piano_off),
      color: connection.isConnected
          ? null
          : Theme.of(context).colorScheme.error,
    );
  }
}

/// Where the learner is within one attempt.
enum _Phase {
  /// Task stated, cue shown if the rung supplies one, nothing running. Ends
  /// when the learner says they are ready.
  ready,

  /// The pulse being counted in. At the previewed rung the cue is already
  /// gone: it is withdrawn at Ready, not at the first note, so studying it and
  /// performing from memory have a clean boundary.
  countIn,

  /// The count-in has been interrupted before the observation begins.
  paused,

  /// The attempt itself.
  playing,

  /// Over, and being committed.
  finishing,
}

/// One exercise, from Ready through the count-in to what happened.
///
/// Split from [AttemptScreen] so the guidance rungs can be driven directly:
/// the screen's job is wiring the loop, and this one's is everything the
/// learner sees and does.
class AttemptView extends ConsumerStatefulWidget {
  const AttemptView({
    required this.exercise,
    required this.presentation,
    required this.onFinish,
    this.onDecline,
    this.onUnderWay,
    this.onBackToReady,
    this.acquisition,
    this.admittedBy,
    this.metBefore = true,
    this.menu,
    super.key,
  });

  /// What the scheduler decided to present.
  ///
  /// For an acquisition task this is its parent, because the notes, the hand,
  /// the span and the cues are the parent's; what the task changes is that no
  /// tempo is asked for.
  final Exercise exercise;

  /// Which admission exception put this exercise on screen, if one did.
  ///
  /// Read for one thing: an acquisition probe is the moment the tempo becomes
  /// part of the task again, and this screen is where that is said. Taken from
  /// the decision rather than handed forward from the supported work, so it
  /// stays true however long after that work the probe arrives.
  final ChallengeBypass? admittedBy;

  /// The supported task being presented, or null for ordinary work.
  ///
  /// Its presence removes one demand and nothing else. There is no pulse to
  /// count in, no tempo to state, and no window that can end the attempt,
  /// because a long wait is the observation this task exists to make.
  final AcquisitionTask? acquisition;

  /// Commits what was played and moves on.
  ///
  /// Carries the capture as well as the way the attempt ended, so what closed
  /// the attempt and the evidence it closed with describe the same instant.
  final Future<void> Function(AttemptCompletion) onFinish;

  /// Records that the material could not be retrieved, and moves on.
  ///
  /// Carries the capture for the same reason [onFinish] does: the session
  /// refuses a decline once anything has been played, and what this attempt
  /// played is not what the provider happens to hold.
  ///
  /// Absent where there is no loop to record it, which is the debug case list.
  final Future<void> Function(AttemptCompletion)? onDecline;

  /// Says the presentation has started, for a screen that gives it the room
  /// the app bar was taking.
  final VoidCallback? onUnderWay;

  /// Says the presentation returned to Ready before the attempt began.
  final VoidCallback? onBackToReady;

  /// The conditions this attempt runs under, already resolved.
  ///
  /// Handed in rather than worked out here. Practice policy is the only thing
  /// that turns a rung and an exercise into channels, and a surface that read
  /// the rung again would be a second policy nothing records.
  final PresentationConditions presentation;

  /// Whether this material has ever been presented to this learner.
  ///
  /// Only the words change. Nothing can be forgotten that was never shown, so
  /// saying so on a first meeting asks somebody to accept a failure that is
  /// not theirs, at the moment KeyRecall is deliberately probing past what it
  /// has seen them do.
  final bool metBefore;

  /// The screen's app bar controls folded into one menu, for a window too
  /// short to have a bar.
  final Widget? menu;

  @override
  ConsumerState<AttemptView> createState() => _AttemptViewState();
}

class _AttemptViewState extends ConsumerState<AttemptView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  /// Beats in the count-in. One bar of four, which also gives the learner time
  /// to get their hands from the screen to the keyboard.
  static const int _countInBeats = 4;

  /// How often the attempt's clocks are read against its windows. Short enough
  /// that the shortest of them lands where it says it does.
  static const Duration _watchdogTick = Duration(milliseconds: 250);

  /// Where the instrument sits, from `0` in place to `1` off the bottom.
  ///
  /// It arrives by running back to nought, so a new exercise slides the
  /// keyboard up into the room the last attempt took it out of, and Ready
  /// sends it down the way it came.
  late final AnimationController _handover;

  _Phase _phase = _Phase.ready;
  int _beatsLeft = _countInBeats;
  Timer? _settling;

  /// The pulse this attempt is counted in and kept to, and the frame ticker
  /// that reads it.
  ///
  /// The count, the downbeat, and the beat shown under a metronome are all
  /// read from [_schedule] rather than timed here, so they share the click's
  /// start and spacing.
  PulseSchedule? _schedule;
  Ticker? _beats;
  int _beat = -1;

  /// Beats after the count-in the screen has drawn, which is support whether
  /// or not the click sounded.
  int _shownContinuingBeats = 0;
  Timer? _watchdog;
  bool _finishing = false;
  int _painted = 0;

  /// Whether this attempt got as far as asking the clicker for a pulse.
  ///
  /// A self-paced task never does, and neither does an attempt declined at
  /// Ready: nothing was owed, so nothing fell short.
  bool _askedForAPulse = false;

  /// The recording this attempt started, and the only capture it may read.
  ///
  /// Null until the window opens. Before that there is nothing of this
  /// attempt's to read, and the last attempt's capture is still in the
  /// provider: reading it showed its notes and acted on the interruption that
  /// ended it, which finished this attempt before anybody played a note.
  int? _recording;

  /// How long the attempt has been running, counted by the watchdog rather
  /// than read off a clock, so the windows advance with the timers a test
  /// drives.
  Duration _elapsed = Duration.zero;

  /// When the watchdog first saw a note, counted the way [_elapsed] is.
  Duration? _firstNoteAt;

  /// Whether the app lost the foreground while the window was open.
  bool _leftForeground = false;

  /// What was playing into the window, read as it opened.
  ///
  /// Not at close: a transport that drops mid-attempt is exactly the case
  /// where what is selected by then is not what produced the notes.
  InputProvenance? _input;

  /// How long the current silence has run.
  ///
  /// Reset by a note arriving and by the learner saying they are still going,
  /// so it measures the gap rather than the attempt.
  Duration _quiet = Duration.zero;

  /// Whether the attempt has asked whether it is over.
  ///
  /// An offer, never a seizure: input is still recorded, the instrument still
  /// echoes, and a note arriving takes the question back down.
  bool _questioned = false;

  /// Held rather than read on demand, because the pulse has to be silenced
  /// and the recording released from [dispose], where reading a provider is no
  /// longer safe.
  late final PulseClicker _pulse;
  late final AttemptTranscriptNotifier _transcript;
  late final ScreenWakeLock _screenWakeLock;
  late final AttemptOwnership _ownership;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _handover = AnimationController(vsync: this, value: 1);
    _pulse = ref.read(pulseClickerProvider);
    _transcript = ref.read(attemptTranscriptProvider.notifier);
    _screenWakeLock = ref.read(screenWakeLockProvider);
    _ownership = ref.read(attemptOwnershipProvider)
      ..claim(this, onRevoked: _superseded);
    _screenWakeLock.setEnabled(true).ignore();
    // The previous attempt's notes are still in the transcript, because
    // closing an attempt reads them after recording stops. Letting them go is
    // tidiness rather than the guarantee: this attempt reads only the capture
    // its own recording produced, which it does not have until the window
    // opens, so the frames before this callback runs are covered too.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _owns) _transcript.discard();
    });
    // Warmed up while the learner reads the screen, so neither the first beat
    // nor the first drawn note is waiting on something to load.
    unawaited(_pulse.prepare());
    unawaited(warmStaffRendering());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _handover.duration = Motion.of(context).travel(attemptTransition);
    // The first time through, which is the instrument arriving.
    if (_phase == _Phase.ready && _handover.isCompleted) _handover.reverse();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _handover.dispose();
    _settling?.cancel();
    _beats?.dispose();
    _watchdog?.cancel();
    // Leaving the screen ends the attempt: a pulse that outlived it would keep
    // sounding over whatever comes next, and a recording that outlived it
    // would take notes nobody played into it. A view the next attempt has
    // already replaced leaves the wake lock and the engine to that one.
    if (_ownership.release(this)) {
      _screenWakeLock.setEnabled(false).ignore();
      unawaited(_pulse.stop());
    }
    _transcript.release(_recording);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_ownership.owns(this)) _screenWakeLock.setEnabled(true).ignore();
    } else if (_recording != null && !_finishing) {
      _leftForeground = true;
    }
    if (state == AppLifecycleState.hidden && _ownership.owns(this)) {
      // A count-in that has yet to start would otherwise start unseen.
      if (_settling?.isActive ?? false) _pause();
      unawaited(_pulse.stop());
    }
  }

  /// Whether the attempt has reached the end of what was asked for.
  ///
  /// Progress, not a verdict: a wrong note covers its position as well as a
  /// right one does, so this cannot tell a learner they got it. Counting
  /// arrivals instead would end a corrected attempt one note early, since an
  /// extra note in the middle would pay for the last note of the scale.
  bool _hasCoveredTraversal(PerformanceTranscript transcript) =>
      hasCoveredTraversal(exercise: widget.exercise, transcript: transcript);

  /// Whether the way out of an exercise nobody can retrieve is on screen.
  bool get _showsDecline =>
      _phase == _Phase.ready &&
      widget.onDecline != null &&
      widget.exercise.guidance.isRetrievalObserved;

  /// Whether the instrument has nothing left to carry once the attempt starts.
  ///
  /// The same reading the build makes of what each surface is for: with the
  /// cue withdrawn and the echo going to the staff, the diagram is a picture
  /// of an instrument nobody is being told anything about.
  bool get _instrumentLeavesAtReady =>
      widget.presentation.performanceFeedback != PerformanceFeedback.none &&
      !showsPitchCueDuringAttempt(widget.exercise.guidance);

  /// Whether this attempt asks for no tempo.
  bool get _isSelfPaced => widget.acquisition != null;

  /// Whether the input boundary is observing, so an attempt could be recorded.
  ///
  /// An attempt started while nothing is being observed is interrupted before
  /// a note is played. Nothing is lost by refusing it, and a learner who plays
  /// a whole exercise into a capture that was never going to count has lost
  /// the exercise.
  bool get _canRecord => ref.watch(inputObservationProvider).isLive;

  /// Whether this view still holds the shared attempt resources, which a view
  /// replacing it takes while this one is still fading out.
  bool get _owns => _ownership.owns(this);

  /// Stops everything this view had scheduled, now that another holds the
  /// resources it would have used.
  ///
  /// The pulse is this view's to stop, since it started it and the successor
  /// prepares the engine only after this. Its recording is released on
  /// dispose, as before, and the successor discards it first.
  void _superseded() {
    _settling?.cancel();
    _stopBeats();
    _watchdog?.cancel();
    if (_askedForAPulse) unawaited(_pulse.stop());
  }

  /// Hands the screen over to the attempt, and starts it.
  void _start() {
    if (!_owns || !ref.read(inputObservationProvider).isLive) return;
    // Only where the rung has no further use for it. At the cued rung the
    // keyboard is the cue, and it stays where it is.
    if (_instrumentLeavesAtReady) _handover.forward();
    widget.onUnderWay?.call();
    if (_isSelfPaced) {
      _beginListening();
    } else {
      _beginCountIn();
    }
  }

  /// Starts a self-paced attempt, with nothing between Ready and playing.
  ///
  /// No count-in state is entered, not even an empty one. A pulse of zero
  /// beats would be a fiction, and anything later that assumed a count-in had
  /// happened would be reasoning about a pulse this task deliberately removed.
  ///
  /// No watchdog either. Its windows end an attempt nobody is answering, and
  /// here silence is the reading rather than a signal: the learner ends the
  /// attempt with Done, leaving time for a final-note correction.
  void _beginListening() {
    if (!_owns) return;
    setState(() {
      _phase = _Phase.playing;
      _recording = _transcript.start(widget.exercise.material);
      _input = ref.read(inputProvenanceProvider);
    });
  }

  /// Gives up whatever was being recorded, so nothing of it is read later.
  void _abandonRecording() {
    _recording = null;
    if (_owns) _transcript.discard();
  }

  /// This attempt's capture, and nothing else's.
  AttemptCapture get _capture {
    final capture = ref.read(attemptTranscriptProvider);
    return capture.belongsTo(_recording) ? capture : AttemptCapture.none;
  }

  void _beginCountIn() {
    if (!_owns) return;
    _settling?.cancel();
    _stopBeats();
    unawaited(_pulse.prepare());
    setState(() {
      _phase = _Phase.countIn;
      _beatsLeft = _countInBeats;
      _shownContinuingBeats = 0;
    });
    _settling = Timer(attemptSettle, () {
      if (mounted && _owns) _countInAndPlay();
    });
  }

  /// Whether a beat is shown on screen once the attempt begins.
  bool get _showsBeat =>
      widget.presentation.tempoSupport == TempoSupport.metronomeThroughout;

  void _countInAndPlay() {
    final tempoSupport = widget.presentation.tempoSupport;
    final beat = Duration(
      microseconds:
          (60 *
                  Duration.microsecondsPerSecond /
                  widget.exercise.conditions.tempoBpm)
              .round(),
    );
    final schedule = _schedule = PulseSchedule(
      beat: beat,
      countInBeats: _countInBeats,
      continuingBeats: _showsBeat
          ? metronomeBeatsFor(widget.exercise, beat: beat)
          : 0,
    );

    if (tempoSupport != TempoSupport.none) {
      _askedForAPulse = true;
      unawaited(_pulse.play(schedule));
    }
    // Opened now, with the downbeat as its cutoff on the input's own clock, so
    // a note played just after the beat counts however late the next frame is.
    final untilDownbeat =
        schedule.beat * schedule.countInBeats - schedule.elapsed;
    _recording = _transcript.start(
      widget.exercise.material,
      opensAtMs:
          ref.read(inputEventClockProvider)() +
          (untilDownbeat.inMicroseconds / 1000).ceil(),
    );
    _beat = -1;
    _beats = createTicker((_) => _readBeat(schedule))..start();
  }

  /// Moves the screen to the beat [schedule] has reached, once a beat.
  void _readBeat(PulseSchedule schedule) {
    if (!mounted || !_owns || !identical(schedule, _schedule)) return;
    final current = schedule.currentBeat;
    if (current == _beat) return;
    setState(() {
      _beat = current;
      if (_phase == _Phase.countIn) {
        _beatsLeft = schedule.beatsLeftInCountIn;
        if (schedule.countedIn) {
          _phase = _Phase.playing;
          _input = ref.read(inputProvenanceProvider);
          _watchdog = Timer.periodic(_watchdogTick, (_) => _watch());
        }
      }
    });
    if (_phase == _Phase.playing &&
        _showsBeat &&
        schedule.countedIn &&
        !schedule.isOver) {
      // Counted once the frame showing it has been drawn, and once for each
      // beat that was: a frame that arrives late shows the beat it lands on
      // and none of the ones it skipped.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && _beat == current && _phase == _Phase.playing) {
          _shownContinuingBeats++;
        }
      });
    }
    if (schedule.countedIn && (!_showsBeat || schedule.isOver)) _stopBeats();
  }

  void _stopBeats() {
    _beats?.dispose();
    _beats = null;
  }

  void _pause() {
    if (!_owns || _phase != _Phase.countIn) return;
    _settling?.cancel();
    _stopBeats();
    unawaited(_pulse.stop());
    _abandonRecording();
    setState(() => _phase = _Phase.paused);
  }

  void _backToReady() {
    if (_phase != _Phase.paused) return;
    _abandonRecording();
    _handover.reverse();
    setState(() {
      _phase = _Phase.ready;
      _beatsLeft = _countInBeats;
    });
    widget.onBackToReady?.call();
  }

  /// Reads the clocks against the attempt's windows.
  ///
  /// Nothing here looks at what was played, only at whether anything did and
  /// how long ago. A window passing either raises the question or closes an
  /// attempt nobody is answering; neither is a reading of the performance.
  void _watch() {
    if (!mounted || _finishing) return;
    _elapsed += _watchdogTick;
    _quiet += _watchdogTick;
    final windows = AttemptWindows.forExercise(widget.exercise);

    if (_elapsed >= windows.limit) {
      unawaited(_finish(AttemptTermination.durationLimit));
      return;
    }
    if (_quiet >= windows.abandon) {
      unawaited(_finish(AttemptTermination.inactivityTimeout));
      return;
    }

    final played = _capture.isNotEmpty;
    if (played) _firstNoteAt ??= _elapsed;
    final asks =
        _quiet >= (played ? windows.afterPlaying : windows.beforePlaying);
    if (asks != _questioned) setState(() => _questioned = asks);
  }

  /// Says the learner is still going, which puts the question back down.
  void _keepPlaying() => setState(() {
    _quiet = Duration.zero;
    _questioned = false;
  });

  Future<void> _decline() async {
    if (_finishing || !_owns) return;
    _finishing = true;
    _watchdog?.cancel();
    _stopBeats();
    final presentation = _presented;
    unawaited(_pulse.stop());
    final completion = AttemptCompletion(
      termination: AttemptTermination.learnerDeclined,
      capture: _capture,
      presentation: presentation,
    );
    _transcript.stop();
    setState(() => _phase = _Phase.finishing);
    await _handOverTheScreen();
    await widget.onDecline!(completion);
  }

  /// Sends the instrument off the bottom, if it is still there, and waits for
  /// it to go.
  ///
  /// What an attempt ends with, so it ends the way it began: the review takes
  /// a screen the keyboard has left rather than one it blinks out of.
  Future<void> _handOverTheScreen() async {
    if (_handover.isCompleted) return;
    _handover.forward();
    await Future<void>.delayed(_handover.duration!);
  }

  /// What this attempt ran under, and what of it the app supplied.
  ///
  /// Read before the pulse is silenced, so what it sounded is what the attempt
  /// heard rather than what is left of it after the teardown. The clicker is
  /// shared across the session, so an attempt that never asked it for a pulse
  /// reports no pulse rather than the last attempt's answer.
  PresentationRecord get _presented => PresentationRecord(
    policyVersion: presentationPolicyVersion,
    conditions: widget.presentation,
    delivery: PresentationDelivery(
      tempo: _askedForAPulse ? _pulse.delivered : TempoDelivery.notRequested(),
      shownContinuingBeats: _shownContinuingBeats,
    ),
  );

  Future<void> _finish(AttemptTermination termination) async {
    if (_finishing || !_owns) return;
    _finishing = true;
    _watchdog?.cancel();
    _stopBeats();
    // Read before the screen is handed over, and carried rather than left to
    // be looked up again: an attempt's disposition, what it was presented
    // under and its evidence are one fact about one instant.
    final presentation = _presented;
    unawaited(_pulse.stop());
    final capture = _capture;
    final completion = AttemptCompletion(
      termination: termination,
      capture: capture,
      presentation: presentation,
      input: _input,
      timing: _recording == null || _isSelfPaced
          ? null
          : attemptTimingOf(
              open: _elapsed,
              firstNote: _firstNoteAt,
              transcript: capture.transcript,
              leftForeground: _leftForeground,
            ),
    );
    _transcript.stop();
    if (termination == AttemptTermination.traversalCompleted) {
      await Future<void>.delayed(attemptResolve);
    }
    if (mounted) {
      setState(() => _phase = _Phase.finishing);
      await _handOverTheScreen();
    }
    // What was played is the evidence. Nobody is asked how it went.
    await widget.onFinish(completion);
  }

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    final guidance = exercise.guidance;
    final presentation = widget.presentation;

    // Fails closed on a cue this app has no surface for, rather than drawing
    // the whole sequence for a presentation that asked for part of it.
    final drawsCue = drawsWholeSequence(presentation.pitchCue);
    final showsCue = switch (_phase) {
      _Phase.ready => drawsCue,
      _ => drawsCue && showsPitchCueDuringAttempt(guidance),
    };
    final echoes = presentation.performanceFeedback != PerformanceFeedback.none;
    final watched = ref.watch(attemptTranscriptProvider);
    final capture = watched.belongsTo(_recording)
        ? watched
        : AttemptCapture.none;
    final transcript = capture.transcript;

    // Only once the window is open. Before the downbeat the capture can be
    // interrupted and reopened by the input recovering, and what counts is
    // where it stands when the attempt begins.
    if (capture.isInterrupted && _phase == _Phase.playing && !_finishing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_finish(AttemptTermination.inputInterrupted));
      });
    }

    if (transcript.isNotEmpty && transcript.length != _painted) {
      // The frame after the note is on screen is when it was actually seen.
      final sequence = transcript.notes.last.sequence;
      _painted = transcript.length;
      // Playing is the answer to the question, so it takes it back down. Set
      // rather than announced: this frame is already being built.
      _quiet = Duration.zero;
      _questioned = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(latencyProbeProvider.notifier).painted(sequence);
      });
    }

    if (widget.acquisition == null &&
        _phase == _Phase.playing &&
        _hasCoveredTraversal(transcript)) {
      // Finish after the frame, outside build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_finish(AttemptTermination.traversalCompleted));
      });
    }

    // With nothing cued, the staff is free to carry what was played in the
    // order it arrived. With a cue on it, it is not: writing observations
    // into a score that already shows the answer means saying which expected
    // note each of them was, which is a judgment. A cue staff lights the note
    // each hand has reached instead, which says where in the exercise a hand
    // is rather than whether what it played was right.
    //
    // It changes hands at Ready rather than at the first beat, so the screen
    // the count-in runs over is the screen the attempt is played on.
    final staffCarriesTranscript =
        echoes && !showsCue && _phase != _Phase.ready;

    final layout = Layout.of(context);
    // The statement is on screen only until the attempt starts, and the bar
    // takes it from there. Collapsed rather than hidden, so the music grows
    // into the room it leaves as it leaves it. A short window has no bar to
    // hand it to, so there it stays.
    final motion = Motion.of(context);
    final task = AnimatedCrossFade(
      duration: motion.travel(attemptTransition),
      sizeCurve: attemptCurve,
      crossFadeState: _phase == _Phase.ready || layout.isShort
          ? CrossFadeState.showFirst
          : CrossFadeState.showSecond,
      firstChild: Padding(
        padding: EdgeInsets.fromLTRB(
          layout.gutter,
          layout.isShort
              ? (_backCrowdsTask
                    ? _cornerTop + kMinInteractiveDimension
                    : _shortTop)
              : 16,
          layout.gutter,
          0,
        ),
        // As wide as the pane: the cross-fade lays it out loosely, and a
        // statement narrower than the pane would otherwise sit at its start.
        child: SizedBox(
          width: double.infinity,
          child: _TaskStatement(
            exercise,
            compact: layout.isShort,
            showsTempo: !_isSelfPaced,
            note: widget.admittedBy == ChallengeBypass.acquisitionProbe
                ? restoredTempoLine(exercise)
                : metronomeLine(widget.admittedBy),
          ),
        ),
      ),
      secondChild: const SizedBox(width: double.infinity),
    );
    // The cue and the echo in words, for a learner who is not reading the
    // screen. Both are painted, and neither engraved noteheads nor marked keys
    // describe themselves, so without this the channels recorded as supplied
    // would be supplied to some learners and not others.
    //
    // Governed by the same resolved presentation as the pixels, which is what
    // makes the two representations the same disclosure: the words withdraw at
    // Ready with the cue, and they name a finger only where the motor channel
    // is open.
    final spokenCue = cueSemantics(
      exercise: exercise,
      presentation: presentation,
      showsCue: showsCue,
    );
    final spokenEcho = echoSemantics(
      transcript: transcript,
      presentation: presentation,
    );

    final notation = AnimatedOpacity(
      duration: attemptTransition,
      opacity: _phase == _Phase.paused ? 0.35 : 1,
      child: _Notation(
        gutter: layout.gutter,
        follows: staffCarriesTranscript,
        children: [
          if (showsCue && cueOnStaff(presentation.cueModality))
            StaffCue(
              exercise: exercise,
              presentation: presentation,
              description: spokenCue,
              acquisition: widget.acquisition,
              showsFingering: presentation.motorCue == MotorCue.fingering,
              locates:
                  presentation.locatorFeedback ==
                      LocatorFeedback.positionTracking &&
                  _phase == _Phase.playing,
            ),
          if (staffCarriesTranscript)
            _Described(
              [spokenEcho],
              child: TranscriptStaff(
                transcript: transcript,
                exercise: exercise,
              ),
            ),
        ],
      ),
    );
    Widget instrument(double maxHeight) => _Described(
      // Two channels on one surface. The cue only where the keyboard carries
      // it: elsewhere it is an instrument with nothing written on it, and
      // describing it would name notes the presentation withheld. The echo
      // wherever the keys light at all, because lit keys are exactly what a
      // screen reader is getting none of.
      [
        if (showsCue && cueOnKeyboard(presentation.cueModality)) spokenCue,
        spokenEcho,
      ],
      keepsControls: true,
      child: _Instrument(
        exercise: exercise,
        showsCue: showsCue && cueOnKeyboard(presentation.cueModality),
        echoes: echoes,
        showsFingering: presentation.motorCue == MotorCue.fingering,
        // Sized only before an attempt: a gesture during one is a hand
        // reaching for the screen, not a request to change it.
        adjustable: _phase == _Phase.ready,
        baseHeight: layout.instrumentHeight,
        keyAspect: layout.instrumentKeyAspect,
        maxHeight: maxHeight,
      ),
    );
    // Sized to what the phase actually needs, and animated between them: the
    // Ready block is three things tall and Done is one, and the music takes
    // the difference rather than the screen keeping it empty.
    //
    // A text button carries its own touch target, which is taller than its
    // text and reads as space under it. Where one is showing, that height is
    // taken off the bottom, so what is below the last thing on screen looks
    // the same whichever thing it is.
    final controls = AnimatedSize(
      duration: motion.travel(attemptTransition),
      curve: attemptCurve,
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          layout.gutter,
          0,
          layout.gutter,
          _showsDecline ? _bottomInset - _touchTargetSlack : _bottomInset,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Status(
              compact: layout.isShort,
              phase: _phase,
              guidance: guidance,
              selfPaced: _isSelfPaced,
              traversals: widget.acquisition?.portion.traversals ?? 1,
            ),
            const SizedBox(height: 12),
            _control(),
          ],
        ),
      ),
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _phase == _Phase.countIn ? _pause : null,
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            // The task, the material, and what to do about it. Stacked while
            // there is height for it, and side by side when there is not: a
            // window on its side has no room to put a scale and a button under
            // each other, and one wide enough to would be leaving the width
            // empty.
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  SafeArea(
                    top: layout.isShort,
                    bottom: staffCarriesTranscript,
                    child: layout.hasRoomBeside
                        ? Row(
                            // Stretched, so each pane is handed the full
                            // height to lay itself out in.
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    // The task takes what the control leaves
                                    // and scrolls inside it: a window on its
                                    // side can be shorter than the two of
                                    // them together.
                                    Expanded(
                                      child: SingleChildScrollView(child: task),
                                    ),
                                    controls,
                                  ],
                                ),
                              ),
                              Expanded(flex: 2, child: notation),
                            ],
                          )
                        : Column(
                            children: [
                              task,
                              Expanded(child: notation),
                              controls,
                            ],
                          ),
                  ),
                  if (layout.isShort) ..._corners(),
                ],
              ),
            ),
            // The instrument sits at the bottom edge, full width, the way a
            // keyboard does: it is where playing shows up, so it stays put while
            // everything above it changes. It runs past the safe area rather than
            // stopping short of it: the strip below it is height the music does
            // not have.
            //
            // Where the rung has no further use for it, it leaves downward with
            // the rest of the movement rather than vanishing under the count.
            _slot(
              instrument(layout.instrumentMaxHeight(constraints.maxHeight)),
            ),
          ],
        ),
      ),
    );
  }

  /// The instrument, wherever it is between the bottom edge and its place.
  ///
  /// Its top follows the moving edge while the rest of it is clipped, so it
  /// arrives and leaves the way a keyboard slid onto a table would, and it is
  /// out of the tree whenever it is out of sight.
  Widget _slot(Widget instrument) => AnimatedBuilder(
    animation: _handover,
    child: instrument,
    builder: (context, child) {
      // Out of the tree once it has left, and not merely because it is at the
      // bottom: it starts there on its way up.
      if (_handover.status == AnimationStatus.completed) {
        return const SizedBox(width: double.infinity);
      }
      final gone = attemptCurve.transform(_handover.value);
      return ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: 1 - gone,
          child: child,
        ),
      );
    },
  );

  /// What to say about timing before an attempt, where an attempt would
  /// otherwise find out afterwards.
  ///
  /// Nothing while the clock is being identified: the first notes played settle
  /// that, and saying so before every first attempt would be noise.
  String? _timingNotice(TimingReadiness? readiness) => switch (readiness) {
    null || TimingReadiness.establishing || TimingReadiness.ready => null,
    TimingReadiness.unavailable =>
      'This connection does not report timing KeyRecall can use, so only '
          'notes and completion will be measured.',
    TimingReadiness.failed =>
      "Timing stopped when your piano's clock lost its place. Reconnect to "
          'measure timing again.',
  };

  /// The room above a short window's task statement.
  static const double _shortTop = 18;

  /// How far below the top the corner controls sit, which keeps the way back
  /// level with the title.
  static const double _cornerTop = _shortTop - 8;

  /// Whether a way back is offered, for a screen with no bar to offer it.
  bool get _leaves => ModalRoute.of(context)?.impliesAppBarDismissal ?? false;

  /// Whether the left inset is too narrow to hold the way back, which then
  /// floats over the task and pushes it down.
  bool get _backCrowdsTask =>
      _leaves && MediaQuery.paddingOf(context).left < kMinInteractiveDimension;

  /// The way back and the menu, floating in the top corners of a short window.
  ///
  /// Held in the side insets where those have room, so they take nothing from
  /// the content, and over its corners where they do not. Gone with the rest
  /// of the controls for the length of the attempt.
  ///
  /// A little further in than the middle of the inset, because a screen's
  /// rounded corner takes a bite out of it.
  List<Widget> _corners() {
    final padding = MediaQuery.paddingOf(context);
    double inside(double inset) => inset >= kMinInteractiveDimension
        ? (inset - kMinInteractiveDimension) / 2 + 10
        : inset;
    Widget corner(Widget control) => IgnorePointer(
      ignoring: _phase != _Phase.ready,
      child: AnimatedOpacity(
        duration: attemptTransition,
        curve: attemptCurve,
        opacity: _phase == _Phase.ready ? 1 : 0,
        child: control,
      ),
    );
    return [
      if (_leaves)
        Positioned(
          top: padding.top + _cornerTop,
          left: inside(padding.left),
          child: corner(const BackButton()),
        ),
      if (widget.menu case final menu?)
        Positioned(
          top: padding.top + _cornerTop,
          right: inside(padding.right),
          child: corner(menu),
        ),
    ];
  }

  /// The pause buttons' padding, which in a short window's narrow pane would
  /// otherwise leave their labels no room.
  EdgeInsetsGeometry? get _pausePadding => Layout.of(context).isShort
      ? const EdgeInsets.symmetric(horizontal: 12)
      : null;

  /// How tall the control is in every phase, so one replaces another without
  /// moving what is around it.
  ///
  /// Short of height, it is as tall as the beat over a Done button needs and
  /// no taller.
  double get _controlHeight => Layout.of(context).isShort ? 72 : 88;

  Widget _control() => switch (_phase) {
    _Phase.ready => Column(
      children: [
        // Large on purpose: the learner is getting their hands back to the
        // keys, and should not have to aim.
        SizedBox(
          width: double.infinity,
          height: _controlHeight,
          child: FilledButton(
            onPressed: _canRecord ? _start : null,
            style: FilledButton.styleFrom(
              textStyle: Theme.of(context).textTheme.headlineSmall,
            ),
            child: const Text('Ready'),
          ),
        ),
        // Why the button will not go, in the learner's terms. Silence here
        // would leave a dead button and nothing to do about it.
        if (!_canRecord) ...[
          const SizedBox(height: 8),
          Text(
            ref.watch(instrumentReadinessProvider) ==
                    InstrumentReadiness.disconnected
                ? 'Connect your instrument to start.'
                : 'Waiting for the instrument. Nothing is being observed yet.',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
        if (_timingNotice(ref.watch(timingReadinessProvider))
            case final notice?) ...[
          const SizedBox(height: 8),
          Text(
            notice,
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          if (ref.watch(timingReadinessProvider) == TimingReadiness.failed)
            TextButton(
              onPressed: () => MidiDeviceSheet.show(context),
              child: const Text('Check connection'),
            ),
        ],
        // Only where retrieval is what the attempt would test, and only before
        // anything is played: afterwards, what happened is a question for the
        // performance rather than for the learner. Quiet beside Ready, because
        // it is the answer to a question the rung asked, not an escape from
        // the exercise.
        //
        // What it says depends on what is on screen. With the notes shown for
        // study, nobody is being asked to remember anything yet, and a button
        // saying they do not is one they would have to translate.
        if (_showsDecline) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: _decline,
            child: Text(
              declineLabel(
                widget.exercise.guidance,
                metBefore: widget.metBefore,
              ),
            ),
          ),
        ],
      ],
    ),
    // The same height the Ready button had, so the count replaces it rather
    // than moving everything around it.
    _Phase.countIn => SizedBox(
      height: _controlHeight,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$_beatsLeft',
              style: Theme.of(context).textTheme.displaySmall,
            ),
            Text('Counting in', style: Theme.of(context).textTheme.bodyMedium),
          ],
        ),
      ),
    ),
    _Phase.paused => SizedBox(
      height: _controlHeight,
      child: Row(
        children: [
          // Short of height the pane is narrow too, and the longer label
          // breaks across lines in half of it.
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(padding: _pausePadding),
              onPressed: _backToReady,
              child: Text(
                Layout.of(context).isShort ? 'Cancel' : 'Back to Ready',
                maxLines: 1,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(padding: _pausePadding),
              onPressed: _beginCountIn,
              child: const Text('Resume', maxLines: 1),
            ),
          ),
        ],
      ),
    ),
    // Done keeps the height the count had, so the music above it stays where
    // it was laid out when the count ends.
    _Phase.playing =>
      _questioned
          ? _Question(
              played: _capture.isNotEmpty,
              onDone: () => _finish(AttemptTermination.learnerStopped),
              onKeepPlaying: _keepPlaying,
            )
          : SizedBox(
              height: _controlHeight,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_showsBeat && !(_schedule?.isOver ?? true)) ...[
                      PulseBeat(place: PulseSchedule.placeInBar(_beat)),
                      const SizedBox(height: 12),
                    ],
                    FilledButton.tonal(
                      onPressed: () =>
                          _finish(AttemptTermination.learnerStopped),
                      child: const Text('Done'),
                    ),
                  ],
                ),
              ),
            ),
    // Still Done, just no longer pressable. Swapping in a spinner for an
    // append and a scheduler decision makes a wait out of something that is
    // not one, and moves the screen while the learner is still looking at it.
    _Phase.finishing => SizedBox(
      height: _controlHeight,
      child: const Center(
        child: FilledButton.tonal(onPressed: null, child: Text('Done')),
      ),
    ),
  };
}

/// The space the written music takes, whether or not there is any.
///
/// Centered while it fits and scrollable once it does not: an exercise runs
/// from nothing on screen to four systems of it, and a staff pinned to the top
/// of a tall phone reads as an afterthought at one octave.
class _Notation extends StatefulWidget {
  const _Notation({
    required this.gutter,
    required this.children,
    this.follows = false,
  });

  final double gutter;
  final List<Widget> children;

  /// Whether the music is being written as it is played, which decides both
  /// where it sits and whether it moves.
  ///
  /// Something still being written grows downward, so it is held to the top:
  /// centering it would move every system already on screen each time another
  /// one opened. Something finished is centered, because then there is nothing
  /// left to come and the empty half of the screen is just empty.
  final bool follows;

  @override
  State<_Notation> createState() => _NotationState();
}

class _NotationState extends State<_Notation> {
  final ScrollController _scroll = ScrollController();

  @override
  void didUpdateWidget(_Notation oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.follows) _keepUp();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Keeps the system being played on screen once there are more of them than
  /// fit, letting the ones already played leave off the top.
  ///
  /// Only ever forward. A learner who has scrolled back to look at something
  /// is reading, and dragging them to the end of it would be answering a
  /// question they did not ask.
  void _keepUp() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (end <= _scroll.offset) return;
      if (Motion.of(context).reduced) {
        _scroll.jumpTo(end);
        return;
      }
      unawaited(
        _scroll.animateTo(
          end,
          duration: attemptTransition,
          curve: attemptCurve,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final music = Column(
      mainAxisSize: MainAxisSize.min,
      children: widget.children,
    );

    return LayoutBuilder(
      builder: (context, constraints) => _FadingEdges(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(widget.gutter, 16, widget.gutter, 16),
          child: widget.follows
              ? music
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (constraints.maxHeight - 32).clamp(
                      0.0,
                      double.infinity,
                    ),
                  ),
                  child: Center(child: music),
                ),
        ),
      ),
    );
  }
}

/// How deep the music fades into an edge it runs past.
const double _fadeExtent = 28;

/// Fades whichever edge the music continues past.
///
/// A staff cut off by a hard edge reads as a staff that ends there. What is
/// off screen is above or below rather than missing, and a fade is how a
/// surface says so without spending height on saying it.
class _FadingEdges extends StatefulWidget {
  const _FadingEdges({required this.controller, required this.child});

  /// The scroll position the edges are read from, for the first frame: before
  /// anything scrolls or resizes, nothing has told this widget anything.
  final ScrollController controller;

  final Widget child;

  @override
  State<_FadingEdges> createState() => _FadingEdgesState();
}

class _FadingEdgesState extends State<_FadingEdges> {
  double _above = 0;
  double _below = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.controller.hasClients) {
        _read(widget.controller.position);
      }
    });
  }

  /// How much of [_fadeExtent] each edge is worth, so an edge a few pixels
  /// from the end fades by a few pixels rather than switching on.
  void _read(ScrollMetrics metrics) {
    final above = ((metrics.extentBefore) / _fadeExtent).clamp(0.0, 1.0);
    final below = ((metrics.extentAfter) / _fadeExtent).clamp(0.0, 1.0);
    if (above == _above && below == _below) return;
    setState(() {
      _above = above;
      _below = below;
    });
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          _read(notification.metrics);
          return false;
        },
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            _read(notification.metrics);
            return false;
          },
          child: LayoutBuilder(
            builder: (context, constraints) {
              final fade = constraints.maxHeight <= 0
                  ? 0.0
                  : (_fadeExtent / constraints.maxHeight).clamp(0.0, 0.4);
              return ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, fade, 1 - fade, 1],
                  colors: [
                    Colors.black.withValues(alpha: 1 - _above),
                    Colors.black,
                    Colors.black,
                    Colors.black.withValues(alpha: 1 - _below),
                  ],
                ).createShader(bounds),
                child: widget.child,
              );
            },
          ),
        ),
      );
}

/// The offer a passed window makes: is this over?
///
/// A question rather than an ending. The instrument is still live behind it
/// and a note takes it back down, so a learner who was thinking loses nothing
/// by ignoring it. What it says depends only on whether anything has arrived,
/// never on what arrived: silence after playing usually means the traversal is
/// over, and silence before it usually means nobody is at the keys.
class _Question extends StatelessWidget {
  const _Question({
    required this.played,
    required this.onDone,
    required this.onKeepPlaying,
  });

  final bool played;
  final VoidCallback onDone;
  final VoidCallback onKeepPlaying;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          played ? 'Finished?' : 'Still there?',
          style: theme.textTheme.titleMedium,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 64,
          child: FilledButton(onPressed: onDone, child: const Text('Done')),
        ),
        TextButton(
          onPressed: onKeepPlaying,
          child: Text(played ? 'Keep playing' : 'Give me a moment'),
        ),
      ],
    );
  }
}

/// What was asked for. Visible at every rung, because it is the task rather
/// than a cue.
///
/// Ranked rather than listed. The scale is what the task *is*, the hand is who
/// plays it, and the shape and the tempo are how. Three equally weighted boxes
/// would say those matter equally, and a learner glancing up mid-position
/// needs the identity first.
///
/// Tapping it explains it. The terms are the app's whole vocabulary, and the
/// place somebody wonders what one means is the line it is written on.
class _TaskStatement extends StatelessWidget {
  const _TaskStatement(
    this.exercise, {
    this.compact = false,
    this.showsTempo = true,
    this.note,
  });

  final Exercise exercise;

  /// Whether it shares a short window with the music, and is sized to leave
  /// the music the height.
  final bool compact;

  /// Whether a tempo was asked for at all.
  ///
  /// A stated tempo reads as a target. Leaving one on screen for a task that
  /// removed the obligation would ask for the thing that was just taken away.
  final bool showsTempo;

  /// The one piece of sequencing context worth saying, or null for none.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final conditions = exercise.conditions;
    final body = compact
        ? theme.textTheme.bodyMedium
        : theme.textTheme.bodyLarge;

    return InkWell(
      onTap: () => showTaskHelp(context, exercise),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            materialName(exercise.material),
            style: compact
                ? theme.textTheme.headlineSmall
                : theme.textTheme.displaySmall,
            textAlign: TextAlign.center,
          ),
          SizedBox(height: compact ? 4 : 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HandsIcon(conditions.hands, size: compact ? 16 : 18),
              const SizedBox(width: 8),
              Text(
                handsName(conditions.hands).toUpperCase(),
                style:
                    (compact
                            ? theme.textTheme.titleSmall
                            : theme.textTheme.titleMedium)
                        ?.copyWith(
                          letterSpacing: 1.2,
                          fontWeight: FontWeight.w600,
                        ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          // One line, the same one the bar carries during the attempt. The
          // tempo had a line to itself for its own rank in the task, and what
          // that cost was a line of music.
          ItemLines([
            traversalName(conditions),
            octavesName(conditions.octaves),
            if (showsTempo) '${conditions.tempoBpm.round()} bpm',
          ], style: body?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          if (note case final note?) ...[
            SizedBox(height: compact ? 8 : 12),
            Text(note, style: body, textAlign: TextAlign.center),
          ],
        ],
      ),
    );
  }
}

/// The keyboard, present at every rung and in every phase.
///
/// Two channels that never mix. The marks say which notes the exercise asks
/// for and are what guidance withdraws; the lit keys say what the instrument
/// is sending and are the learner's own playing coming back to them. Neither
/// is derived from the other, and nothing here judges what arrives.
///
/// Sized by the active profile: pinching widens the keys and the handle on the
/// band above it grows the keyboard, both from the layout's default.
class _Instrument extends ConsumerWidget {
  const _Instrument({
    required this.exercise,
    required this.showsCue,
    required this.echoes,
    required this.showsFingering,
    required this.adjustable,
    required this.baseHeight,
    required this.keyAspect,
    required this.maxHeight,
  });

  final Exercise exercise;

  /// Whether the exercise's notes are marked.
  final bool showsCue;

  /// Whether played notes light up.
  final bool echoes;

  /// Whether the fingers are named on the marked keys.
  final bool showsFingering;

  /// Whether the keyboard can be zoomed and resized right now.
  final bool adjustable;

  /// How tall the keyboard is drawn by default, and at its smallest.
  final double baseHeight;

  /// How many times taller than wide a white key is drawn by default.
  final double keyAspect;

  /// The most room the band and keyboard together may take.
  final double maxHeight;

  static const double _bandHeight = 7;
  static const double _lineHeight = 1;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final sounding = echoes
        ? ref.watch(inputActivityProvider).soundingNoteNumbers
        : const <int>{};
    final profileId = ref.watch(practiceLoopProvider).value?.profile.id;
    final settings = profileId == null
        ? const PianoViewSettings.defaults()
        : ref.watch(keyboardSizeProvider(profileId));
    final size = profileId == null || !adjustable
        ? null
        : ref.read(keyboardSizeProvider(profileId).notifier);

    // Fingering rides with the cue: it is execution support, and withdrawing
    // the notes while leaving the fingers would be telling a learner which
    // finger to use for a note they are trying to recall.
    //
    // One hand only. A key takes one digit, and hands together share keys
    // where their registers meet, so the diagram cannot say whose finger it
    // is. The staff can, and does.
    final realization = realize(exercise);
    final fingering =
        showsCue && showsFingering && realization.hands.length == 1
        ? fingeringByKeyFor(exercise, realization.hands.single)
        : const <int, int>{};
    final diagram = KeyboardDiagram.forExercise(exercise);

    return LayoutBuilder(
      builder: (context, constraints) {
        final ceiling = maxHeight - _bandHeight - _lineHeight;
        final scale = KeyboardScale.forSize(
          width: constraints.maxWidth,
          baseHeight: baseHeight,
          maxHeight: ceiling,
          keyAspect: keyAspect,
          settings: settings,
        );
        final keyboard = ScrollablePianoKeyboard(
          visibleWhiteKeyCount: scale.visibleWhiteKeyCount,
          frameNoteNumbers: diagram.memberNotes,
          anchorNoteNumbers: diagram.startingNotes,
          scaleNoteNumbers: showsCue ? diagram.memberNotes : const {},
          tonicPitchClass: showsCue ? diagram.tonicPitchClass : null,
          highlightedNoteNumbers: sounding,
          decorations: [
            if (scale.holdsFingering)
              for (final entry in fingering.entries)
                PianoKeyDecoration(
                  midiNote: entry.key,
                  label: '${entry.value}',
                ),
          ],
          // No pitch-class filter: a wrong note lights up like any other.
          // Marking it as out of scale would be evaluative feedback, which no
          // rung offers yet and which changes what an attempt observes.
          height: scale.height,
          enableZoom: size != null,
          widthScale: settings.widthScale,
          onWidthScaleChanged: size?.setWidthScale,
          onResetSize: size == null || settings.isDefault ? null : size.reset,
        );

        final column = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(height: _bandHeight, color: cs.surfaceContainerHighest),
            Container(height: _lineHeight, color: cs.outlineVariant),
            SizedBox(
              height: scale.height,
              child: ClipRect(child: keyboard),
            ),
          ],
        );
        // The splitter rides on the band, just above the line, and its touch
        // target reaches down over the keys.
        const aboveKeys =
            PianoResizeHandle.splitterInset +
            PianoResizeHandle.splitterHeight +
            _lineHeight +
            _lineHeight;
        // Stacked even without the handle, so the keyboard keeps its state
        // and scroll position as the handle comes and goes.
        return Stack(
          clipBehavior: Clip.none,
          children: [
            column,
            if (size != null && ceiling > baseHeight + 0.5)
              Positioned(
                left: 0,
                right: 0,
                height: PianoResizeHandle.hitHeight,
                bottom: scale.height - PianoResizeHandle.hitHeight + aboveKeys,
                child: Center(
                  child: PianoResizeHandle(
                    baseHeight: baseHeight,
                    currentHeight: scale.height,
                    maxHeight: ceiling,
                    onHeightChanged: (height) =>
                        size.setHeightScale(height / baseHeight),
                    onReset: settings.isDefault ? null : size.reset,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A line saying what is expected right now.
///
/// Sits with the control it qualifies rather than with the notation it
/// describes: what the notes do when the attempt starts is about the button
/// underneath it.
class _Status extends StatelessWidget {
  const _Status({
    required this.phase,
    required this.guidance,
    this.compact = false,
    this.selfPaced = false,
    this.traversals = 1,
  });

  final _Phase phase;
  final GuidanceContext guidance;

  /// Whether the instruction before an attempt is cut to a label, with the
  /// sentence a tap away.
  final bool compact;

  /// Whether no tempo was asked for.
  final bool selfPaced;

  /// How many times through the material the task asks for.
  final int traversals;

  @override
  Widget build(BuildContext context) {
    if (compact && phase == _Phase.ready) {
      return Tooltip(
        message: selfPaced
            ? selfPacedInstruction(traversals)
            : guidanceInstruction(guidance),
        triggerMode: TooltipTriggerMode.tap,
        child: Text(
          selfPaced ? 'At your own pace' : guidanceLabel(guidance),
          style: Theme.of(context).textTheme.bodyMedium,
          textAlign: TextAlign.center,
        ),
      );
    }
    if (selfPaced && (phase == _Phase.ready || phase == _Phase.playing)) {
      // The running line says the pace is the learner's rather than only
      // saying the screen is live: with no pulse and no tempo anywhere,
      // "Playing" alone leaves a long wait looking like something has gone
      // wrong.
      return Text(
        phase == _Phase.ready
            ? selfPacedInstruction(traversals)
            : 'Playing at your own pace',
        style: Theme.of(context).textTheme.bodyMedium,
        textAlign: TextAlign.center,
      );
    }
    if (phase == _Phase.paused) {
      return Text(
        'Paused',
        style: Theme.of(context).textTheme.bodyMedium,
        textAlign: TextAlign.center,
      );
    }
    if (phase != _Phase.ready) return const SizedBox(height: 20);

    return Text(
      guidanceInstruction(guidance),
      style: Theme.of(context).textTheme.bodyMedium,
      textAlign: TextAlign.center,
    );
  }
}

/// A slot that produced nothing to play.
///
/// Three different situations, and only one of them is a defect. A narrow
/// focus that is caught up is a successful outcome and says so; a scope that
/// cannot be resolved is a configuration error the learner can back out of by
/// dropping the focus; and everything else is the scheduler declining every
/// admission path it has, which is worth reporting and must not be shown as
/// running out of material: the attempt cap can be reached with candidates
/// still admissible.
class _NothingToPlay extends ConsumerWidget {
  const _NothingToPlay({required this.state});

  final PracticeLoopState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final layout = Layout.of(context);
    final focused = state.plan.isFocused;
    final (title, body) = switch (state.idle) {
      PracticeIdleReason.caughtUp when focused => (
        'Nothing in this focus needs practice.',
        'You are caught up on what you asked for. Review it anyway, widen the '
            'focus, or stop here.',
      ),
      PracticeIdleReason.caughtUp => (
        'Nothing needs practice right now.',
        'You are caught up on your goal. Come back when it has had time to '
            'settle.',
      ),
      PracticeIdleReason.invalidScope => (
        'This focus cannot be practiced.',
        'Part of what it names is not in the catalog this build installs. '
            'Practicing normally will get you moving again.',
      ),
      _ => (
        'Nothing to practice right now.',
        'That should not happen, so it is worth reporting. Try again, or stop '
            'here and come back later.',
      ),
    };

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: layout.gutter),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              body,
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            if (focused)
              FilledButton(
                onPressed: () =>
                    ref.read(practicePlanProvider.notifier).practiceNormally(),
                child: const Text('Practice normally'),
              )
            else
              FilledButton(
                onPressed: () =>
                    ref.read(practiceLoopProvider.notifier).reopen(),
                child: const Text('Try again'),
              ),
          ],
        ),
      ),
    );
  }
}

/// How many beats a metronome continuing through an attempt at [exercise]
/// supplies after the count-in.
///
/// Through the attempt means until it closes, however slowly it is played, so
/// the pulse lasts out the longest the attempt may run and stops with it.
int metronomeBeatsFor(Exercise exercise, {required Duration beat}) =>
    (AttemptWindows.forExercise(exercise).limit.inMicroseconds /
            beat.inMicroseconds)
        .ceil();

/// Where the beat is in its bar, while a pulse continues through an attempt.
///
/// Four places rather than one pulsing dot, since notated music is counted in
/// bars and the downbeat is worth seeing. Discrete steps rather than an
/// animation, so it reads as meter rather than as activity.
class PulseBeat extends StatelessWidget {
  const PulseBeat({super.key, required this.place});

  /// The beat under way, from zero on the downbeat.
  final int place;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: 'Beat ${place + 1} of 4',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < 4; index++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Container(
                width: index == 0 ? 12 : 9,
                height: index == 0 ? 12 : 9,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: index == place
                      ? colors.primary
                      : colors.outlineVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
