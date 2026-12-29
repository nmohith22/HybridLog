import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/models/fitness_schema.dart';
import 'package:workout_app/utils/weight_reps_format.dart';

void main() {
  test('formats whole and fractional weights before reps', () {
    expect(formatWeightReps(135, 10), '135 lbs x 10 reps');
    expect(formatWeightReps(42.5, 8), '42.5 lbs x 8 reps');
  });

  test('formats continuation steps with intuitive wording', () {
    final restPause = SubSetLog()
      ..pauseSeconds = 15
      ..weight = 135
      ..reps = 4;
    final pauseOnly = SubSetLog()..pauseSeconds = 20;
    final dropset = SubSetLog()
      ..weight = 95
      ..reps = 8;
    final superset = SubSetLog()
      ..exerciseName = 'Cable Row'
      ..weight = 70
      ..reps = 12;

    expect(formatSetStep(restPause), 'Rest 15s, then 135 lbs x 4 reps');
    expect(formatSetStep(pauseOnly), 'Rest 20s');
    expect(formatSetStep(dropset), 'Dropset: 95 lbs x 8 reps');
    expect(formatSetStep(superset), 'Superset · Cable Row: 70 lbs x 12 reps');
  });

  test('defaults to latest entered weight and reps rather than minimum', () {
    final older = DailyWorkout()
      ..date = DateTime(2026, 12, 1)
      ..exercises = [
        LoggedExercise()
          ..exerciseName = 'Bench Press'
          ..sets = [
            SetLog()
              ..weight = 135
              ..reps = 10,
            SetLog()
              ..weight = 185
              ..reps = 6,
          ],
      ];
    final newer = DailyWorkout()
      ..date = DateTime(2026, 12, 8)
      ..exercises = [
        LoggedExercise()
          ..exerciseName = 'Bench Press'
          ..sets = [
            SetLog()
              ..weight = 145
              ..reps = 10,
            SetLog()
              ..weight = 205
              ..reps = 5,
          ],
      ];

    final defaults = latestSetDefaults([older, newer], 'Bench Press');
    expect(defaults.weight, 205);
    expect(defaults.reps, 5);

    final next = nextSetFromLatest([
      SetLog()
        ..weight = 205
        ..reps = 5,
      SetLog()
        ..weight = 185
        ..reps = 8,
    ]);
    expect(next.weight, 185);
    expect(next.reps, 8);
  });
}
