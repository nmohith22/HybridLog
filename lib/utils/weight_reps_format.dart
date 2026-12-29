import '../models/fitness_schema.dart';

String formatWeightValue(double weight) =>
    weight % 1 == 0 ? weight.toInt().toString() : weight.toString();

String formatWeightReps(double weight, int reps) =>
    '${formatWeightValue(weight)} lbs x $reps reps';

String formatSetStep(SubSetLog step) {
  final work = formatWeightReps(step.weight, step.reps);
  if (step.exerciseName case final name?) return 'Superset · $name: $work';
  if (step.pauseSeconds case final seconds?) {
    if (step.reps > 0) return 'Rest ${seconds}s, then $work';
    return 'Rest ${seconds}s';
  }
  return 'Dropset: $work';
}

({double weight, int reps}) latestSetDefaults(
  List<DailyWorkout> history,
  String exerciseName, {
  double fallbackWeight = 0.0,
  int fallbackReps = 10,
}) {
  final sorted = history.toList()..sort((a, b) => b.date.compareTo(a.date));
  for (final workout in sorted) {
    final sets = workout.trainingExercises
        .where((e) => e.exerciseName == exerciseName)
        .expand((e) => e.sets)
        .where((set) => set.reps > 0)
        .toList();
    if (sets.isNotEmpty) {
      return (weight: sets.last.weight, reps: sets.last.reps);
    }
  }
  return (weight: fallbackWeight, reps: fallbackReps);
}

SetLog nextSetFromLatest(
  List<SetLog> currentSets, {
  double fallbackWeight = 0.0,
  int fallbackReps = 10,
}) {
  for (final set in currentSets.reversed) {
    if (set.weight > 0 || set.reps > 0) {
      return SetLog()
        ..weight = set.weight
        ..reps = set.reps;
    }
  }
  return SetLog()
    ..weight = fallbackWeight
    ..reps = fallbackReps;
}
