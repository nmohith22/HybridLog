import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:isar/isar.dart';

import '../models/fitness_schema.dart';
import '../utils/weight_reps_format.dart';
import 'database_service.dart';
import 'equipment_profile_service.dart';
import 'muscle_fatigue_service.dart';
import 'needle_workout_service.dart';
import 'progression_service.dart';
import 'steel_guardrails.dart';

class SteelLocalDocument {
  final String kind;
  final String label;
  final String searchableText;
  final DateTime? date;
  final Map<String, dynamic> evidence;

  const SteelLocalDocument({
    required this.kind,
    required this.label,
    required this.searchableText,
    required this.evidence,
    this.date,
  });
}

class SteelReplySection {
  final String title;
  final String? badge;
  final List<({String label, String value})> items;
  final List<String> rows;
  final bool compactGrid;

  const SteelReplySection({
    required this.title,
    this.badge,
    this.items = const [],
    this.rows = const [],
    this.compactGrid = false,
  });
}

class SteelChatReply {
  final String text;
  final String? headline;
  final List<SteelReplySection> sections;
  final List<String> sources;
  final WorkoutLogDraft? draft;
  final NeedleDataAction? action;
  final List<Exercise> selectedExercises;

  const SteelChatReply({
    required this.text,
    this.headline,
    this.sections = const [],
    this.sources = const [],
    this.draft,
    this.action,
    this.selectedExercises = const [],
  });
}

class SteelChatService {
  static const _historyTool = 'search_training_history';
  static const _historyTools = '''
[
  {"type":"function","function":{
    "name":"search_training_history",
    "description":"Look up or compare old workout sessions, exercises, logged sets and weights, or running mileage from personal training history.",
    "parameters":{"type":"object","properties":{
      "view":{"type":"string","enum":["latest","heaviest","count","list","compare","weekly"],
              "description":"Return the latest session, heaviest weight, count sessions, list dates and sets, compare two sessions, or give a weekly recap."}
    },"required":["view"]}
  }}
]
''';

  static const _stopWords = {
    'a',
    'about',
    'and',
    'are',
    'did',
    'do',
    'for',
    'from',
    'have',
    'how',
    'i',
    'in',
    'is',
    'it',
    'last',
    'me',
    'my',
    'of',
    'on',
    'please',
    'the',
    'this',
    'to',
    'what',
    'when',
    'where',
    'which',
    'with',
  };

  static const _recentWords = {
    'latest',
    'last',
    'previous',
    'recent',
    'week',
    'weekly',
    'history',
    'training',
    'progress',
  };

  static List<SteelLocalDocument> rankDocuments(
    String question,
    List<SteelLocalDocument> documents, {
    int limit = 8,
  }) {
    final terms = _terms(question);
    final query = _normalize(question);
    final activities = NeedleWorkoutService.dataRecordTypes(question)
        .where((type) => type == 'run' || type == 'workout')
        .toSet();
    final wantsRecent = _words(question).any(_recentWords.contains);
    final thisWeek =
        RegExp(r'\b(this week|current week)\b', caseSensitive: false)
            .hasMatch(question);
    final today = DateTime.now();
    final weekStart = DateTime(today.year, today.month, today.day)
        .subtract(Duration(days: today.weekday - DateTime.monday));
    final ranked = <({SteelLocalDocument document, double score})>[];

    for (final document in documents) {
      final isActivity = document.kind == 'workout' || document.kind == 'run';
      if (isActivity &&
          activities.isNotEmpty &&
          !activities.contains(document.kind)) {
        continue;
      }
      if (thisWeek &&
          isActivity &&
          (document.date == null || document.date!.isBefore(weekStart))) {
        continue;
      }
      final searchable = _normalize(document.searchableText);
      final documentTerms = _terms(document.searchableText);
      var score = 0.0;
      for (final term in terms) {
        if (documentTerms.contains(term)) score += 1;
      }
      if (query.length >= 4 && searchable.contains(query)) score += 3;
      if (isActivity && (wantsRecent || activities.contains(document.kind))) {
        score += 0.5;
      }
      if (score > 0) ranked.add((document: document, score: score));
    }

    ranked.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return (b.document.date ?? DateTime(0))
          .compareTo(a.document.date ?? DateTime(0));
    });
    return ranked.take(limit).map((entry) => entry.document).toList();
  }

  static Future<SteelChatReply> ask(
    String question, {
    List<Map<String, String>> sessionHistory = const [],
    void Function(int, int)? onProgress,
  }) async {
    final request = question.trim();
    if (request.isEmpty) {
      throw const FormatException('Type a message for Steel first.');
    }
    if (request.length > 1200) {
      throw const FormatException('Keep each message under 1,200 characters.');
    }

    final words = _normalize(request);
    if (words == 'help me turn a workout into a draft') {
      return const SteelChatReply(
        text:
            'Tell me one exercise, weight, and reps. For example: "Log Barbell Bench Press 135 lbs for 10, 8, and 6." I’ll prepare an unsaved draft for you to review.',
      );
    }

    final askingForPlan = _looksLikePlanRequest(request);
    final askingForDraft = _looksLikeDraftRequest(request, words);
    final hasExplicitSetNumbers =
        RegExp(r'\b\d+(?:\.\d+)?\s*(?:lbs?|pounds?|x|for)\s*\d+', caseSensitive: false)
            .hasMatch(request);

    final type = NeedleWorkoutService.dataRecordType(request);
    if (type != null &&
        !(askingForPlan && !hasExplicitSetNumbers) &&
        (SteelGuardrails.requestedMutation(request) != null ||
            (type == 'folder' || type == 'exercise') &&
                NeedleWorkoutService.isDataRead(request))) {
      final action = await NeedleWorkoutService.proposeDataAction(
        request,
        onProgress: onProgress,
      );
      return action.operation == 'read'
          ? SteelChatReply(text: action.summary)
          : SteelChatReply(
              text: 'Review this change before applying it.',
              action: action,
            );
    }

    if (askingForPlan || askingForDraft) {
      return _handleDraftOrPlan(request, words, sessionHistory, onProgress,
          preferPlan: askingForPlan && !askingForDraft);
    }

    return _answerHistory(request, sessionHistory, onProgress);
  }

  static bool _looksLikePlanRequest(String request) {
    final normalized = _normalize(request);
    if (RegExp(r'\b(folder|folders|run|runs|exercise library)\b')
        .hasMatch(normalized)) {
      return false;
    }
    final hasSplit = _detectSplits(normalized).isNotEmpty;
    final planVerb = RegExp(
      r'\b(plan|build|suggest|recommend|routine|program|template|what should i train|next workout)\b',
    ).hasMatch(normalized);
    final makeWorkout = RegExp(r'\b(make|create|give me|put together)\b')
            .hasMatch(normalized) &&
        normalized.contains('workout');
    final hasNumbers = RegExp(r'\b\d+\s*(?:lbs?|pounds?|reps?|x)\b')
        .hasMatch(request.toLowerCase());
    return !hasNumbers && (planVerb || makeWorkout || (hasSplit && normalized.contains('workout')));
  }

  static bool _looksLikeDraftRequest(String request, String words) {
    if (RegExp(r'^(?:please |(?:can|could|would) you |(?:help me|i want to|id like to) )*(?:log|record|draft)\b')
        .hasMatch(words)) {
      return true;
    }
    return RegExp(
      r'\b\d+(?:\.\d+)?\s*(?:lbs?|pounds?)\s*(?:x|for)\s*\d+',
      caseSensitive: false,
    ).hasMatch(request);
  }

  static List<String> _detectSplits(String normalized) {
    final splits = <String>[];
    const keywords = {
      'push': 'Push',
      'pull': 'Pull',
      'leg': 'Legs',
      'legs': 'Legs',
      'upper': 'Upper',
      'lower': 'Lower',
      'fullbody': 'Fullbody',
      'full body': 'Fullbody',
      'shoulder': 'Shoulders',
      'shoulders': 'Shoulders',
      'arm': 'Arms',
      'arms': 'Arms',
      'back': 'Back',
      'chest': 'Chest',
      'posterior': 'Posterior',
      'anterior': 'Anterior',
    };
    for (final entry in keywords.entries) {
      if (RegExp('\\b${RegExp.escape(entry.key)}\\b').hasMatch(normalized) &&
          !splits.contains(entry.value)) {
        splits.add(entry.value);
      }
    }
    return splits;
  }

  static Future<SteelChatReply> _handleDraftOrPlan(
    String request,
    String words,
    List<Map<String, String>> sessionHistory,
    void Function(int, int)? onProgress, {
    required bool preferPlan,
  }) async {
    final db = await DatabaseService().database;
    final exercises = await db.exercises.where().sortByName().findAll();
    final workouts = await db.dailyWorkouts.where().sortByDateDesc().findAll();
    final unavailable = await EquipmentProfileService.loadUnavailable();

    if (!preferPlan) {
      final parsedLocal = _tryParseLocalDraft(request, exercises);
      if (parsedLocal != null) {
        return SteelChatReply(
          text:
              'I prepared an unsaved draft for ${parsedLocal.exercise.name}. Review the sets before saving.',
          draft: parsedLocal,
        );
      }
    }

    try {
      await NeedleWorkoutService.ensureReady(
          onProgress: onProgress ?? (_, __) {});
      final documents = await _loadDocuments(db, exercises);
      final sources = rankDocuments(request, documents, limit: 4);
      final exerciseCandidates = rankDocuments(
        request,
        documents.where((document) => document.kind == 'exercise').toList(),
        limit: 12,
      )
          .map((document) => document.evidence['name'])
          .whereType<String>()
          .toList();
      final compactHistory = sessionHistory.length <= 4
          ? sessionHistory
          : sessionHistory.sublist(sessionHistory.length - 4);
      final input = jsonEncode({
        'user_message': request,
        'recent_conversation': compactHistory
            .map((m) => {
                  'role': m['role'],
                  'content': (m['content'] ?? '').length > 160
                      ? (m['content'] ?? '').substring(0, 160)
                      : (m['content'] ?? ''),
                })
            .toList(),
        'record_sources': sources.map((source) => source.label).toList(),
        'exercise_candidates': exerciseCandidates,
        'unavailable_equipment': unavailable.toList(),
        'today': _date(DateTime.now()),
      });
      await NeedleWorkoutService.resetConversation();
      final raw = await NeedleWorkoutService.completeLocally(input);
      final decoded = _decodeOrNull(raw);
      final calls = decoded?['function_calls'];
      if (calls is List && calls.isNotEmpty) {
        final call = calls.first;
        if (call is Map && call['name'] is String) {
          final arguments = _arguments(call['arguments']);
          switch (call['name']) {
            case 'answer_user':
              final answer = arguments['response'] ?? arguments['answer'];
              if (answer is String &&
                  answer.trim().isNotEmpty &&
                  answer.length <= 1200) {
                return SteelChatReply(
                  text: answer.trim(),
                  sources: sources.map((source) => source.label).toList(),
                );
              }
            case 'draft_workout_log':
              final draft = NeedleWorkoutService.parseWorkoutLogResponse(
                jsonEncode(arguments),
                exercises,
              );
              return SteelChatReply(
                text:
                    'I’ve prepared a draft for you to review. Nothing has been saved.',
                sources: sources.map((source) => source.label).toList(),
                draft: draft,
              );
            case 'select_exercises':
              final names = arguments['exercise_names'];
              if (names is List) {
                final byName = {
                  for (final exercise in exercises)
                    exercise.name.toLowerCase(): exercise
                };
                final selected = <Exercise>[];
                for (final name in names.whereType<String>()) {
                  final exercise = byName[name.toLowerCase()];
                  if (exercise != null &&
                      !selected.any((item) => item.id == exercise.id)) {
                    selected.add(exercise);
                  }
                  if (selected.length == 8) break;
                }
                if (selected.isNotEmpty) {
                  return SteelChatReply(
                    text:
                        'Here are exercises from your library that fit your request. This is a suggestion; I haven’t saved anything.',
                    sources: sources.map((source) => source.label).toList(),
                    selectedExercises: List.unmodifiable(selected),
                  );
                }
              }
          }
        }
      }
    } on UnsupportedError {
    } on PlatformException {
    } on StateError {
    } on FormatException {
    } on MissingPluginException {
    }

    if (preferPlan) {
      final now = DateTime.now();
      final sessions = <DateTime, Map<String, double>>{};
      for (final workout in workouts.where(
          (w) => !w.date.isBefore(now.subtract(MuscleFatigueService.window)))) {
        final day = sessions.putIfAbsent(workout.date, () => {});
        for (final entry in MuscleFatigueService.workoutLoad(workout).entries) {
          day.update(entry.key, (value) => value + entry.value,
              ifAbsent: () => entry.value);
        }
      }
      final fatigue = MuscleFatigueService.recentLoad(sessions, now)
          .map((muscle, load) => MapEntry(muscle, load.clamp(0.0, 1.0)));
      final detected = _detectSplits(words);
      final splits = detected.isEmpty ? ['Fullbody'] : detected;
      final plan = await NeedleWorkoutService.generate(
        exercises: exercises,
        history: workouts,
        splits: splits,
        includeNewExercises: true,
        fatigue: fatigue,
        unavailable: const {},
        unavailableEquipment: unavailable,
      );
      if (plan.isNotEmpty) {
        return SteelChatReply(
          text:
              'Here’s a ${splits.join(' & ')} suggestion based on your history, equipment, and recovery. Nothing has been saved.',
          selectedExercises: List.unmodifiable(plan),
        );
      }
    }

    return SteelChatReply(
      text: preferPlan
          ? 'I couldn’t find matching exercises for that request. Try Build a workout or adjust your equipment profile.'
          : 'Tell me the exercise, weight, and reps for each set. For example: "Log Barbell Bench Press 135 lbs for 10, 8, and 6."',
    );
  }

  static WorkoutLogDraft? _tryParseLocalDraft(
    String request,
    List<Exercise> exercises,
  ) {
    final normalized = _normalize(request);
    Exercise? bestMatch;
    var bestLength = 0;
    for (final exercise in exercises) {
      final candidate = _normalize(exercise.name);
      if (candidate.isNotEmpty &&
          normalized.contains(candidate) &&
          candidate.length > bestLength) {
        bestMatch = exercise;
        bestLength = candidate.length;
      }
    }
    if (bestMatch == null) {
      final requestTerms = _terms(request);
      var bestOverlap = 0;
      for (final exercise in exercises) {
        final overlap = _terms(exercise.name).intersection(requestTerms).length;
        if (overlap >= 2 && overlap > bestOverlap) {
          bestMatch = exercise;
          bestOverlap = overlap;
        }
      }
    }
    if (bestMatch == null) return null;

    final sets = <SetLog>[];
    final pairPattern = RegExp(
      r'(\d+(?:\.\d+)?)\s*(?:lbs?|pounds?)?\s*(?:x|×|for)\s*(\d+)',
      caseSensitive: false,
    );
    final multiRepPattern = RegExp(
      r'(\d+(?:\.\d+)?)\s*(?:lbs?|pounds?)\s*(?:for|at)\s*([\d,\s]+(?:and\s*\d+)?)',
      caseSensitive: false,
    );
    final multiMatch = multiRepPattern.firstMatch(request);
    if (multiMatch != null) {
      final weight = double.tryParse(multiMatch.group(1)!);
      final repNumbers = RegExp(r'\d+')
          .allMatches(multiMatch.group(2)!)
          .map((m) => int.tryParse(m.group(0)!))
          .whereType<int>()
          .where((r) => r >= 1 && r <= 100)
          .toList();
      if (weight != null && weight >= 0 && weight <= 2000 && repNumbers.isNotEmpty) {
        for (final reps in repNumbers.take(20)) {
          sets.add(SetLog()
            ..weight = weight
            ..reps = reps);
        }
      }
    }
    if (sets.isEmpty) {
      for (final match in pairPattern.allMatches(request)) {
        final weight = double.tryParse(match.group(1)!);
        final reps = int.tryParse(match.group(2)!);
        if (weight != null &&
            reps != null &&
            weight >= 0 &&
            weight <= 2000 &&
            reps >= 1 &&
            reps <= 100) {
          sets.add(SetLog()
            ..weight = weight
            ..reps = reps);
        }
        if (sets.length == 20) break;
      }
    }
    if (sets.isEmpty) return null;
    return WorkoutLogDraft(exercise: bestMatch, sets: List.unmodifiable(sets));
  }

  static Future<SteelChatReply> _answerHistory(
    String question,
    List<Map<String, String>> sessionHistory,
    void Function(int, int)? onProgress,
  ) async {
    final words = _normalize(question);
    if (RegExp(r'^(hi|hey|hello)( steel)?$').hasMatch(words)) {
      return const SteelChatReply(
        text:
            'Hey! I can look up your past sets, compare workouts, or recap your running. What do you want to check?',
      );
    }
    if (RegExp(r'^(thanks|thank you)( steel)?$').hasMatch(words)) {
      return const SteelChatReply(text: 'You’re welcome!');
    }
    if (RegExp(r'\b(what is|what are|what do|difference between)\b')
            .hasMatch(words) &&
        RegExp(r'\b(sets?|reps?)\b').hasMatch(words) &&
        !RegExp(r'\b(my|did|log|mean for)\b').hasMatch(words)) {
      return const SteelChatReply(
        text:
            'A rep is one repetition of an exercise. A set is a group of reps done together before you rest. If you do 8 bench presses, rest, then do 6 more, that’s two sets.',
      );
    }

    final db = await DatabaseService().database;
    final workouts = await db.dailyWorkouts.where().sortByDateDesc().findAll();
    final runs = await db.runningLogs.where().sortByDateDesc().findAll();
    if (RegExp(r'\b(recover|recovered|fatigue|fatigued|sore|fresh|ready to train|what should i train)\b')
        .hasMatch(words)) {
      final now = DateTime.now();
      final sessions = <DateTime, Map<String, double>>{};
      for (final workout in workouts.where(
          (w) => !w.date.isBefore(now.subtract(MuscleFatigueService.window)))) {
        final day = sessions.putIfAbsent(workout.date, () => {});
        for (final entry in MuscleFatigueService.workoutLoad(workout).entries) {
          day.update(entry.key, (value) => value + entry.value,
              ifAbsent: () => entry.value);
        }
      }
      final load = MuscleFatigueService.recentLoad(sessions, now);
      if (load.isEmpty) {
        return const SteelChatReply(
          text:
              'All tracked muscle groups look recovered based on your recent logs. You can train any split today.',
        );
      }
      final tired = load.entries.where((e) => e.value >= 0.35).toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final topTired = tired
          .take(3)
          .map((e) => e.key.replaceAll('_', ' '))
          .join(', ');
      if (tired.isEmpty) {
        return const SteelChatReply(
          text:
              'Your recent training load is light across the board, so most muscles look ready to train.',
        );
      }
      return SteelChatReply(
        headline: 'Recovery check',
        text:
            'Your most fatigued areas right now are $topTired. Consider training a different muscle group today.',
        sections: [
          SteelReplySection(
            title: 'Most fatigued right now',
            badge: 'Rest recommended',
            rows: tired
                .take(4)
                .map((e) =>
                    '${_titleCaseMuscle(e.key)} · ${(e.value.clamp(0.0, 1.0) * 100).round()}% load')
                .toList(),
          ),
        ],
      );
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final names = workouts
        .expand((w) => w.trainingExercises)
        .map((ex) => ex.exerciseName)
        .whereType<String>()
        .toSet();
    final matched = _matchedExercises(question, names);
    final explicitTypes =
        NeedleWorkoutService.dataRecordTypes(question).toSet();
    final dateDetails = NeedleWorkoutService.requestedDateDetails(question, now: now);
    final explicitPeriod = _parsePeriod(question, words, today, dateDetails);
    final asksExplicitlyForFuture = RegExp(
      r'\b(future|upcoming|scheduled|planned|tomorrow|next week|next month|next year)\b',
    ).hasMatch(words);
    final isFollowUp = RegExp(
      r'\b(that|those|it|time before|previous one|one before|day before|next day|how about|what about|and\s+|same\s+)\b',
    ).hasMatch(words) || (explicitTypes.isEmpty && matched.isEmpty && explicitPeriod != null && words.split(' ').length <= 5);

    final priorUserTurns = sessionHistory.reversed
        .where((turn) => turn['role'] == 'user')
        .map((turn) => turn['content'] ?? '')
        .toList();
    final prior = isFollowUp
        ? priorUserTurns.firstWhere(
            (text) {
              final norm = _normalize(text);
              return _matchedExercises(text, names).isNotEmpty ||
                  NeedleWorkoutService.dataRecordTypes(text)
                      .any((type) => type == 'run' || type == 'workout') ||
                  NeedleWorkoutService.requestedDateDetails(text, now: now) !=
                      null ||
                  _detectIntent(norm, null) != null ||
                  RegExp(r'\b(last time|my training|longest|shortest|heaviest|average|total)\b')
                      .hasMatch(norm);
            },
            orElse: () => '',
          )
        : '';
    final priorWords = _normalize(prior);
    final priorDate = prior.isEmpty
        ? null
        : NeedleWorkoutService.requestedDateDetails(prior, now: now);

    final selectedNames =
        matched.isNotEmpty ? matched : _matchedExercises(prior, names);
    final types = explicitTypes.isNotEmpty
        ? explicitTypes
        : NeedleWorkoutService.dataRecordTypes(prior).toSet();

    final knownHistory = selectedNames.isNotEmpty ||
        types.contains('run') ||
        types.contains('workout') ||
        dateDetails != null ||
        explicitPeriod != null ||
        _detectIntent(words, null) != null ||
        RegExp(r'\b(last time|training|history|logged|lifted|ran|miles?|pr|volume|average|avg|streak|favorite|top)\b')
            .hasMatch(words) ||
        prior.isNotEmpty;
    if (!knownHistory) {
      return const SteelChatReply(
        text:
            'Ask me anything about your workouts or runs — like your longest run this year, what you lifted on 12/24/26, how this month compares to last month, or your heaviest bench press.',
      );
    }

    String? modelView;
    try {
      await NeedleWorkoutService.ensureReady(
          onProgress: onProgress ?? (_, __) {});
      final raw = await NeedleWorkoutService.completeLocally(
        prior.isEmpty
            ? question
            : 'Previous question: $prior\nFollow-up: $question',
        tools: _historyTools,
      );
      modelView = NeedleWorkoutService.readToolFields(
          raw, _historyTool, _historyTools)?['view'] as String?;
    } on UnsupportedError {
    } on PlatformException {
    } on StateError {
    } on FormatException {
    }
    String? view = _detectIntent(words, dateDetails);
    if (view == null &&
        prior.isNotEmpty &&
        !RegExp(r'\b(day before|next day)\b').hasMatch(words)) {
      view = _detectIntent(priorWords, priorDate);
    }
    view ??= modelView ?? 'latest';

    _QueryPeriod period = explicitPeriod ??
        (prior.isEmpty || view == 'compare' || view == 'heaviest' || view == 'longest' || view == 'shortest'
            ? _QueryPeriod.none()
            : (_parsePeriod(prior, priorWords, today, priorDate) ?? _QueryPeriod.none()));

    if (RegExp(r'\b(day before|previous day)\b').hasMatch(words) && priorDate != null) {
      final shifted = DateTime(priorDate.date.year, priorDate.date.month, priorDate.date.day - 1);
      period = _QueryPeriod.exactDay(shifted, explicitYear: true);
      view = 'latest';
    } else if (RegExp(r'\bnext day\b').hasMatch(words) && priorDate != null) {
      final shifted = DateTime(priorDate.date.year, priorDate.date.month, priorDate.date.day + 1);
      period = _QueryPeriod.exactDay(shifted, explicitYear: true);
      view = 'latest';
    }
    if (view == 'weekly' && !period.hasBounds) {
      final start = DateTime(today.year, today.month, today.day - today.weekday + 1);
      period = _QueryPeriod.range(start, DateTime(start.year, start.month, start.day + 7), 'this week');
    }

    final allowFuture = asksExplicitlyForFuture ||
        (period.year != null && period.year! > today.year) ||
        (period.exactDay != null && period.exactDay!.isAfter(today));

    bool withinFutureLimit(DateTime value) {
      if (allowFuture) return true;
      return value.isBefore(tomorrow);
    }

    bool matchesDate(DateTime value) {
      if (period.exactDay != null) {
        if (period.explicitYear) {
          return _date(value) == _date(period.exactDay!);
        }
        return value.month == period.exactDay!.month &&
            value.day == period.exactDay!.day &&
            withinFutureLimit(value);
      }
      if (!withinFutureLimit(value)) return false;
      if (period.start != null && value.isBefore(period.start!)) return false;
      if (period.end != null && !value.isBefore(period.end!)) return false;
      return true;
    }

    final runOnly = types.contains('run') &&
        !types.contains('workout') &&
        selectedNames.isEmpty;
    final includeRuns = runOnly ||
        types.contains('run') ||
        selectedNames.isEmpty &&
            !types.contains('workout') &&
            (view == 'weekly' || period.exactDay != null);

    var strength = runOnly
        ? <DailyWorkout>[]
        : workouts
            .where((workout) =>
                matchesDate(workout.date) &&
                (selectedNames.isEmpty ||
                    workout.trainingExercises
                        .any((ex) => selectedNames.contains(ex.exerciseName))))
            .toList();
    var running = includeRuns
        ? runs.where((run) => matchesDate(run.date)).toList()
        : <RunningLog>[];

    if (period.exactDay != null && !period.explicitYear) {
      final candidateDates = <DateTime>[
        ...strength.map((w) => w.date),
        ...running.map((r) => r.date),
      ]..sort((a, b) => b.compareTo(a));
      if (candidateDates.isNotEmpty) {
        final chosenDay = _date(candidateDates.first);
        strength = strength.where((w) => _date(w.date) == chosenDay).toList();
        running = running.where((r) => _date(r.date) == chosenDay).toList();
      }
    }

    final activity = runOnly ? 'run' : 'workout';
    final focus =
        selectedNames.isEmpty ? '' : ' with ${selectedNames.join(' or ')}';
    final periodLabel = period.label.isEmpty ? '' : ' ${period.label}';
    if (strength.isEmpty && running.isEmpty) {
      final missingDate = period.exactDay != null
          ? (period.explicitYear
              ? ' on ${_date(period.exactDay!)}'
              : ' on ${_shortMonthDay(period.exactDay!)}')
          : periodLabel;
      return SteelChatReply(
        text: 'I don’t see a logged $activity$focus$missingDate.',
      );
    }

    Iterable<LoggedExercise> exercises(DailyWorkout w) =>
        w.trainingExercises.where((ex) =>
            selectedNames.isEmpty || selectedNames.contains(ex.exerciseName));

    if (selectedNames.length == 1 &&
        RegExp(r'\b(next time|next session|aim for)\b').hasMatch(words)) {
      final name = selectedNames.single;
      final target = ProgressionService.suggestNextTarget(name, strength);
      if (target != null) {
        return SteelChatReply(
          text:
              'For your next $name session, try ${formatWeightReps(target.weight, target.reps)}. ${target.rationale}',
          sources: target.supportingSessions
              .map((session) =>
                  '${_date(session.date)} · ${formatWeightReps(session.topWeight, session.topWeightReps)}')
              .toList(),
        );
      }
    }

    if ((view == 'longest' || view == 'shortest') && running.isNotEmpty && (runOnly || strength.isEmpty)) {
      final sortedRuns = running.toList()
        ..sort((a, b) {
          final byMiles = view == 'longest'
              ? b.miles.compareTo(a.miles)
              : a.miles.compareTo(b.miles);
          if (byMiles != 0) return byMiles;
          return b.date.compareTo(a.date);
        });
      final winner = sortedRuns.first;
      final word = view == 'longest' ? 'longest' : 'shortest';
      final scope = period.label.isEmpty ? 'overall' : period.label;
      final unit = winner.miles == 1 ? 'mile' : 'miles';
      final runnerUp = sortedRuns.length > 1
          ? ' Next ${view == 'longest' ? 'longest' : 'shortest'} was ${sortedRuns[1].miles} mi on ${_date(sortedRuns[1].date)}.'
          : '';
      return SteelChatReply(
        text:
            'Your $word run $scope was ${winner.miles} $unit on ${_date(winner.date)}.$runnerUp',
        sources: ['${_date(winner.date)} · ${winner.miles} mi'],
      );
    }

    if (view == 'average') {
      final parts = <String>[];
      if (includeRuns && running.isNotEmpty) {
        final totalMiles = running.fold<int>(0, (sum, run) => sum + run.miles);
        final avg = totalMiles / running.length;
        final avgText = avg % 1 == 0 ? avg.toInt().toString() : avg.toStringAsFixed(1);
        parts.add(
            'Your average run$periodLabel is $avgText miles across ${running.length} ${running.length == 1 ? 'run' : 'runs'} ($totalMiles mi total).');
      }
      if (!runOnly && strength.isNotEmpty) {
        final totalSets = strength
            .expand(exercises)
            .expand((ex) => ex.sets)
            .length;
        final avgSets = totalSets / strength.length;
        final avgText = avgSets % 1 == 0 ? avgSets.toInt().toString() : avgSets.toStringAsFixed(1);
        parts.add(
            'You averaged $avgText sets per workout$periodLabel across ${strength.length} ${strength.length == 1 ? 'workout' : 'workouts'}.');
      }
      if (parts.isNotEmpty) {
        return SteelChatReply(text: parts.join(' '));
      }
    }

    if (view == 'favorite' && strength.isNotEmpty) {
      final counts = <String, int>{};
      for (final workout in strength) {
        for (final ex in exercises(workout)) {
          final name = ex.exerciseName;
          if (name != null) counts[name] = (counts[name] ?? 0) + 1;
        }
      }
      final ranked = counts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      if (ranked.isNotEmpty) {
        final top = ranked.take(4).map((e) => '${e.key} (${e.value}x)').toList();
        return SteelChatReply(
          headline: 'Most logged exercises$periodLabel:',
          text: 'Your most logged exercises$periodLabel: ${top.join(', ')}.',
        );
      }
    }

    if (view == 'heaviest' && strength.isNotEmpty) {
      ({DailyWorkout workout, LoggedExercise exercise, SetLog set})? best;
      for (final workout in strength) {
        for (final exercise in exercises(workout)) {
          for (final set in exercise.sets) {
            if (best == null || set.weight > best.set.weight) {
              best = (workout: workout, exercise: exercise, set: set);
            }
          }
        }
      }
      if (best != null) {
        final set = best.set;
        return SteelChatReply(
          text:
              'Your heaviest logged ${best.exercise.exerciseName} set$periodLabel was ${formatWeightReps(set.weight, set.reps)} on ${_date(best.workout.date)}.',
          sources: ['${_date(best.workout.date)} · ${best.exercise.exerciseName}'],
        );
      }
    }

    if (view == 'count' || view == 'weekly') {
      final scope = period.label.isEmpty ? ' in your history' : ' ${period.label}';
      final summaries = <String>[];
      if (!runOnly && strength.isNotEmpty) {
        final singleSession = isFollowUp &&
            period.exactDay == null &&
            !period.hasBounds &&
            RegExp(r'\b(last time|last workout|latest|most recent|that|it)\b')
                .hasMatch(words);
        final sessions = singleSession ? strength.take(1).toList() : strength;
        final sets =
            sessions.expand(exercises).expand((ex) => ex.sets).toList();
        final steps = sets.expand((set) => set.subSets).where((step) => step.reps > 0);
        final count = sets.length + steps.length;
        final reps = sets.fold<int>(0, (total, set) => total + set.reps) +
            steps.fold<int>(0, (total, step) => total + step.reps);
        final volume =
            '$count ${count == 1 ? 'set' : 'sets'} and $reps ${reps == 1 ? 'rep' : 'reps'}';
        summaries.add(singleSession && sessions.isNotEmpty
            ? 'On ${_date(sessions.first.date)}, you logged $volume$focus.'
            : 'You logged ${sessions.length} ${sessions.length == 1 ? 'workout' : 'workouts'}$focus$scope, with $volume.');
      }
      if (includeRuns && running.isNotEmpty) {
        final miles = running.fold<int>(0, (sum, run) => sum + run.miles);
        summaries.add(
            'You logged ${running.length} ${running.length == 1 ? 'run' : 'runs'} totaling $miles ${miles == 1 ? 'mile' : 'miles'}$scope.');
      }
      return SteelChatReply(text: summaries.join('\n\n'));
    }

    if (view == 'when' && (strength.isNotEmpty || running.isNotEmpty)) {
      final latestDate = [
        ...strength.map((w) => w.date),
        ...running.map((r) => r.date),
      ]..sort((a, b) => b.compareTo(a));
      final dateOnly = DateTime(latestDate.first.year, latestDate.first.month, latestDate.first.day);
      final daysAgo = today.difference(dateOnly).inDays;
      final agoText = daysAgo == 0
          ? 'today'
          : daysAgo == 1
              ? 'yesterday'
              : '$daysAgo days ago';
      return SteelChatReply(
        text: 'You last logged $activity$focus on ${_date(dateOnly)} ($agoText).',
        sources: [_date(dateOnly)],
      );
    }

    final earlier =
        RegExp(r'\b(time before|previous one|one before|penultimate)\b')
            .hasMatch(words);
    final rows = [
      for (final workout in strength)
        (
          date: workout.date,
          label:
              '${_date(workout.date)} · ${exercises(workout).map((ex) => ex.exerciseName).join(', ')}',
          details: exercises(workout)
              .map((ex) =>
                  '${ex.exerciseName}: ${ex.sets.expand((set) => [formatWeightReps(set.weight, set.reps), ...set.sequence.map(formatSetStep)]).join(', ')}')
              .join('\n'),
          sections: [
            for (final ex in exercises(workout))
              SteelReplySection(
                title: ex.exerciseName ?? 'Exercise',
                badge: _date(workout.date),
                rows: [
                  for (final (idx, set) in ex.sets.indexed) ...[
                    'Set ${idx + 1}: ${formatWeightReps(set.weight, set.reps)}',
                    for (final step in set.sequence) '↳ ${formatSetStep(step)}',
                  ],
                ],
              ),
          ],
        ),
      for (final run in running)
        (
          date: run.date,
          label: '${_date(run.date)} · ${run.miles} mi',
          details: 'You ran ${run.miles} ${run.miles == 1 ? 'mile' : 'miles'}.',
          sections: [
            SteelReplySection(
              title: 'Run',
              badge: _date(run.date),
              items: [
                (label: 'Distance', value: '${run.miles} ${run.miles == 1 ? 'mile' : 'miles'}'),
              ],
            ),
          ],
        ),
    ]..sort((a, b) => b.date.compareTo(a.date));
    final limit = view == 'compare'
        ? 2
        : view == 'list' || period.exactDay != null
            ? 6
            : 1;
    final shown = rows.skip(earlier ? 1 : 0).take(limit).toList();
    if (shown.isEmpty) {
      return SteelChatReply(
        text:
            'I found one logged $activity$focus. I don’t see an earlier one.',
      );
    }
    final intro = view == 'compare' && shown.length == 2
        ? 'Here are the two most recent entries$focus:'
        : shown.length == 1
            ? 'Here’s what you logged on ${_date(shown.single.date)}:'
            : 'Here are the matching entries$focus:';
    final totalSections = shown.expand((row) => row.sections).toList();
    final useCards = shown.length > 1 || totalSections.length > 1;
    return SteelChatReply(
      headline: useCards ? intro : null,
      text:
          '$intro\n${shown.map((row) => shown.length == 1 ? row.details : '${_date(row.date)}\n${row.details}').join('\n\n')}',
      sections: useCards ? totalSections : const [],
      sources: useCards ? shown.map((row) => row.label).toList() : const [],
    );
  }

  static String? _detectIntent(
    String words,
    ({DateTime date, bool explicitYear})? dateDetails,
  ) {
    if (RegExp(r'\b(longest|farthest|furthest|most miles|max distance|biggest run|best run)\b')
        .hasMatch(words)) {
      return 'longest';
    }
    if (RegExp(r'\b(shortest|least miles|smallest run|lightest)\b').hasMatch(words)) {
      return 'shortest';
    }
    if (RegExp(r'\b(heaviest|highest weight|personal record|pr|max weight|strongest)\b')
        .hasMatch(words)) {
      return RegExp(r'\b(run|runs|mile|miles)\b').hasMatch(words) ? 'longest' : 'heaviest';
    }
    if (RegExp(r'\b(average|avg)\b').hasMatch(words)) return 'average';
    if (RegExp(r'\b(most logged|most frequent|most common|favorite|top exercise)\b')
        .hasMatch(words)) {
      return 'favorite';
    }
    if (RegExp(r'\b(compare|progress|improv\w*|better|vs)\b').hasMatch(words)) {
      return 'compare';
    }
    if (RegExp(r'\b(how many|total|how much mileage|how far)\b').hasMatch(words)) {
      return 'count';
    }
    if (RegExp(r'\b(summarize|recap|weekly)\b').hasMatch(words)) return 'weekly';
    if (RegExp(r'\b(when did i|how long ago|how long since|days since)\b')
        .hasMatch(words)) {
      return 'when';
    }
    if (RegExp(r'\b(all my|list|show all)\b').hasMatch(words)) return 'list';
    if (dateDetails != null) return 'latest';
    if (RegExp(r'\b(last time|last workout|last run|latest|most recent|time before)\b')
        .hasMatch(words)) {
      return 'latest';
    }
    return null;
  }

  static _QueryPeriod? _parsePeriod(
    String raw,
    String words,
    DateTime today,
    ({DateTime date, bool explicitYear})? dateDetails,
  ) {
    if (RegExp(r'\b(all time|ever)\b').hasMatch(words)) {
      return _QueryPeriod.none(label: 'overall');
    }
    if (dateDetails != null) {
      return _QueryPeriod.exactDay(
        dateDetails.date,
        explicitYear: dateDetails.explicitYear,
      );
    }
    final lastDays = RegExp(r'\b(?:last|past)\s+(\d{1,3})\s+days?\b').firstMatch(words);
    if (lastDays != null) {
      final days = int.tryParse(lastDays.group(1)!);
      if (days != null && days > 0) {
        return _QueryPeriod.range(
          DateTime(today.year, today.month, today.day - days + 1),
          DateTime(today.year, today.month, today.day + 1),
          'in the last $days days',
        );
      }
    }
    final lastWeeks = RegExp(r'\b(?:last|past)\s+(\d{1,2})\s+weeks?\b').firstMatch(words);
    if (lastWeeks != null) {
      final weeks = int.tryParse(lastWeeks.group(1)!);
      if (weeks != null && weeks > 0) {
        return _QueryPeriod.range(
          DateTime(today.year, today.month, today.day - (weeks * 7) + 1),
          DateTime(today.year, today.month, today.day + 1),
          'in the last $weeks weeks',
        );
      }
    }
    if (RegExp(r'\b(this|current) week\b').hasMatch(words)) {
      final start = DateTime(today.year, today.month, today.day - today.weekday + 1);
      return _QueryPeriod.range(start, DateTime(start.year, start.month, start.day + 7), 'this week');
    }
    if (RegExp(r'\b(last|previous) week\b').hasMatch(words)) {
      final start = DateTime(today.year, today.month, today.day - today.weekday - 6);
      return _QueryPeriod.range(start, DateTime(start.year, start.month, start.day + 7), 'last week');
    }
    if (RegExp(r'\b(this|current) month\b').hasMatch(words)) {
      return _QueryPeriod.range(
        DateTime(today.year, today.month, 1),
        DateTime(today.year, today.month + 1, 1),
        'this month',
      );
    }
    if (RegExp(r'\b(last|previous) month\b').hasMatch(words)) {
      return _QueryPeriod.range(
        DateTime(today.year, today.month - 1, 1),
        DateTime(today.year, today.month, 1),
        'last month',
      );
    }
    if (RegExp(r'\b(this|current) year\b').hasMatch(words)) {
      return _QueryPeriod.range(
        DateTime(today.year, 1, 1),
        DateTime(today.year + 1, 1, 1),
        'in ${today.year}',
        year: today.year,
      );
    }
    if (RegExp(r'\b(last|previous) year\b').hasMatch(words)) {
      final lastYear = today.year - 1;
      return _QueryPeriod.range(
        DateTime(lastYear, 1, 1),
        DateTime(lastYear + 1, 1, 1),
        'in $lastYear',
        year: lastYear,
      );
    }
    final yearMatch = RegExp(r'\b(20\d{2})\b').firstMatch(raw);
    if (yearMatch != null) {
      final year = int.parse(yearMatch.group(1)!);
      return _QueryPeriod.range(
        DateTime(year, 1, 1),
        DateTime(year + 1, 1, 1),
        'in $year',
        year: year,
      );
    }
    final monthMatch = RegExp(
      r'\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|jun(?:e)?|jul(?:y)?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b',
      caseSensitive: false,
    ).firstMatch(raw);
    if (monthMatch != null) {
      const names = {
        'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
        'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
      };
      final key = monthMatch.group(1)!.toLowerCase().substring(0, 3);
      final month = names[key];
      if (month != null) {
        final year = month <= today.month ? today.year : today.year - 1;
        return _QueryPeriod.range(
          DateTime(year, month, 1),
          DateTime(year, month + 1, 1),
          'in ${_monthLabel(month)} $year',
          year: year,
        );
      }
    }
    return null;
  }

  static String _shortMonthDay(DateTime date) =>
      '${_monthLabel(date.month)} ${date.day}';

  static String _monthLabel(int month) => const [
        '', 'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ][month];

  static String _titleCaseMuscle(String raw) => raw
      .split('_')
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');

  static Set<String> _matchedExercises(String question, Set<String> names) {
    final query = _terms(question);
    final matches = {
      for (final name in names) name: _terms(name).intersection(query).length
    };
    final best =
        matches.values.fold<int>(0, (max, score) => score > max ? score : max);
    return {
      if (best > 0)
        for (final entry in matches.entries)
          if (entry.value == best) entry.key
    };
  }

  static Future<List<SteelLocalDocument>> _loadDocuments(
    Isar db,
    List<Exercise> exercises,
  ) async {
    final workouts = await db.dailyWorkouts.where().sortByDateDesc().findAll();
    final runs = await db.runningLogs.where().sortByDateDesc().findAll();
    final folders = await db.workoutFolders.where().sortByName().findAll();
    // ponytail: rank the local history in memory for now; if logs grow substantially, cache summaries in an Isar index.
    final documents = <SteelLocalDocument>[];
    for (final workout in workouts) {
      final logged = workout.exercises.map((exercise) {
        final name = exercise.exerciseName ?? 'Unknown exercise';
        return {
          'name': name,
          'target_muscle': exercise.targetMuscle,
          'target_muscles': exercise.targetMuscles,
          'secondary_muscles': exercise.secondaryMuscles,
          'sets': exercise.sets
              .map((set) => {
                    'weight': set.weight,
                    'reps': set.reps,
                    'rest_pause_seconds': set.restPauseSeconds,
                    'sub_sets': set.subSets
                        .map((subSet) => {
                              'weight': subSet.weight,
                              'reps': subSet.reps,
                              'pause_seconds': subSet.pauseSeconds,
                              'exercise_name': subSet.exerciseName,
                              'target_muscles': subSet.targetMuscles,
                              'secondary_muscles': subSet.secondaryMuscles,
                            })
                        .toList(),
                  })
              .toList(),
        };
      }).toList();
      final names = logged.map((exercise) => exercise['name']).join(', ');
      documents.add(SteelLocalDocument(
        kind: 'workout',
        label: '${_date(workout.date)} · $names',
        date: workout.date,
        searchableText: '$names ${_date(workout.date)}',
        evidence: {
          'kind': 'workout',
          'id': workout.id,
          'date': _date(workout.date),
          'exercises': logged,
        },
      ));
    }
    for (final run in runs) {
      documents.add(SteelLocalDocument(
        kind: 'run',
        label: '${_date(run.date)} · ${run.miles} mile run',
        date: run.date,
        searchableText: 'run running miles ${run.miles} ${_date(run.date)}',
        evidence: {
          'kind': 'run',
          'id': run.id,
          'date': _date(run.date),
          'miles': run.miles,
        },
      ));
    }
    for (final exercise in exercises) {
      documents.add(SteelLocalDocument(
        kind: 'exercise',
        label: 'Exercise · ${exercise.name}',
        searchableText: [
          exercise.name,
          exercise.targetMuscle,
          ...exercise.targetMuscles,
          ...exercise.secondaryMuscles,
          ...exercise.folderNames,
        ].join(' '),
        evidence: {
          'kind': 'exercise',
          'id': exercise.id,
          'name': exercise.name,
          'target_muscle': exercise.targetMuscle,
          'target_muscles': exercise.targetMuscles,
          'secondary_muscles': exercise.secondaryMuscles,
          'favorite_folders': exercise.folderNames,
          'is_favorite': exercise.isFavorite,
        },
      ));
    }
    for (final folder in folders) {
      final folderExercises = exercises
          .where((exercise) => exercise.folderNames.contains(folder.name))
          .map((exercise) => exercise.name)
          .toList();
      documents.add(SteelLocalDocument(
        kind: 'folder',
        label: 'Favorites · ${folder.name}',
        searchableText: '${folder.name} ${folderExercises.join(' ')}',
        evidence: {
          'kind': 'folder',
          'id': folder.id,
          'name': folder.name,
          'exercises': folderExercises,
        },
      ));
    }
    return documents;
  }

  static Map<String, dynamic>? _decodeOrNull(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['success'] != false) {
        return Map<String, dynamic>.from(decoded);
      }
    } on FormatException {
    }
    return null;
  }

  static Map<String, dynamic> _arguments(Object? value) {
    final parsed = value is String ? jsonDecode(value) : value;
    if (parsed is Map && parsed.keys.every((key) => key is String)) {
      return Map<String, dynamic>.from(parsed);
    }
    throw const FormatException('Steel returned invalid tool details.');
  }

  static Set<String> _terms(String value) => _words(value)
      .where((word) => word.length > 2 && !_stopWords.contains(word))
      .map((word) => word.length > 4 && word.endsWith('s')
          ? word.substring(0, word.length - 1)
          : word)
      .toSet();

  static List<String> _words(String value) =>
      _normalize(value).split(' ').where((word) => word.isNotEmpty).toList();

  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
}

class _QueryPeriod {
  final DateTime? exactDay;
  final bool explicitYear;
  final DateTime? start;
  final DateTime? end;
  final String label;
  final int? year;

  const _QueryPeriod({
    this.exactDay,
    this.explicitYear = false,
    this.start,
    this.end,
    this.label = '',
    this.year,
  });

  bool get hasBounds => exactDay != null || start != null || end != null;

  factory _QueryPeriod.none({String label = ''}) => _QueryPeriod(label: label);

  factory _QueryPeriod.exactDay(DateTime day, {required bool explicitYear}) =>
      _QueryPeriod(
        exactDay: DateTime(day.year, day.month, day.day),
        explicitYear: explicitYear,
      );

  factory _QueryPeriod.range(
    DateTime start,
    DateTime end,
    String label, {
    int? year,
  }) =>
      _QueryPeriod(start: start, end: end, label: label, year: year);
}
