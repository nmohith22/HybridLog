import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workout_app/models/fitness_schema.dart';
import 'package:workout_app/services/folder_workout_draft_service.dart';
import 'package:workout_app/services/steel_chat_service.dart';
import 'package:workout_app/services/theme_service.dart';
import 'package:workout_app/widgets/set_sequence_editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('DraftHistory supports undo, redo, branch reset, and depth cap', () {
    final history = DraftHistory<int>(maxDepth: 2);
    expect(history.canUndo, isFalse);
    expect(history.canRedo, isFalse);

    history.record(1);
    history.record(2);
    history.record(3);

    expect(history.undo(4), 3);
    expect(history.undo(3), 2);
    expect(history.undo(2), isNull);
    expect(history.redo(2), 3);

    history.record(99);
    expect(history.canRedo, isFalse);
  });

  test('FolderWorkoutDraft round-trips through SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    final draft = FolderWorkoutDraft(
      folderName: 'Push Day',
      targetDate: DateTime(2026, 12, 29),
      savedAt: DateTime(2026, 12, 29, 14, 30),
      exercises: [
        FolderExerciseDraft(
          name: 'Barbell Bench Press',
          targetMuscle: 'chest',
          targetMuscles: ['chest'],
          secondaryMuscles: ['triceps'],
          sets: [
            SetLog()
              ..weight = 185
              ..reps = 6
              ..subSets = [
                SubSetLog()
                  ..pauseSeconds = 15
                  ..weight = 185
                  ..reps = 3,
              ],
          ],
        ),
        FolderExerciseDraft(
          name: 'Incline Press',
          targetMuscle: 'chest',
          targetMuscles: ['chest'],
          secondaryMuscles: [],
          included: false,
          sets: [
            SetLog()
              ..weight = 135
              ..reps = 10,
          ],
        ),
      ],
    );

    await FolderWorkoutDraftService.save(draft);
    final loaded = await FolderWorkoutDraftService.load('Push Day');
    expect(loaded, isNotNull);
    expect(loaded!.folderName, 'Push Day');
    expect(loaded.targetDate, DateTime(2026, 12, 29));
    expect(loaded.exercises, hasLength(2));
    expect(loaded.toLoggedExercises(), hasLength(1));
    expect(loaded.toLoggedExercises().single.exerciseName, 'Barbell Bench Press');
    expect(
      loaded.toLoggedExercises().single.sets.single.subSets.single.pauseSeconds,
      15,
    );

    await FolderWorkoutDraftService.clear('Push Day');
    expect(await FolderWorkoutDraftService.load('Push Day'), isNull);
  });

  testWidgets('SetSequenceEditor shows intuitive rest-pause labels and defaults dropset',
      (tester) async {
    final set = SetLog()
      ..weight = 135
      ..reps = 8;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeService().getThemeDataFor('light'),
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, update) => SetSequenceEditor(
            set: set,
            onChanged: () => update(() {}),
            chooseExercise: () async => null,
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Add dropset'));
    await tester.pumpAndSettle();
    expect(set.subSets.single.weight, 135);
    expect(set.subSets.single.reps, 8);

    await tester.tap(find.text('Add rest-pause'));
    await tester.pumpAndSettle();
    expect(find.text('Rest-pause · then continue'), findsOneWidget);
    expect(find.text('Sec'), findsOneWidget);
    expect(find.text('Reps'), findsNWidgets(2));
  });

  test('Steel guided draft chip replies immediately with an example', () async {
    final reply =
        await SteelChatService.ask('Help me turn a workout into a draft.');
    expect(reply.text, contains('Log Barbell Bench Press'));
    expect(reply.draft, isNull);
  });
}
