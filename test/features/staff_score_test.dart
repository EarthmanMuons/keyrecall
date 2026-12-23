import 'package:crisp_notation/crisp_notation.dart' as crisp;
import 'package:flutter_test/flutter_test.dart';
import 'package:keyrecall_domain/keyrecall_domain.dart';

import 'package:keyrecall/features/practice/fingering.dart';
import 'package:keyrecall/features/practice/staff_score.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Exercise exerciseOf({
    String tonic = 'C',
    ScaleForm form = ScaleForm.major,
    HandConfiguration hands = HandConfiguration.right,
    int octaves = 1,
    ExerciseDirection direction = ExerciseDirection.up,
  }) => Exercise.linear(
    material: TechnicalMaterial(tonic, form),
    hands: hands,
    octaves: octaves,
    direction: direction,
  );

  List<crisp.NoteElement> notesOf(crisp.Score score) => [
    for (final measure in score.measures)
      for (final element in measure.elements)
        if (element is crisp.NoteElement) element,
  ];

  test('writes the scale as an even stream of eighths, in order', () {
    final score = staffScoreFor(realize(exerciseOf()), Hand.right);
    final notes = notesOf(score);

    expect(notes.length, 8);
    expect(
      notes.take(7).every((note) => note.duration == crisp.NoteDuration.eighth),
      isTrue,
    );
    expect(notes.first.pitches.single, const crisp.Pitch(crisp.Step.c));
    expect(
      notes.last.pitches.single,
      const crisp.Pitch(crisp.Step.c, octave: 5),
    );
  });

  test('carries the realization spelling onto the staff', () {
    final realization = realize(
      exerciseOf(tonic: 'G#', form: ScaleForm.harmonicMinor),
    );
    final score = staffScoreFor(realization, Hand.right);
    final seventh = notesOf(score)[6].pitches.single;
    final expected = realization.moments[6].notes.single;

    expect(seventh.step, crisp.Step.f);
    expect(
      seventh.alter,
      2,
      reason: 'the seventh degree is written F double-sharp, not G',
    );
    expect(
      seventh.midiNumber,
      expected.midiNote,
      reason: 'the written pitch and the key played always agree',
    );
  });

  test('writes an accidental wherever one is needed', () {
    final score = staffScoreFor(
      realize(exerciseOf(tonic: 'D', form: ScaleForm.harmonicMinor)),
      Hand.right,
    );
    final notes = notesOf(score);

    // D E F G A Bb C#: the two altered degrees say so, since there is no key
    // signature to imply them.
    expect(notes[5].showAccidental, isTrue);
    expect(notes[6].showAccidental, isTrue);
    expect(notes[0].showAccidental, isNull);
  });

  test('ends on a note long enough to finish the bar it lands in', () {
    /// The bar as eighths, so a bar of 4/4 is full at eight.
    int eighthsIn(crisp.Measure measure) => [
      for (final element in measure.elements)
        if (element is crisp.NoteElement)
          element.duration.fraction.$1 * 8 ~/ element.duration.fraction.$2,
    ].fold(0, (total, eighths) => total + eighths);

    for (final (octaves, direction) in [
      (1, ExerciseDirection.up),
      (1, ExerciseDirection.upDown),
      (2, ExerciseDirection.up),
      (2, ExerciseDirection.upDown),
      (3, ExerciseDirection.upDown),
    ]) {
      final score = staffScoreFor(
        realize(exerciseOf(octaves: octaves, direction: direction)),
        Hand.right,
      );

      expect(
        [for (final measure in score.measures) eighthsIn(measure)],
        everyElement(8),
        reason:
            'a scale of $octaves ${direction.name} is written whole, so no '
            'system is short of the ones beside it',
      );
    }
  });

  test('the closing note is the only one that is not an eighth', () {
    final score = staffScoreFor(
      realize(exerciseOf(octaves: 2, direction: ExerciseDirection.upDown)),
      Hand.right,
    );
    final notes = notesOf(score);

    expect(notes.last.duration, crisp.NoteDuration.half);
    expect(notes.take(notes.length - 1).map((note) => note.duration).toSet(), {
      crisp.NoteDuration.eighth,
    }, reason: 'the scale is an even run; only the arrival is written longer');
  });

  test('gives each hand its own clef and each note a stable id', () {
    final realization = realize(exerciseOf(hands: HandConfiguration.together));
    final grand = grandStaffFor(realization);

    expect(grand.upper.clef, crisp.Clef.treble);
    expect(grand.lower.clef, crisp.Clef.bass);
    expect(notesOf(grand.upper).first.id, staffElementId(Hand.right, 0));
    expect(notesOf(grand.lower).first.id, staffElementId(Hand.left, 0));
    expect(
      notesOf(grand.lower).first.pitches.single.midiNumber,
      realization.moments.first.noteFor(Hand.left)!.midiNote,
    );
  });

  test('writes each hand its own fingering on its own staff', () {
    final exercise = exerciseOf(hands: HandConfiguration.together);
    final realization = realize(exercise);

    final grand = grandStaffFor(
      realization,
      fingering: {
        for (final hand in realization.hands)
          hand: displayFingeringFor(exercise, hand),
      },
    );

    for (final (staff, hand) in [
      (grand.upper, Hand.right),
      (grand.lower, Hand.left),
    ]) {
      expect(notesOf(staff).first.fingerings, [
        displayFingeringFor(exercise, hand)!.first,
      ], reason: '${hand.id} reads its own digits');
    }
    expect(
      notesOf(grand.upper).first.fingerings,
      isNot(notesOf(grand.lower).first.fingerings),
      reason: 'the hands do not start on the same finger',
    );
  });

  test('the keyboard diagram names no finger when two hands play', () {
    expect(
      keyboardFingeringFor(exerciseOf(hands: HandConfiguration.right)),
      isNotEmpty,
    );
    expect(
      keyboardFingeringFor(exerciseOf(hands: HandConfiguration.together)),
      isEmpty,
      reason: 'a key takes one digit, and the hands share keys',
    );
  });

  group('what fingering the staff writes', () {
    test('teaches the first octave and then only the crossings', () {
      final exercise = exerciseOf(octaves: 2);
      final full = fingeringFor(exercise, Hand.right)!;
      final shown = displayFingeringFor(exercise, Hand.right)!;
      final degrees = scaleFormIntervals[ScaleForm.major]!.length;

      expect(shown.length, full.length);
      expect(
        shown.sublist(0, degrees + 1),
        full.sublist(0, degrees + 1),
        reason: 'the first octave is where the pattern is learned',
      );
      expect(
        shown.skip(degrees + 1).where((finger) => finger != null).length,
        lessThan(full.length - degrees - 1),
        reason: 'the rest is a repeat, so most of it goes unwritten',
      );
      expect(shown.last, full.last);
    });

    test('writes the finger a crossing starts from, not just the thumb', () {
      final exercise = exerciseOf(
        octaves: 2,
        direction: ExerciseDirection.upDown,
      );
      final full = fingeringFor(exercise, Hand.right)!;
      final shown = displayFingeringFor(exercise, Hand.right)!;

      for (var i = 1; i < full.length; i++) {
        if ((full[i] - full[i - 1]).abs() == 1) continue;
        expect(
          shown[i - 1],
          full[i - 1],
          reason: 'a lone digit names a finger; a pair names the motion',
        );
      }
    });

    test('never leaves a thumb crossing unwritten', () {
      final exercise = exerciseOf(
        octaves: 2,
        direction: ExerciseDirection.upDown,
      );
      final full = fingeringFor(exercise, Hand.right)!;
      final shown = displayFingeringFor(exercise, Hand.right)!;

      for (var i = 1; i < full.length; i++) {
        if ((full[i] - full[i - 1]).abs() == 1) continue;
        expect(
          shown[i],
          full[i],
          reason: 'position $i is where the hand changes shape',
        );
      }
    });

    test('a left-off digit is no digit, not a zero', () {
      final exercise = exerciseOf(octaves: 2);
      final score = staffScoreFor(
        realize(exercise),
        Hand.right,
        fingering: displayFingeringFor(exercise, Hand.right),
      );

      for (final note in notesOf(score)) {
        expect(note.fingerings.length, lessThanOrEqualTo(1));
      }
    });
  });

  group('the staff a performance is written on', () {
    crisp.Score transcriptOf(int notes, {int reserve = 0}) =>
        transcriptScoreFor(
          PerformanceTranscript([
            for (var sequence = 0; sequence < notes; sequence++)
              PlayedNote(
                sequence: sequence,
                pitch: SpelledPitch(letter: NoteLetter.c, octave: 4),
                timestampMs: 500 * sequence,
              ),
          ]),
          clef: crisp.Clef.treble,
          reserve: reserve,
        );

    test('holds room for the whole exercise before anything is played', () {
      final empty = transcriptOf(0, reserve: 15);
      final started = transcriptOf(3, reserve: 15);

      expect(
        [for (final measure in empty.measures) measure.elements.length],
        [8, 8],
      );
      expect(
        [for (final measure in started.measures) measure.elements.length],
        [8, 8],
        reason: 'the notes land in the staff rather than stretching it',
      );
      expect(notesOf(started), hasLength(3));
      expect(reservedIds(started), hasLength(13));
    });

    test('is written in the values the exercise was written in', () {
      final notes = notesOf(transcriptOf(3, reserve: 15));

      expect(
        notes.map((note) => note.duration).toSet(),
        {crisp.NoteDuration.eighth},
        reason:
            'this staff stands where the cue stood, so it is written at the '
            'same size on the page',
      );
    });

    test('gives an extra bar to somebody who plays past the exercise', () {
      expect(transcriptOf(17, reserve: 15).measures, hasLength(3));
      expect(
        reservedIds(transcriptOf(17, reserve: 15)),
        hasLength(7),
        reason: 'the bar the extra notes opened is held to the end',
      );
    });

    test('draws the bar being filled, and the next only once it is', () {
      expect(barsReachedBy(0), 1);
      expect(barsReachedBy(7), 1, reason: 'still in the first bar');
      expect(barsReachedBy(8), 2, reason: 'the bar filled, so the next opens');
      expect(barsReachedBy(15), 2);
    });

    test('drawing fewer bars leaves the reserved ones to size by', () {
      final reserved = transcriptOf(3, reserve: 15);

      expect(reserved.measures, hasLength(2));
      expect(barsOf(reserved, barsReachedBy(3)).measures, hasLength(1));
    });

    test('reserves nothing it was not asked to', () {
      expect(transcriptOf(0).measures, hasLength(1));
    });
  });

  group('the staff two hands are written on', () {
    final together = exerciseOf(
      hands: HandConfiguration.together,
      direction: ExerciseDirection.upDown,
    );
    final realization = realize(together);

    PerformanceTranscript transcriptOf(
      List<int> midiNotes, {
      List<int>? timestamps,
    }) => PerformanceTranscript([
      for (final (sequence, midiNote) in midiNotes.indexed)
        PlayedNote(
          sequence: sequence,
          pitch: spellObservedPitch(midiNote, material: together.material),
          timestampMs: timestamps?[sequence] ?? 500 * sequence,
        ),
    ]);

    test('splits the registers between the hands, not through them', () {
      final split = registerSplitFor(realization);
      final left = [
        for (final moment in realization.moments)
          if (moment.noteFor(Hand.left) case final note?) note.midiNote,
      ];
      final right = [
        for (final moment in realization.moments)
          if (moment.noteFor(Hand.right) case final note?) note.midiNote,
      ];

      expect(right, everyElement(greaterThanOrEqualTo(split)));
      expect(
        left.where((midiNote) => !right.contains(midiNote)),
        everyElement(lessThan(split)),
        reason: 'the octave the hands share can only be written one way',
      );
    });

    test('writes a played note on the staff its register belongs to', () {
      final split = registerSplitFor(realization);
      final grandStaff = transcriptGrandStaffFor(
        transcriptOf([split - 12, split + 12]),
        splitMidiNote: split,
        reserve: realization.noteCount,
      );

      expect(notesOf(grandStaff.lower), hasLength(1));
      expect(notesOf(grandStaff.upper), hasLength(1));
      expect(
        notesOf(grandStaff.lower).single.id,
        transcriptElementId(0),
        reason: 'the low note was played first and stays in its slot',
      );
      expect(notesOf(grandStaff.upper).single.id, transcriptElementId(1));
    });

    test('holds the slot open on the staff a note was not written on', () {
      final split = registerSplitFor(realization);
      final grandStaff = transcriptGrandStaffFor(
        transcriptOf([split - 12]),
        splitMidiNote: split,
        reserve: 8,
      );

      expect(grandStaff.upper.measures, hasLength(1));
      expect(grandStaff.lower.measures, hasLength(1));
      expect(
        reservedGrandStaffIds(grandStaff),
        hasLength(15),
        reason: 'eight slots a staff, less the one the note was written in',
      );
    });

    test('aligns loosely coordinated hands in one horizontal slot', () {
      final split = registerSplitFor(realization);
      final transcript = transcriptOf(
        [split - 12, split + 12, split - 11, split + 13],
        timestamps: [0, 70, 500, 590],
      );
      final grandStaff = transcriptGrandStaffFor(
        transcript,
        splitMidiNote: split,
        reserve: realization.moments.length,
      );

      expect(grandStaffSlotsReachedBy(transcript, splitMidiNote: split), 2);
      expect(notesOf(grandStaff.upper).map((note) => note.id), [
        transcriptElementId(1),
        transcriptElementId(3),
      ]);
      expect(notesOf(grandStaff.lower).map((note) => note.id), [
        transcriptElementId(0),
        transcriptElementId(2),
      ]);
      expect(
        reservedGrandStaffIds(grandStaff),
        hasLength(28),
        reason: 'two played columns occupy four of two staffs\' 32 slots',
      );
    });

    test('keeps close notes in one staff horizontally independent', () {
      final split = registerSplitFor(realization);
      final transcript = transcriptOf(
        [split + 12, split + 13, split - 12],
        timestamps: [0, 20, 40],
      );

      expect(grandStaffSlotsReachedBy(transcript, splitMidiNote: split), 2);
      final grandStaff = transcriptGrandStaffFor(
        transcript,
        splitMidiNote: split,
      );
      expect(notesOf(grandStaff.upper).map((note) => note.id), [
        transcriptElementId(0),
        transcriptElementId(1),
      ]);
      expect(notesOf(grandStaff.lower).single.id, transcriptElementId(2));
    });

    test('separates opposite registers when timing leans apart', () {
      final split = registerSplitFor(realization);
      final transcript = transcriptOf(
        [split - 12, split + 12],
        timestamps: [0, 250],
      );

      expect(grandStaffSlotsReachedBy(transcript, splitMidiNote: split), 2);
    });
  });

  group('how many bars a system takes', () {
    setUpAll(() => crisp.MusicFonts.load(crisp.MusicFont.bravura));

    crisp.Score crowdedScale() => staffScoreFor(
      realize(
        exerciseOf(
          tonic: 'C#',
          form: ScaleForm.harmonicMinor,
          octaves: 2,
          direction: ExerciseDirection.upDown,
        ),
      ),
      Hand.right,
    );

    crisp.Score scaleOf({int octaves = 1}) => staffScoreFor(
      realize(
        exerciseOf(octaves: octaves, direction: ExerciseDirection.upDown),
      ),
      Hand.right,
    );

    // An iPhone's staff spaces for 5, 6.5 and 7 mm staves.
    const bounds = StaffSpaceBounds(minimum: 7.5, readable: 9.8, largest: 10.5);

    // An iPhone's width less the gutters the practice screen keeps.
    const phone = 345.0;

    test('a phone held upright gets one bar of eighths', () {
      expect(
        fitStaff(scaleOf(), width: phone, bounds: bounds)!.barsPerSystem,
        1,
      );
    });

    test('a wider pane keeps two', () {
      expect(
        fitStaff(scaleOf(), width: 520, bounds: bounds)!.barsPerSystem,
        greaterThan(1),
      );
    });

    test('a system never falls below one bar', () {
      expect(fitStaff(scaleOf(), width: 40, bounds: bounds)!.barsPerSystem, 1);
    });

    test('a staff with room to spare is held to size and spread', () {
      final arpeggio = staffScoreFor(
        realize(
          Exercise.linear(
            material: ArpeggioMaterial('E', ArpeggioQuality.minor),
            hands: HandConfiguration.right,
            direction: ExerciseDirection.up,
          ),
        ),
        Hand.right,
      );
      final fit = fitStaff(arpeggio, width: phone, bounds: bounds)!;

      expect(fit.staffSpace, bounds.largest);
      expect(fit.spacingStretch, greaterThan(1));
    });

    test('a crowded bar tightens its spacing before it shrinks', () {
      final fit = fitStaff(crowdedScale(), width: 300, bounds: bounds)!;

      expect(fit.barsPerSystem, 1);
      expect(fit.staffSpace, bounds.readable);
      expect(fit.spacingStretch, lessThan(1));
    });

    test('a bar too crowded even tightened is drawn smaller', () {
      final fit = fitStaff(crowdedScale(), width: 200, bounds: bounds)!;

      expect(fit.staffSpace, lessThan(bounds.readable));
      expect(fit.staffSpace, greaterThanOrEqualTo(bounds.minimum));
    });

    test('a staff filling in never moves a bar to another system', () {
      final settings = crisp.LayoutSettings(
        metadata: crisp.MusicFonts.metadataOrNull(crisp.MusicFont.bravura)!,
        fingeringPlacement: crisp.FingeringPlacement.outsideStaff,
      );
      final moments = realize(
        exerciseOf(octaves: 3, direction: ExerciseDirection.upDown),
      ).moments;
      final whole = transcriptScoreFor(
        PerformanceTranscript([
          for (final (index, moment) in moments.indexed)
            PlayedNote(
              sequence: index,
              pitch: moment.noteFor(Hand.right)!.pitch,
              timestampMs: 500 * index,
            ),
        ]),
        clef: crisp.Clef.treble,
      );

      for (var width = 300.0; width <= 1300; width += 25) {
        final fit = fitStaff(whole, width: width, bounds: bounds)!;
        List<int> systemStarts(int bars) => [
          for (final system
              in crisp
                  .layoutSystems(
                    barsOf(whole, bars),
                    settings,
                    maxWidth: width / fit.staffSpace,
                    spacingStretch: fit.spacingStretch,
                    drawTimeSignature: false,
                  )
                  .systems)
            system.firstMeasure,
        ];

        for (var bars = 1; bars < whole.measures.length; bars++) {
          expect(
            systemStarts(bars + 1),
            containsAll(systemStarts(bars)),
            reason: 'bar ${bars + 1} at $width wide',
          );
        }
      }
    });

    test('a braced staff is fitted the same way', () {
      final grandStaff = grandStaffFor(
        realize(exerciseOf(hands: HandConfiguration.together, octaves: 2)),
      );

      expect(
        fitGrandStaff(grandStaff, width: phone, bounds: bounds)!.barsPerSystem,
        1,
      );
      expect(
        fitGrandStaff(grandStaff, width: 2000, bounds: bounds)!.staffSpace,
        bounds.largest,
      );
    });
  });

  group('breaking a staff into rows', () {
    crisp.Score scoreOf(int octaves) => staffScoreFor(
      realize(
        Exercise.linear(
          material: TechnicalMaterial('C', ScaleForm.major),
          hands: HandConfiguration.right,
          octaves: octaves,
          guidance: GuidanceContext.unguided,
        ),
      ),
      Hand.right,
    );

    test('every row holds the same number of bars but the last', () {
      // Two octaves up and down is 29 notes: four bars of eighths, the last
      // closing on a half note.
      final rows = rowsOf(scoreOf(2));

      expect(rows.map((row) => row.measures.length), [2, 2]);
    });

    test('a trailing half row is kept rather than padded', () {
      final rows = rowsOf(
        crisp.Score(
          clef: crisp.Clef.treble,
          keySignature: const crisp.KeySignature(0),
          timeSignature: const crisp.TimeSignature(4, 4),
          measures: const [
            crisp.Measure([]),
            crisp.Measure([]),
            crisp.Measure([]),
          ],
        ),
      );

      expect(rows.map((row) => row.measures.length), [2, 1]);
    });

    test('rows carry the clef and key the score was written in', () {
      final score = scoreOf(2);

      for (final row in rowsOf(score)) {
        expect(row.clef, score.clef);
        expect(row.keySignature, score.keySignature);
        expect(row.timeSignature, score.timeSignature);
      }
    });

    test('no note is lost or repeated in the break', () {
      final score = scoreOf(2);
      int notesIn(Iterable<crisp.Measure> measures) => [
        for (final measure in measures)
          for (final element in measure.elements)
            if (element is crisp.NoteElement) element,
      ].length;

      expect(
        notesIn(rowsOf(score).expand((row) => row.measures)),
        notesIn(score.measures),
      );
    });
  });
}
