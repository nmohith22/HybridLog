import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/fitness_schema.dart';

class DraftHistory<T> {
  final int maxDepth;
  final List<T> _undo = [];
  final List<T> _redo = [];

  DraftHistory({this.maxDepth = 50});

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void record(T snapshot) {
    _undo.add(snapshot);
    if (_undo.length > maxDepth) {
      _undo.removeAt(0);
    }
    _redo.clear();
  }

  T? undo(T current) {
    if (_undo.isEmpty) return null;
    _redo.add(current);
    return _undo.removeLast();
  }

  T? redo(T current) {
    if (_redo.isEmpty) return null;
    _undo.add(current);
    return _redo.removeLast();
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}

class FolderExerciseDraft {
  final String name;
  final String targetMuscle;
  final List<String> targetMuscles;
  final List<String> secondaryMuscles;
  final List<SetLog> sets;
  final bool included;

  FolderExerciseDraft({
    required this.name,
    required this.targetMuscle,
    required this.targetMuscles,
    required this.secondaryMuscles,
    required this.sets,
    this.included = true,
  });

  FolderExerciseDraft copy({
    List<SetLog>? sets,
    bool? included,
  }) =>
      FolderExerciseDraft(
        name: name,
        targetMuscle: targetMuscle,
        targetMuscles: List<String>.from(targetMuscles),
        secondaryMuscles: List<String>.from(secondaryMuscles),
        sets: (sets ?? this.sets).map((set) => set.editableCopy()).toList(),
        included: included ?? this.included,
      );

  Exercise toExercise() => Exercise()
    ..name = name
    ..targetMuscle = targetMuscle
    ..targetMuscles = List<String>.from(targetMuscles)
    ..secondaryMuscles = List<String>.from(secondaryMuscles);

  LoggedExercise toLoggedExercise() => LoggedExercise()
    ..exerciseName = name
    ..targetMuscle = targetMuscle
    ..targetMuscles = targetMuscles.isNotEmpty ? List<String>.from(targetMuscles) : [targetMuscle]
    ..secondaryMuscles = List<String>.from(secondaryMuscles)
    ..sets = sets
        .where((set) => set.reps > 0 || set.subSets.any((step) => step.reps > 0))
        .map((set) => set.editableCopy())
        .toList();

  Map<String, dynamic> toJson() => {
        'name': name,
        'targetMuscle': targetMuscle,
        'targetMuscles': targetMuscles,
        'secondaryMuscles': secondaryMuscles,
        'included': included,
        'sets': sets
            .map((set) => {
                  'weight': set.weight,
                  'reps': set.reps,
                  'subSets': set.sequence
                      .map((step) => {
                            'weight': step.weight,
                            'reps': step.reps,
                            'pauseSeconds': step.pauseSeconds,
                            'exerciseName': step.exerciseName,
                            'targetMuscles': step.targetMuscles,
                            'secondaryMuscles': step.secondaryMuscles,
                          })
                      .toList(),
                })
            .toList(),
      };

  static FolderExerciseDraft fromJson(Map<String, dynamic> json) {
    final targetMuscle = json['targetMuscle'] as String? ?? 'chest';
    final rawTargets = json['targetMuscles'];
    final targetMuscles = rawTargets is List
        ? rawTargets.whereType<String>().toList()
        : <String>[targetMuscle];
    final rawSecondary = json['secondaryMuscles'];
    final secondaryMuscles = rawSecondary is List
        ? rawSecondary.whereType<String>().toList()
        : <String>[];
    final rawSets = json['sets'];
    final sets = rawSets is List
        ? rawSets.whereType<Map>().map((rawSet) {
            final rawSubSets = rawSet['subSets'];
            final subSets = rawSubSets is List
                ? rawSubSets.whereType<Map>().map((rawStep) {
                    return SubSetLog()
                      ..weight = (rawStep['weight'] as num?)?.toDouble() ?? 0.0
                      ..reps = (rawStep['reps'] as num?)?.toInt() ?? 0
                      ..pauseSeconds = (rawStep['pauseSeconds'] as num?)?.toInt()
                      ..exerciseName = rawStep['exerciseName'] as String?
                      ..targetMuscles = rawStep['targetMuscles'] is List
                          ? (rawStep['targetMuscles'] as List)
                              .whereType<String>()
                              .toList()
                          : []
                      ..secondaryMuscles = rawStep['secondaryMuscles'] is List
                          ? (rawStep['secondaryMuscles'] as List)
                              .whereType<String>()
                              .toList()
                          : [];
                  }).toList()
                : <SubSetLog>[];
            return SetLog()
              ..weight = (rawSet['weight'] as num?)?.toDouble() ?? 0.0
              ..reps = (rawSet['reps'] as num?)?.toInt() ?? 0
              ..subSets = subSets;
          }).toList()
        : <SetLog>[];
    return FolderExerciseDraft(
      name: json['name'] as String? ?? '',
      targetMuscle: targetMuscle,
      targetMuscles: targetMuscles.isEmpty ? [targetMuscle] : targetMuscles,
      secondaryMuscles: secondaryMuscles,
      sets: sets,
      included: json['included'] as bool? ?? true,
    );
  }
}

class FolderWorkoutDraft {
  final String folderName;
  final DateTime targetDate;
  final List<FolderExerciseDraft> exercises;
  final DateTime savedAt;

  FolderWorkoutDraft({
    required this.folderName,
    required this.targetDate,
    required this.exercises,
    required this.savedAt,
  });

  FolderWorkoutDraft copy({
    DateTime? targetDate,
    List<FolderExerciseDraft>? exercises,
    DateTime? savedAt,
  }) =>
      FolderWorkoutDraft(
        folderName: folderName,
        targetDate: targetDate ?? this.targetDate,
        exercises: (exercises ?? this.exercises).map((item) => item.copy()).toList(),
        savedAt: savedAt ?? this.savedAt,
      );

  List<LoggedExercise> toLoggedExercises() => exercises
      .where((exercise) => exercise.included)
      .map((exercise) => exercise.toLoggedExercise())
      .where((logged) => logged.sets.isNotEmpty)
      .toList();

  int get includedCount => exercises.where((e) => e.included).length;

  int get validSetCount => exercises
      .where((e) => e.included)
      .expand((e) => e.sets)
      .where((set) => set.reps > 0 || set.subSets.any((step) => step.reps > 0))
      .length;

  String encode() => jsonEncode({
        'folderName': folderName,
        'targetDate': targetDate.toIso8601String(),
        'savedAt': savedAt.toIso8601String(),
        'exercises': exercises.map((item) => item.toJson()).toList(),
      });

  static FolderWorkoutDraft? decode(String raw) {
    try {
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return null;
      final folderName = map['folderName'] as String?;
      final dateRaw = map['targetDate'] as String?;
      final savedRaw = map['savedAt'] as String?;
      final list = map['exercises'];
      if (folderName == null || dateRaw == null || list is! List) return null;
      final parsedDate = DateTime.tryParse(dateRaw);
      if (parsedDate == null) return null;
      final normalized = DateTime(parsedDate.year, parsedDate.month, parsedDate.day);
      final savedAt = DateTime.tryParse(savedRaw ?? '') ?? DateTime.now();
      return FolderWorkoutDraft(
        folderName: folderName,
        targetDate: normalized,
        savedAt: savedAt,
        exercises: list
            .whereType<Map>()
            .map((item) =>
                FolderExerciseDraft.fromJson(Map<String, dynamic>.from(item)))
            .toList(),
      );
    } on FormatException {
      return null;
    }
  }
}

class FolderWorkoutDraftService {
  static const _prefix = 'folder_workout_draft_';

  static String keyFor(String folderName) => '$_prefix$folderName';

  static Future<FolderWorkoutDraft?> load(String folderName) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(keyFor(folderName));
    if (raw == null) return null;
    return FolderWorkoutDraft.decode(raw);
  }

  static Future<void> save(FolderWorkoutDraft draft) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyFor(draft.folderName), draft.encode());
  }

  static Future<void> clear(String folderName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(keyFor(folderName));
  }
}
