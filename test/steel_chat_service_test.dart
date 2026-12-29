import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:workout_app/models/fitness_schema.dart';
import 'package:workout_app/services/needle_workout_service.dart';
import 'package:workout_app/services/steel_chat_service.dart';
import 'package:workout_app/widgets/steel_chat_dialog.dart';

void main() {
  testWidgets('Steel opens a chat composer with suggested prompts',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => SteelChatDialog(onDataChanged: () {}),
            ),
            child: const Text('Open Steel'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Open Steel'));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Ask Steel anything…'), findsOneWidget);
    expect(find.text('Build a workout'), findsOneWidget);
    expect(find.text('Log a workout'), findsOneWidget);
  });

  testWidgets('the composer and exchange count fit above a phone keyboard',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.view.viewInsets = const FakeViewPadding(bottom: 290);
    addTearDown(tester.view.reset);
    await tester
        .pumpWidget(MaterialApp(home: SteelChatDialog(onDataChanged: () {})));
    await tester.enterText(find.byType(TextField), 'Show my last run');
    await tester.pump();
    expect(find.byTooltip('Send').hitTestable(), findsOneWidget);
    expect(tester.getBottomLeft(find.text('0/10 exchanges in memory')).dy,
        lessThan(350));
    expect(tester.takeException(), isNull);
  });

  test('local retrieval puts matching workout records first', () {
    final squat = SteelLocalDocument(
      kind: 'workout',
      label: '2026-11-02 · Barbell squat',
      date: DateTime(2026, 11, 2),
      searchableText: 'Barbell squat quads 2026-11-02',
      evidence: const {'kind': 'workout', 'date': '2026-11-02'},
    );
    final press = SteelLocalDocument(
      kind: 'workout',
      label: '2026-11-01 · Bench press',
      date: DateTime(2026, 11, 1),
      searchableText: 'Bench press chest 2026-11-01',
      evidence: const {'kind': 'workout', 'date': '2026-11-01'},
    );

    final results = SteelChatService.rankDocuments(
      'What did I squat last time?',
      [press, squat],
    );

    expect(results.first, same(squat));
  });

  test('workout draft parser accepts Needle draft tool calls', () {
    final squat = Exercise()
      ..id = 1
      ..name = 'Barbell Squat'
      ..targetMuscle = 'quads';
    final response = jsonEncode({
      'function_calls': [
        {
          'name': 'draft_workout_log',
          'arguments': jsonEncode({
            'exercise_name': 'Barbell Squat',
            'sets': [
              {'weight': 135, 'reps': 10},
              {'weight': 135, 'reps': 9},
            ],
          }),
        },
      ],
    });

    final draft =
        NeedleWorkoutService.parseWorkoutLogResponse(response, [squat]);

    expect(draft.exercise.name, 'Barbell Squat');
    expect(draft.sets.map((set) => (set.weight, set.reps)),
        [(135.0, 10), (135.0, 9)]);
  });

  test('chat evidence keeps running and strength workouts separate', () {
    final records = [
      SteelLocalDocument(
        kind: 'run',
        label: 'Morning run',
        date: DateTime(2026, 11, 2),
        searchableText: '3 miles',
        evidence: const {'miles': 3},
      ),
      SteelLocalDocument(
        kind: 'workout',
        label: 'Strength workout',
        date: DateTime(2026, 11, 2),
        searchableText: 'Bench press',
        evidence: const {'exercise': 'Bench press'},
      ),
    ];

    for (final (question, kind) in [
      ('Tell me about my last run', 'run'),
      ('When did I last run?', 'run'),
      ('When I ran last, how far did I go?', 'run'),
      ('Tell me about my last workout', 'workout'),
      ('What was my last weight training session?', 'workout'),
    ]) {
      expect(
        SteelChatService.rankDocuments(question, records).map((r) => r.kind),
        [kind],
        reason: question,
      );
    }
    expect(
      SteelChatService.rankDocuments(
          'Compare my last run and workout', records),
      hasLength(2),
    );
  });

  testWidgets('Steel renders formatted reply cards, metrics, and exercise list',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);

    final section = SteelReplySection(
      title: 'Barbell Bench Press',
      badge: '2026-12-29',
      rows: [
        'Set 1: 135 lbs x 10 reps',
        '↳ Rest 15s, then 135 lbs x 4 reps',
      ],
    );
    expect(section.rows, hasLength(2));
    expect(section.badge, '2026-12-29');

    await tester.pumpWidget(MaterialApp(
      home: SteelChatDialog(onDataChanged: () {}),
    ));
    await tester.enterText(
        find.byType(TextField), 'Help me turn a workout into a draft.');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Log Barbell Bench Press'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
