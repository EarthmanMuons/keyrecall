# keyrecall_simulation

Synthetic learners, and the harness that drives the real system over simulated
practice.

```mermaid
flowchart LR
    P["SyntheticPlayer<br/><i>hidden truth</i>"] -->|plays| H[PracticeSimulation]
    H -->|real model + scheduler| T["AttemptTrace<br/>per attempt"]
    T --> D["Detectors<br/>invariants and observations"]
```

**Used by:** nothing; it is the top of the graph.

**Does not:** establish that any parameter is calibrated for real pianists. It
is a mechanism test whose value is that it knows the hidden truth.

**Related documentation:**
[`docs/research/experiments/trajectories.md`](../../docs/research/experiments/trajectories.md)

## What is here

- **Hidden learners.** `SyntheticProfile` builds a `TrueLearnerProfile` whose
  true ability the simulation knows. Each profile isolates a way the model could
  go wrong: conflating memory with technique, treating the hands as one system,
  or letting a material-specific problem contaminate a shared competency. The
  truth uses its own coefficients on purpose; if the generator and the estimator
  shared one equation, a run would mostly confirm that the model can invert its
  own arithmetic.
- **The harness.** `PracticeSimulation` runs a hidden learner through repeated
  attempts against the real `LearnerModel`, producing one `AttemptTrace` per
  attempt: the state the decision was made from, the prediction, what happened,
  how it was weighted, and the state it produced.
- **The scheduler in the loop.** Plug a `SchedulerAgent` in as the simulation's
  chooser and the real pipeline decides what to present. No second update loop
  is involved. It decides over the isolated policy, without acquisition inputs
  or attempted exercises, which is what keeps a mechanism separable. What a
  device would actually present is settled by the production parity suite in
  `keyrecall_practice`, not here.
- **Reproducible draws.** `PythonCompatibleRandom` reproduces CPython's
  `random.Random` stream exactly, so a run is deterministic in its seed and a
  pathological one is a fixture rather than an anecdote.
- **Policy experiments.** Two `SchedulerConfig` arms differing in one policy can
  be run on identical seeds. Realization-family pacing was settled this way:
  `family_pacing_ab` compares paced and unpaced trajectories,
  `family_pacing_relief` reports what each substitution replaced, and
  `PacingLog` accumulates what the scheduler decided slot by slot.

## What the pinned numbers are

They are **regression pins against this implementation**. They began as evidence
that the Dart model reproduced the Python prototype it was designed in, attempt
by attempt; that prototype has been retired and the reproduction lives in the
Git history. See `analysis/README.md`.

So a mismatch means **this implementation changed**. That may be a defect or it
may be intended, and the pins are updated when it is intended, the way any
regression pin is. What they never mean any more is that two implementations
disagree and one of them is wrong.

The digest runs choose exercises with `randomExercise` rather than through the
scheduler, which is why they still hold: they exercise the model, and Dart-only
scheduler policy such as material admission never enters them.

## Usage

```dart
import 'package:keyrecall_simulation/keyrecall_simulation.dart';

void main() {
  final simulation = PracticeSimulation.of(
    SyntheticProfile.techniqueStrongMemoryWeak,
    seed: 0,
  );
  final traces = simulation.run(60);

  for (final trace in traces.take(3)) {
    print('${trace.exercise.material.materialId}: '
        'predicted ${trace.prediction.overallP.toStringAsFixed(2)}, '
        'retrieval ${trace.outcome.retrieval.name}');
  }
}
```

With the scheduler choosing:

```dart
final simulation = PracticeSimulation.of(SyntheticProfile.advanced, seed: 1);
final agent = SchedulerAgent(
  pipeline: SchedulerPipeline(learner: simulation.learner),
  instrument: const InstrumentProfile(),
  materials: v1ScaleCatalog.take(3).toList(),
);

runSessions(simulation, agent, sessionCount: 4, attemptsPerSession: 20);

for (final record in agent.records) {
  print('${record.at}: ${record.selected?.exercise ?? 'nothing admitted'}');
}
```

To inspect detector cases by archetype:

```console
dart run keyrecall_simulation:cases \
  --detector entry_tempo_band_step_down \
  --archetype uneven_hands \
  --order worst \
  --limit 5
```

The report includes a detector-specific timeline and the decisive census. Use
`--summary-only` to compare selected cases without printing their timelines.

To compare provisional arpeggio policy across narrow and mixed curricula:

```console
dart run keyrecall_simulation:arpeggio_policy --seeds 4 --slots 80
```

This is a diagnostic sweep rather than a CI test. It reports family allocation,
floor use, progression gates, prediction ranges, terminal outcomes, and paired
scale-milestone shifts for the baseline and one-variable counterfactual arms.

To characterize what practice and forgetting do to each other over months:

```console
dart run keyrecall_simulation:longitudinal --seeds 10 --slots 12
```

Every archetype against each named calendar schedule, reporting per returning
session how much went to reacquisition and how many sessions passed before
anything moved forward again.
`dart run keyrecall_simulation:sweep --days 0,2,9,30` runs the anomaly detectors
over the same kind of schedule.

To ask what a milestone costs, by running the same player and seed with and
without the work it introduces:

```console
dart run keyrecall_simulation:coordination_withheld --archetypes true_beginner
```

The counterfactual is the candidate set rather than a second scheduler, so
nothing about the learner, the player or the policy differs between the arms.

To ask whether a hard family's share of a session responds to it failing:

```console
dart run keyrecall_simulation:family_exposure --seeds 6
```

Reports each realization family's share, managed yield, longest run of attempts
that yielded nothing, its share of the slots following such a run, how far into
a returning session it is offered again, and the times realization-family pacing
set it aside. `--dose` runs the same thing with yield-based dose control in
force, and every one of its constants is an option, so a sweep is a shell loop
rather than another command.

To sweep dose control's constants and read what each one does:

```console
dart run keyrecall_simulation:dose_sweep --seeds 4 --slots 12
```

One arm per configuration, sweeping an axis at a time from the center, with the
baseline carried alongside so parity is read rather than assumed. `--grid`
sweeps the yield floor against the maximum gap as a product instead. It reports
how often the mechanism spoke, how often it changed the slot, what happened to
low-yield families, and how many runs matched the no-dose trajectory exactly.

To fit synthetic players to a session exported from a device:

```console
dart run keyrecall_simulation:calibrate <stamp>-<profile>-attempts.json
```

Prints the session, the ensemble, what the session could and could not speak to,
and what a few ensemble members do when asked the same questions. It runs
nothing forward.

## Comparing against the reference

Three gates, each answering a different question.

**Did the two implementations make the same decisions?** `discreteTraceDigest`
hashes the categorical fields of a run: exercise identity, realization, guidance
rung, `started`, `completed`, and the factual retrieval outcome. No
floating-point value appears, so it is exact across implementations.

The hashed record is declared in `discreteDigestFields` and tagged with
`discreteDigestSchema`, which is hashed as the first line. The digest is
therefore a statement about a named record shape, not about whatever the
simulation happens to record, so adding a diagnostic field later cannot look
like a behavioral change. Changing the field set means bumping the schema and
regenerating the pins in the same step, which is what hand motion joining
execution identity required.

`reference_equivalence_test.dart` pins final-state scalars from a recorded run
at a 1e-9 tolerance, which is the diagnosable failure: it says roughly where a
divergence entered, where a digest mismatch only says that one did.

**Did anything change at all?** `fullTraceDigest` hashes everything a run
computed, at full precision, and is the strictest sentinel here. The math
library rounds the last bits differently between platforms, so the pins are only
compared on Apple silicon Macs.

`PythonCompatibleRandom` needs 64-bit integers, so all of this runs on native
targets rather than the web.

## Documentation

[`docs/decisions/pacing-and-tempo.md`](../../docs/decisions/pacing-and-tempo.md)
records the one policy experiment carried to a contract, including what it
established and what it ruled out.
[`docs/research/experiments/arpeggio-policy.md`](../../docs/research/experiments/arpeggio-policy.md)
records the diagnostic arpeggio-policy baseline and its counterfactuals.
[`docs/system/README.md`](../../docs/system/README.md) section 12 summarizes
what the synthetic analysis established, and
[`docs/system/history.md`](../../docs/system/history.md) defines the replay
guarantees this harness is meant to grow into.

## Production and archived experiments

`PracticeSimulation` defaults to the production learner and one minute between
attempts. Reference tests explicitly pass `LearnerModel.v1Prototype()` and a
12-hour spacing. A `SchedulerAgent` must share the simulation's learner
instance; `runSessions` rejects a mismatch before running. New sessions resume
allocation history through `SessionState.resuming`.

Calibration replay accepts `ReplayPresentation` values carrying the exercise and
observed familiarity. `ReplayPresentation.observed` preserves exported
provenance; unknown stays unknown, and replay position never supplies a
classification.

Trajectory decision indices include blocked decisions. The beginner invariant
suite permits only its characterized narrow-catalog `session_ran_dry` anomaly;
all other structural invariants still run.

## Held-out assessment

Managed yield, allocation share, and frontier movement all describe what the
scheduler chose to ask, so a policy that asks easier questions improves all
three without teaching anyone anything. `standardAssessment` builds a fixed set
asked outside the practice sequence: every material, each hand alone and
together, unguided, at one octave and one tempo. Passing it to `runTrajectory`
or `runTrajectorySessions` records a reading at both ends of every session, so a
break has a reading either side of it.

A reading cannot change the run it measures. Its attempts are played with
`practising: false`, so ability, familiarity, and the last performed tempo are
untouched, and its draws come from the set's own seeded stream rather than the
run's. That seed is fixed rather than carried forward, so every reading meets
the same luck and a difference between two of them is a difference in the
player.

Each reading also records what the learner model expected of the same set.
`beliefGap` is that expectation minus what the player did, which is what
separates a scheduler reacting to a stale belief from one reacting to a learner
who really has changed. `predictedRetrieval` is the model's retrieval channel
next to the observed `retrieval`; those two are the same event, while
`predicted` is a stricter conjunction than `managed` and carries a level offset
by construction. Calibrating decay needs the pair that measures one thing.

## Family-skewed players

Execution ability is learned per hand and material family, and `familyAbility`
offsets a family in logits. `scale_strong_arpeggio_weak` and its mirror are
matched in everything else. The player transfers nothing between families, so
any transfer a run shows is the scheduler's. An `AssessmentReading` carries a
`families` map holding the same reading restricted to each family that appears,
because an aggregate that improves cannot say which family moved. These found
that a hand's pace was crossing the family boundary; `transferableTempoFor` is
now scoped to the target's own family, and a residual records the family it was
earned in.

## The forgetful returner

Every other archetype keeps whatever practice gained, forever. A run across a
calendar could therefore only establish how the scheduler reacts to its own
belief aging, never whether that reaction suits a person who really has decayed.
`PlayerArchetypes.forgetfulReturner` sets `retentionHalfLifeDays` and
`familiarityHalfLifeDays`, and `PlayerState.restUntil` ages the player wherever
the run ages the learner.

Decay is exponential in elapsed calendar time, matching the learner model's own
semantics, and it composes exactly, so a held-out reading can age the player to
its own instant without the practice slot at that instant paying twice. It runs
toward the ability and familiarity the player started with rather than toward
zero, so a break can undo practice and cannot invent somebody worse than the
person who first sat down. Natural tempo, compliance, and sprinting do not
decay, so what a returner lost stays interpretable.

`returnCostOf` reads the product consequence out of a session: attempts that
never started before the first that did, guidance rungs descended to get there,
and attempts played before the first demonstrated execution. It is what says
whether a calibration discrepancy costs a person anything.
