import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

import 'package:crisp_notation/crisp_notation.dart' as crisp;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keyrecall_domain/keyrecall_domain.dart';
import 'package:material_ui/material_ui.dart';

import '../input/input_activity.dart';
import 'attempt_transcript.dart';
import 'fingering.dart';
import 'staff_score.dart';
import 'staff_size.dart';
import 'cue_semantics.dart';
import 'traversal_locator.dart';

/// Loads the engraving font's metrics before a staff needs them.
///
/// The first staff to render otherwise waits on an asset read, which is the
/// kind of lag that shows up once, on the first exercise of a session, and
/// then never again while you are looking for it.
Future<void> warmStaffRendering() =>
    crisp.MusicFonts.load(crisp.MusicFont.bravura);

/// Pixels per staff space when nothing can be measured yet.
const double _fallbackStaffSpace = 7;

/// The staff heights a staff is drawn between: the 7 mm engraving practice
/// sets for keyboard music, down to the 6.5 mm a crowded one is still
/// comfortably read at, and a floor that keeps the rare bar too wide even for
/// that legible rather than shrinking to fit.
const double _staffHeightMillimeters = 7;
const double _readableStaffHeightMillimeters = 6.5;
const double _minimumStaffHeightMillimeters = 5;

/// Staff spaces between the staves of a grand staff, staff line to staff line.
const double _standardStaffGap = 6;

/// Staff spaces from one system's bottom staff line to the next one's top
/// line, half again the gap within a grand staff so a braced pair reads as one
/// system, and the least clear space kept between their ink.
const double _systemDistance = 9;
const double _systemClearance = 1;

/// One staff, wrapped into systems that fill the width at an engraved size.
///
/// The size is chosen here and the line breaking is left to the engraver. A
/// renderer packing measures to a width needs a size chosen in advance, which
/// on a phone is a small staff with space left over; picking the size first
/// and handing it over means the systems are as large as they can be, up to
/// [_staffHeightMillimeters], and are still broken, restated and justified the
/// way an engraver would. A staff held at that size has its notes spread to
/// fill the width instead.
class FittedStaff extends StatelessWidget {
  const FittedStaff({
    required this.score,
    required this.theme,
    this.sizing,
    this.elementColors = const {},
    this.highlightedIds,
    this.showsNoteNames = false,
    super.key,
  });

  final crisp.Score score;

  /// The score the staff is sized against, when it is not the one being drawn.
  ///
  /// What a staff that fills in over an attempt is measured by: the size comes
  /// from everything it will hold, so nothing already on it moves or changes
  /// size when the next note arrives.
  final crisp.Score? sizing;

  final crisp.CrispNotationTheme theme;

  /// What to draw particular elements in, by id.
  final Map<String, Color> elementColors;

  /// The elements drawn in the theme's highlight color, as they change.
  ///
  /// A listenable rather than a value so a change repaints the staff without
  /// the size being measured again. The measuring is the expensive part, and
  /// live input would otherwise redo it on every key.
  final ValueListenable<Set<String>>? highlightedIds;

  final bool showsNoteNames;

  @override
  Widget build(BuildContext context) {
    final bounds = _staffSpaceBounds(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Measured against everything the staff will hold, so the system it
        // settles on is the one the whole exercise reads at rather than the
        // one whatever is on screen so far happens to allow. The spacing is
        // too, so nothing already drawn moves when the next bar appears.
        final fit = fitStaff(
          sizing ?? score,
          width: constraints.maxWidth,
          bounds: bounds,
        );
        return _Highlighted(
          highlightedIds,
          (ids) => crisp.MultiSystemView(
            score: score,
            theme: theme,
            staffSpace: fit?.staffSpace ?? _fallbackStaffSpace,
            spacingStretch: fit?.spacingStretch ?? 1,
            drawTimeSignature: false,
            systemDistance: _systemDistance,
            systemGap: _systemClearance,
            elementColors: elementColors,
            highlightedIds: ids,
            showNoteNames: showsNoteNames,
          ),
        );
      },
    );
  }
}

/// A braced grand staff, wrapped into systems that fill the width at an
/// engraved size.
///
/// [FittedStaff] for two staves, and for the same reason: the size is chosen
/// here and the line breaking is left to the engraver, which is what restates
/// the clefs on a new system and keeps the barlines of the two staves
/// together.
///
/// Drawn by the interactive view, which is the braced one that takes element
/// colors and packs systems to a width. Nothing is wired to it, so it stays a
/// rendering.
class FittedGrandStaff extends StatelessWidget {
  const FittedGrandStaff({
    required this.grandStaff,
    required this.theme,
    this.sizing,
    this.staffGap = _standardStaffGap,
    this.elementColors = const {},
    this.highlightedIds,
    super.key,
  });

  final crisp.GrandStaff grandStaff;

  /// Everything the staff will hold, when that is more than it is drawing.
  final crisp.GrandStaff? sizing;

  final crisp.CrispNotationTheme theme;

  /// Staff spaces between the two staves.
  final double staffGap;

  /// What to draw particular elements in, by id.
  final Map<String, Color> elementColors;

  /// The elements drawn in the theme's highlight color, as they change.
  final ValueListenable<Set<String>>? highlightedIds;

  @override
  Widget build(BuildContext context) {
    final bounds = _staffSpaceBounds(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final fit = fitGrandStaff(
          sizing ?? grandStaff,
          width: constraints.maxWidth,
          bounds: bounds,
        );
        final space = fit?.staffSpace ?? _fallbackStaffSpace;
        // The brace hangs into the margin, so the systems start where a
        // single staff does.
        final width =
            constraints.maxWidth +
            crisp.RenderGrandStaffView.braceInset * space;
        return OverflowBox(
          alignment: Alignment.topRight,
          fit: OverflowBoxFit.deferToChild,
          minWidth: width,
          maxWidth: width,
          child: _Highlighted(
            highlightedIds,
            (ids) => crisp.InteractiveGrandStaffView(
              grandStaff: grandStaff,
              theme: theme,
              staffSpace: space,
              spacingStretch: fit?.spacingStretch ?? 1,
              drawTimeSignature: false,
              staffGap: staffGap,
              systemDistance: _systemDistance,
              systemGap: _systemClearance,
              elementColors: elementColors,
              highlightedIds: ids,
            ),
          ),
        );
      },
    );
  }
}

/// A staff rebuilt on its highlights alone, below whatever measured it.
class _Highlighted extends StatelessWidget {
  const _Highlighted(this.ids, this.staff);

  final ValueListenable<Set<String>>? ids;
  final Widget Function(Set<String> ids) staff;

  @override
  Widget build(BuildContext context) => ids == null
      ? staff(const {})
      : ValueListenableBuilder(
          valueListenable: ids!,
          builder: (context, value, _) => staff(value),
        );
}

/// The staff spaces a staff is drawn between on this screen.
StaffSpaceBounds _staffSpaceBounds(BuildContext context) {
  final pixelsPerMillimeter = logicalPixelsPerMillimeter(
    defaultTargetPlatform,
    MediaQuery.sizeOf(context),
  );
  double spaceOf(double millimeters) =>
      staffSpaceOf(millimeters, pixelsPerMillimeter: pixelsPerMillimeter);
  return StaffSpaceBounds(
    minimum: spaceOf(_minimumStaffHeightMillimeters),
    readable: spaceOf(_readableStaffHeightMillimeters),
    largest: spaceOf(_staffHeightMillimeters),
  );
}

/// The theme a staff is drawn in, taken from the app's colors.
///
/// One ink for the staff and its notes, as printed music is.
crisp.CrispNotationTheme staffTheme(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return crisp.CrispNotationTheme.standard.copyWith(
    staffColor: scheme.onSurface,
    noteColor: scheme.onSurface,
    highlightColor: scheme.primary,
    fingeringPlacement: crisp.FingeringPlacement.outsideStaff,
  );
}

/// The exercise's notes, written out.
///
/// A cue surface. It draws what the exercise asks for, and the only thing it
/// says about the performance is which written note each hand has got to,
/// and only while that note is being held: see [locates]. Filling notes in as
/// they arrive, or marking any of them, needs a layer that reads a
/// performance against the realization, and that layer does not exist.
///
/// Both hands get a braced grand staff, one hand a single staff in its own
/// clef.
class StaffCue extends ConsumerStatefulWidget {
  const StaffCue({
    required this.exercise,
    required this.presentation,
    this.acquisition,
    this.description,
    this.showsFingering = false,
    this.locates = false,
    super.key,
  });

  /// The conditions this staff is drawing under, which decide what it may say
  /// about the performance as well as what it draws.
  final PresentationConditions presentation;

  /// The cue in words, or null where nothing is cued.
  ///
  /// Owned here rather than wrapped around this widget, because the locator
  /// travels while the attempt runs and its words have to travel with it. A
  /// caller that described the staff from outside would state the cue once and
  /// never say where the hands got to.
  final String? description;

  /// The exercise whose realization is drawn.
  final Exercise exercise;

  /// The supported task, when the displayed traversal is played repeatedly.
  final AcquisitionTask? acquisition;

  /// Whether the fingering is written over the notes.
  ///
  /// The motor cue is its own channel, so the staff carries it only when that
  /// channel is open rather than whenever the catalog happens to have one.
  final bool showsFingering;

  /// Whether the note each hand has reached is lit while it is held.
  ///
  /// Contingent feedback rather than evaluation: it says which written note
  /// the learner has their hands on, and it is worth saying only once the
  /// traversal is under way. Before that the staff is static and the keyboard alone answers what
  /// is being played, since a locator with nothing to locate would just be
  /// lighting a pitch wherever it happens to be written.
  ///
  /// Held rather than sounding, so the pedal does not leave the staff lit
  /// under hands that have moved on.
  final bool locates;

  @override
  ConsumerState<StaffCue> createState() => _StaffCueState();
}

class _StaffCueState extends ConsumerState<StaffCue> {
  /// Pushed to rather than rebuilt from: a staff that rebuilt on every key
  /// would measure itself again for a repaint.
  final _located = ValueNotifier<Set<String>>(const {});

  @override
  void initState() {
    super.initState();
    _relocate();
  }

  @override
  void dispose() {
    _located.dispose();
    super.dispose();
  }

  void _relocate() => _located.value = locatedElementIds(
    widget.acquisition == null
        ? realize(widget.exercise)
        : realizeAcquisition(widget.acquisition!),
    transcript: ref.read(attemptTranscriptProvider).transcript,
    pressedNotes: ref.read(inputActivityProvider).pressedNoteNumbers,
    traversalLength: widget.acquisition == null
        ? null
        : realize(widget.exercise).moments.length,
  );

  @override
  Widget build(BuildContext context) {
    final exercise = widget.exercise;
    final showsFingering = widget.showsFingering;
    final realization = realize(exercise);

    // Kept up to date whether or not it is being shown, so the frame the
    // traversal starts on draws where the hands already are. Listened for
    // rather than watched: the value goes to the staff without the size it
    // was measured at being computed again.
    ref.listen(inputActivityProvider, (_, _) => _relocate());
    ref.listen(attemptTranscriptProvider, (_, _) => _relocate());

    final located = widget.locates ? _located : null;
    final theme = staffTheme(context);

    // The engraving reads out every note it draws, whatever the presentation
    // withholds, so it is excluded and the staff says what it is showing: the
    // cue it was given, and where the locator has each hand. Two fragments on
    // two channels, so withdrawing one does not take the other.
    Widget described(Widget staff) => _LocatorSemantics(
      description: widget.description,
      locator: () => locatorSemantics(
        realization: widget.acquisition == null
            ? realize(widget.exercise)
            : realizeAcquisition(widget.acquisition!),
        transcript: ref.read(attemptTranscriptProvider).transcript,
        pressedNotes: ref.read(inputActivityProvider).pressedNoteNumbers,
        presentation: widget.presentation,
        traversalLength: widget.acquisition == null
            ? null
            : realize(widget.exercise).moments.length,
      ),
      locates: widget.locates,
      located: _located,
      child: staff,
    );

    // The cue is showing the scale on purpose, so it is written the way a
    // scale book writes it. The staff that grows from what was played is not;
    // see [TranscriptStaff].
    final keySignature = crisp.KeySignature(
      keySignatureFifths(exercise.material),
    );

    if (realization.hands.length > 1) {
      return described(
        FittedGrandStaff(
          grandStaff: grandStaffFor(
            realization,
            fingering: {
              if (showsFingering)
                for (final hand in realization.hands)
                  hand: displayFingeringFor(exercise, hand),
            },
            keySignature: keySignature,
          ),
          theme: theme,
          highlightedIds: located,
        ),
      );
    }
    return described(
      FittedStaff(
        score: staffScoreFor(
          realization,
          realization.hands.single,
          fingering: showsFingering
              ? displayFingeringFor(exercise, realization.hands.single)
              : null,
          keySignature: keySignature,
        ),
        theme: theme,
        highlightedIds: located,
      ),
    );
  }
}

/// A staff and what it is saying, rebuilt when the locator moves.
///
/// Listens to the same notifier the highlights do, so the words follow the
/// marks without the staff being measured again.
class _LocatorSemantics extends StatelessWidget {
  const _LocatorSemantics({
    required this.description,
    required this.locator,
    required this.locates,
    required this.located,
    required this.child,
  });

  final String? description;
  final String? Function() locator;
  final bool locates;
  final ValueListenable<Set<String>> located;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final painted = ExcludeSemantics(child: child);
    if (!locates) {
      return description == null
          ? painted
          : Semantics(container: true, label: description, child: painted);
    }
    return ValueListenableBuilder(
      valueListenable: located,
      builder: (context, _, _) {
        final said = [?description, ?locator()].join(' ');
        return said.isEmpty
            ? painted
            : Semantics(container: true, label: said, child: painted);
      },
      child: painted,
    );
  }
}

/// What the learner has played so far, written out.
///
/// The same surface as [StaffCue] carrying different information: this one is
/// written from observations and starts with nothing on it, so it discloses
/// nothing about what is coming. Its width is held from the first frame, which
/// says how much is being asked for and not what any of it is.
///
/// One staff for one hand, a braced pair for two. Which hand played a note is
/// not something the input stream says, so a note on the grand staff is placed
/// by its register, which is what a clef reports anyway.
class TranscriptStaff extends StatelessWidget {
  const TranscriptStaff({
    required this.transcript,
    required this.exercise,
    super.key,
  });

  /// What has been played.
  final PerformanceTranscript transcript;

  /// The exercise being attempted, which decides the clef.
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final realization = realize(exercise);
    if (realization.hands.length > 1) {
      final splitMidiNote = registerSplitFor(realization);
      final whole = transcriptGrandStaffFor(
        transcript,
        splitMidiNote: splitMidiNote,
        reserve: realization.moments.length,
      );
      return FittedGrandStaff(
        grandStaff: barsOfGrandStaff(
          whole,
          barsReachedBy(
            grandStaffSlotsReachedBy(transcript, splitMidiNote: splitMidiNote),
          ),
        ),
        sizing: whole,
        theme: staffTheme(context),
        // The slots are there to hold the space. Drawing them would say the
        // learner rested, which is a claim about a performance nobody has
        // made.
        elementColors: {
          for (final id in reservedGrandStaffIds(whole)) id: Colors.transparent,
        },
      );
    }

    final score = transcriptScoreFor(
      transcript,
      clef: exercise.conditions.hands == HandConfiguration.left
          ? crisp.Clef.bass
          : crisp.Clef.treble,
      // Room for what was asked for, held from the first frame. A staff that
      // grew a note at a time would move every note already on it each time
      // one arrived, which is the one thing a learner watching it cannot be
      // reading past.
      reserve: realization.moments.length,
    );

    return FittedStaff(
      // Drawn as far as the performance has reached, sized by all of it.
      score: barsOf(score, barsReachedBy(transcript.length)),
      sizing: score,
      theme: staffTheme(context),
      // The slots are there to hold the space. Drawing them would say the
      // learner rested, which is a claim about a performance nobody has made.
      elementColors: {
        for (final id in reservedIds(score)) id: Colors.transparent,
      },
    );
  }
}
