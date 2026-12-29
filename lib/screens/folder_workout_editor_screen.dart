import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:intl/intl.dart';
import 'package:isar/isar.dart';

import '../models/fitness_schema.dart';
import '../services/database_service.dart';
import '../services/folder_workout_draft_service.dart';
import '../services/theme_service.dart';
import '../utils/weight_reps_format.dart';
import '../widgets/set_sequence_editor.dart';

class FolderWorkoutEditorScreen extends StatefulWidget {
  final String folderName;
  final List<Exercise> exercises;

  const FolderWorkoutEditorScreen({
    super.key,
    required this.folderName,
    required this.exercises,
  });

  @override
  State<FolderWorkoutEditorScreen> createState() =>
      _FolderWorkoutEditorScreenState();
}

class _FolderWorkoutEditorScreenState extends State<FolderWorkoutEditorScreen>
    with WidgetsBindingObserver {
  final _scrollController = ScrollController();
  final _history = DraftHistory<FolderWorkoutDraft>(maxDepth: 50);
  final Map<int, GlobalKey> _cardKeys = {};

  FolderWorkoutDraft? _draft;
  int _activeIndex = 0;
  int _editEpoch = 0;
  bool _loading = true;
  bool _saving = false;
  bool _publishing = false;
  bool _restoredFromDraft = false;
  bool _dirty = false;
  DateTime? _lastSavedAt;
  Timer? _debounceTimer;
  Timer? _periodicTimer;
  bool _pendingTextSnapshot = false;

  AppTheme get _theme => ThemeService().getResolvedTheme(context);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initializeDraft();
    _periodicTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) {
        if (_dirty && !_saving && !_publishing) {
          _persistDraftNow();
        }
      },
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _debounceTimer?.cancel();
    _periodicTimer?.cancel();
    if (_dirty && _draft != null && !_publishing) {
      unawaited(FolderWorkoutDraftService.save(_draft!));
    }
    _scrollController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive ||
            state == AppLifecycleState.detached) &&
        _dirty &&
        !_publishing) {
      unawaited(_persistDraftNow());
    }
  }

  Future<void> _initializeDraft() async {
    final saved = await FolderWorkoutDraftService.load(widget.folderName);
    if (saved != null && saved.exercises.isNotEmpty) {
      final existingNames = saved.exercises.map((item) => item.name).toSet();
      final missing = widget.exercises
          .where((ex) => !existingNames.contains(ex.name))
          .toList();
      List<FolderExerciseDraft> merged = List.of(saved.exercises);
      if (missing.isNotEmpty) {
        final history = await _loadHistory();
        for (final ex in missing) {
          merged.add(_buildDefaultExerciseDraft(ex, history));
        }
      }
      if (!mounted) return;
      setState(() {
        _draft = saved.copy(exercises: merged);
        _lastSavedAt = saved.savedAt;
        _restoredFromDraft = true;
        _loading = false;
      });
      return;
    }

    final fresh = await _buildFreshDraft();
    if (!mounted) return;
    setState(() {
      _draft = fresh;
      _loading = false;
    });
    await _persistDraftNow();
  }

  Future<List<DailyWorkout>> _loadHistory() async {
    final db = await DatabaseService().database;
    return db.dailyWorkouts.where().sortByDateDesc().findAll();
  }

  FolderExerciseDraft _buildDefaultExerciseDraft(
    Exercise exercise,
    List<DailyWorkout> history,
  ) {
    final defaults = latestSetDefaults(history, exercise.name);
    final muscles = exercise.targetMuscles.isNotEmpty
        ? exercise.targetMuscles
        : [exercise.targetMuscle];
    return FolderExerciseDraft(
      name: exercise.name,
      targetMuscle: exercise.targetMuscle,
      targetMuscles: List<String>.from(muscles),
      secondaryMuscles: List<String>.from(exercise.secondaryMuscles),
      sets: [
        SetLog()
          ..weight = defaults.weight
          ..reps = defaults.reps,
      ],
    );
  }

  Future<FolderWorkoutDraft> _buildFreshDraft() async {
    final history = await _loadHistory();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return FolderWorkoutDraft(
      folderName: widget.folderName,
      targetDate: today,
      savedAt: now,
      exercises: widget.exercises
          .map((exercise) => _buildDefaultExerciseDraft(exercise, history))
          .toList(),
    );
  }

  void _pushUndoSnapshot() {
    final current = _draft;
    if (current == null) return;
    _history.record(current.copy());
    _pendingTextSnapshot = false;
  }

  void _markDirty({bool scheduleSave = true}) {
    _dirty = true;
    if (!scheduleSave) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 600), () {
      _pendingTextSnapshot = false;
      _persistDraftNow();
    });
  }

  Future<void> _persistDraftNow() async {
    final current = _draft;
    if (current == null || _publishing) return;
    _debounceTimer?.cancel();
    if (mounted) setState(() => _saving = true);
    final now = DateTime.now();
    final snapshot = current.copy(savedAt: now);
    await FolderWorkoutDraftService.save(snapshot);
    _dirty = false;
    if (!mounted) return;
    setState(() {
      _draft = snapshot;
      _lastSavedAt = now;
      _saving = false;
    });
  }

  void _undo() {
    final current = _draft;
    if (current == null || !_history.canUndo) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final previous = _history.undo(current.copy());
    if (previous == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _draft = previous;
      _editEpoch++;
      _pendingTextSnapshot = false;
      if (_activeIndex >= previous.exercises.length) {
        _activeIndex = previous.exercises.isEmpty ? 0 : previous.exercises.length - 1;
      }
    });
    _markDirty();
  }

  void _redo() {
    final current = _draft;
    if (current == null || !_history.canRedo) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final next = _history.redo(current.copy());
    if (next == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _draft = next;
      _editEpoch++;
      _pendingTextSnapshot = false;
      if (_activeIndex >= next.exercises.length) {
        _activeIndex = next.exercises.isEmpty ? 0 : next.exercises.length - 1;
      }
    });
    _markDirty();
  }

  Future<void> _startFresh() async {
    final current = _draft;
    if (current == null) return;
    _pushUndoSnapshot();
    final fresh = await _buildFreshDraft();
    if (!mounted) return;
    setState(() {
      _draft = fresh;
      _restoredFromDraft = false;
      _activeIndex = 0;
      _editEpoch++;
    });
    await _persistDraftNow();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Reloaded latest exercise defaults.')),
      );
    }
  }

  Future<void> _pickDate() async {
    final current = _draft;
    if (current == null) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: current.targetDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );
    if (picked == null || !mounted) return;
    final normalized = DateTime(picked.year, picked.month, picked.day);
    if (normalized == current.targetDate) return;
    _pushUndoSnapshot();
    setState(() => _draft = current.copy(targetDate: normalized));
    _markDirty();
  }

  void _addSet(int exerciseIndex) {
    final current = _draft;
    if (current == null) return;
    _pushUndoSnapshot();
    final updated = current.exercises.map((item) => item.copy()).toList();
    final exercise = updated[exerciseIndex];
    final nextSet = nextSetFromLatest(exercise.sets);
    exercise.sets.add(nextSet);
    HapticFeedback.selectionClick();
    setState(() {
      _draft = current.copy(exercises: updated);
      _editEpoch++;
    });
    _markDirty();
  }

  void _removeSet(int exerciseIndex, int setIndex) {
    final current = _draft;
    if (current == null) return;
    _pushUndoSnapshot();
    final updated = current.exercises.map((item) => item.copy()).toList();
    updated[exerciseIndex].sets.removeAt(setIndex);
    setState(() {
      _draft = current.copy(exercises: updated);
      _editEpoch++;
    });
    _markDirty();
  }

  void _toggleIncluded(int exerciseIndex) {
    final current = _draft;
    if (current == null) return;
    _pushUndoSnapshot();
    final updated = current.exercises.map((item) => item.copy()).toList();
    final target = updated[exerciseIndex];
    updated[exerciseIndex] = target.copy(included: !target.included);
    setState(() => _draft = current.copy(exercises: updated));
    _markDirty();
  }

  void _onSetNumberEdited(
    int exerciseIndex,
    int setIndex, {
    double? weight,
    int? reps,
  }) {
    final current = _draft;
    if (current == null) return;
    if (!_pendingTextSnapshot) {
      _history.record(current.copy());
      _pendingTextSnapshot = true;
      setState(() {});
    }
    final set = current.exercises[exerciseIndex].sets[setIndex];
    if (weight != null) set.weight = weight;
    if (reps != null) set.reps = reps;
    _markDirty();
  }

  void _focusCard(int index) {
    final current = _draft;
    if (current == null || index < 0 || index >= current.exercises.length) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _activeIndex = index);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _cardKeys[index]?.currentContext;
      if (ctx != null) {
        final reduceMotion = MediaQuery.disableAnimationsOf(ctx);
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.08,
          duration:
              reduceMotion ? Duration.zero : const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<Exercise?> _pickSupersetExercise(String baseName) async {
    final db = await DatabaseService().database;
    final exercises = await db.exercises.where().sortByName().findAll();
    if (!mounted) return null;
    var query = '';
    return showDialog<Exercise>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) {
          final matches = exercises
              .where((exercise) =>
                  exercise.name != baseName &&
                  exercise.name.toLowerCase().contains(query))
              .toList();
          return AlertDialog(
            title: const Text('Choose a Superset Exercise'),
            content: SizedBox(
              width: 360,
              height: MediaQuery.sizeOf(context).height * 0.34,
              child: Column(children: [
                TextField(
                  decoration:
                      const InputDecoration(labelText: 'Find an exercise'),
                  onChanged: (value) =>
                      update(() => query = value.trim().toLowerCase()),
                ),
                Expanded(
                  child: matches.isEmpty
                      ? const Center(child: Text('No matching exercises.'))
                      : ListView.builder(
                          itemCount: matches.length,
                          itemBuilder: (context, index) => ListTile(
                            title: Text(matches[index].name),
                            onTap: () =>
                                Navigator.pop(dialogContext, matches[index]),
                          ),
                        ),
                ),
              ]),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancel'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _publish() async {
    final current = _draft;
    if (current == null || _publishing) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final loggedExercises = current.toLoggedExercises();
    if (loggedExercises.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter reps for at least one set before publishing.'),
        ),
      );
      return;
    }

    setState(() => _publishing = true);
    try {
      final db = await DatabaseService().database;
      final finalDate = DateTime(
        current.targetDate.year,
        current.targetDate.month,
        current.targetDate.day,
      );
      await db.writeTxn(() async {
        var dailyLog =
            await db.dailyWorkouts.filter().dateEqualTo(finalDate).findFirst();
        dailyLog ??= DailyWorkout()..date = finalDate;
        dailyLog.exercises = [...dailyLog.exercises, ...loggedExercises];
        await db.dailyWorkouts.put(dailyLog);
      });
      await FolderWorkoutDraftService.clear(widget.folderName);
      _dirty = false;
      if (!mounted) return;
      final dateLabel = DateFormat('MMM d').format(finalDate);
      final count = loggedExercises.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Published $count ${count == 1 ? "exercise" : "exercises"} to $dateLabel.',
          ),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _publishing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not publish workout: $error')),
      );
    }
  }

  bool _isFrontMuscle(String muscle) {
    const backMuscles = [
      'lats',
      'lower_back',
      'traps',
      'back_deltoids',
      'triceps',
      'glutes',
      'hamstrings',
      'calves',
      'tricep_long_head',
    ];
    return !backMuscles.contains(muscle);
  }

  String _dateLabel(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final normalized = DateTime(date.year, date.month, date.day);
    if (normalized == today) return 'Today · ${DateFormat('MMM d').format(date)}';
    return DateFormat('EEE, MMM d').format(date);
  }

  String _saveStatus() {
    if (_saving) return 'Saving…';
    if (_dirty) return 'Editing';
    if (_lastSavedAt != null) return 'Saved';
    return 'Draft';
  }

  @override
  Widget build(BuildContext context) {
    final theme = _theme;
    final colors = Theme.of(context).colorScheme;
    final draft = _draft;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _dirty && !_publishing && _draft != null) {
          unawaited(FolderWorkoutDraftService.save(_draft!));
        }
      },
      child: Scaffold(
        backgroundColor: theme.background,
        appBar: AppBar(
          backgroundColor: theme.background,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          iconTheme: IconThemeData(color: colors.onSurface),
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.folderName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.4,
                ),
              ),
              if (draft != null)
                Text(
                  '${_dateLabel(draft.targetDate)} · ${_saveStatus()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Undo',
              onPressed: _history.canUndo && !_publishing ? _undo : null,
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              tooltip: 'Redo',
              onPressed: _history.canRedo && !_publishing ? _redo : null,
              icon: const Icon(Icons.redo_rounded),
            ),
            IconButton(
              tooltip: 'Workout date',
              onPressed: draft == null || _publishing ? null : _pickDate,
              icon: const Icon(Icons.calendar_today_rounded, size: 20),
            ),
          ],
        ),
        body: _loading || draft == null
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  _buildCarouselBar(draft, colors, theme),
                  if (_restoredFromDraft)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.restore_rounded,
                                size: 16, color: colors.onSurfaceVariant),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Restored your saved draft',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _startFresh,
                              child: const Text('Start fresh'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Expanded(
                    child: draft.exercises.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                'No exercises in this folder yet.',
                                style: TextStyle(color: colors.onSurfaceVariant),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            itemCount: draft.exercises.length,
                            itemBuilder: (context, index) {
                              final key = _cardKeys.putIfAbsent(
                                  index, () => GlobalKey());
                              final isActive = index == _activeIndex;
                              final item = draft.exercises[index];
                              return KeyedSubtree(
                                key: key,
                                child: AnimatedScale(
                                  scale: reduceMotion || isActive ? 1.0 : 0.97,
                                  duration: reduceMotion
                                      ? Duration.zero
                                      : const Duration(milliseconds: 220),
                                  curve: Curves.easeOutCubic,
                                  child: _buildExerciseCarouselCard(
                                    item,
                                    index: index,
                                    total: draft.exercises.length,
                                    isActive: isActive,
                                    theme: theme,
                                    colors: colors,
                                    reduceMotion: reduceMotion,
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
        bottomNavigationBar: draft == null ? null : _buildPublishBar(draft, theme, colors),
      ),
    );
  }

  Widget _buildCarouselBar(
    FolderWorkoutDraft draft,
    ColorScheme colors,
    AppTheme theme,
  ) {
    final total = draft.exercises.length;
    if (total == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          Text(
            '${_activeIndex + 1} / $total',
            style: TextStyle(
              color: colors.onSurface,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List.generate(total, (index) {
                  final selected = index == _activeIndex;
                  final included = draft.exercises[index].included;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _focusCard(index),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 40, minHeight: 48),
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: selected
                                  ? theme.accent
                                  : colors.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${index + 1}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: selected
                                    ? colors.onPrimary
                                    : included
                                        ? colors.onSurface
                                        : colors.onSurfaceVariant.withValues(alpha: 0.5),
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                decoration:
                                    included ? null : TextDecoration.lineThrough,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Previous exercise',
            onPressed: _activeIndex > 0 ? () => _focusCard(_activeIndex - 1) : null,
            icon: const Icon(Icons.keyboard_arrow_up_rounded),
          ),
          IconButton(
            tooltip: 'Next exercise',
            onPressed:
                _activeIndex < total - 1 ? () => _focusCard(_activeIndex + 1) : null,
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildExerciseCarouselCard(
    FolderExerciseDraft item, {
    required int index,
    required int total,
    required bool isActive,
    required AppTheme theme,
    required ColorScheme colors,
    required bool reduceMotion,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mainMuscles = item.targetMuscles.isNotEmpty
        ? item.targetMuscles
        : [item.targetMuscle];
    final isFront =
        mainMuscles.isNotEmpty ? _isFrontMuscle(mainMuscles.first) : true;
    final summary = !item.included
        ? 'Skipped for this workout'
        : item.sets.isEmpty
            ? 'No sets yet'
            : item.sets.map((s) => formatWeightReps(s.weight, s.reps)).join(', ');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isActive ? theme.accent.withValues(alpha: 0.7) : colors.outlineVariant,
          width: isActive ? 1.5 : 1,
        ),
        boxShadow: isDark
            ? []
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isActive ? 0.08 : 0.04),
                  blurRadius: isActive ? 14 : 8,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => _focusCard(index),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
              child: Row(
                children: [
                  Opacity(
                    opacity: item.included ? 1.0 : 0.45,
                    child: Container(
                      width: 52,
                      height: 68,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          SvgPicture.asset(
                            isFront
                                ? 'assets/body_front_base.svg'
                                : 'assets/body_back_base.svg',
                            colorFilter: ColorFilter.mode(
                              isDark ? Colors.grey[800]! : Colors.grey[300]!,
                              BlendMode.srcIn,
                            ),
                          ),
                          ...item.secondaryMuscles
                              .where((m) => _isFrontMuscle(m) == isFront)
                              .map((m) => SvgPicture.asset(
                                    isFront
                                        ? 'assets/front_$m.svg'
                                        : 'assets/back_$m.svg',
                                    colorFilter: ColorFilter.mode(
                                      theme.accent.withValues(alpha: 0.4),
                                      BlendMode.srcIn,
                                    ),
                                  )),
                          ...mainMuscles
                              .where((m) => _isFrontMuscle(m) == isFront)
                              .map((m) => SvgPicture.asset(
                                    isFront
                                        ? 'assets/front_$m.svg'
                                        : 'assets/back_$m.svg',
                                    colorFilter: ColorFilter.mode(
                                      theme.accent,
                                      BlendMode.srcIn,
                                    ),
                                  )),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Opacity(
                      opacity: item.included ? 1.0 : 0.55,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.onSurface,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              letterSpacing: -0.3,
                              decoration: item.included
                                  ? null
                                  : TextDecoration.lineThrough,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isActive
                                ? mainMuscles
                                    .map((m) => m.replaceAll('_', ' '))
                                    .join(', ')
                                    .toUpperCase()
                                : summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isActive
                                  ? theme.accent.withValues(alpha: 0.9)
                                  : colors.onSurfaceVariant,
                              fontSize: isActive ? 11 : 12,
                              fontWeight:
                                  isActive ? FontWeight.w700 : FontWeight.w500,
                              letterSpacing: isActive ? 0.8 : 0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: item.included
                        ? 'Skip exercise'
                        : 'Include exercise',
                    onPressed: () => _toggleIncluded(index),
                    icon: Icon(
                      item.included
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      color: item.included
                          ? colors.onSurfaceVariant
                          : theme.accent,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: !isActive || !item.included
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Divider(color: colors.outlineVariant, height: 12),
                        ...List.generate(item.sets.length, (setIndex) {
                          final set = item.sets[setIndex];
                          final weightText = set.weight == 0
                              ? ''
                              : formatWeightValue(set.weight);
                          final repsText =
                              set.reps == 0 ? '' : set.reps.toString();
                          return Padding(
                            key: ValueKey('e${_editEpoch}_x${index}_s$setIndex'),
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Column(
                              children: [
                                Row(
                                  children: [
                                    SizedBox(
                                      width: 22,
                                      child: Text(
                                        '${setIndex + 1}',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: colors.onSurface,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 4),
                                        child: TextFormField(
                                          initialValue: weightText,
                                          keyboardType: const TextInputType
                                              .numberWithOptions(decimal: true),
                                          inputFormatters: [
                                            FilteringTextInputFormatter.allow(
                                                RegExp(r'(^\d*\.?\d*)')),
                                          ],
                                          style: TextStyle(
                                            color: colors.onSurface,
                                            fontWeight: FontWeight.bold,
                                          ),
                                          decoration: InputDecoration(
                                            labelText: 'lbs',
                                            hintText: formatWeightValue(set.weight),
                                            isDense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 12,
                                            ),
                                            filled: true,
                                            fillColor:
                                                colors.surfaceContainerHighest,
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: BorderSide(
                                                color: colors.outlineVariant,
                                              ),
                                            ),
                                            enabledBorder: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: BorderSide(
                                                color: colors.outlineVariant,
                                              ),
                                            ),
                                          ),
                                          onChanged: (value) =>
                                              _onSetNumberEdited(
                                            index,
                                            setIndex,
                                            weight: double.tryParse(value) ?? 0.0,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 4),
                                        child: TextFormField(
                                          initialValue: repsText,
                                          keyboardType: TextInputType.number,
                                          inputFormatters: [
                                            FilteringTextInputFormatter
                                                .digitsOnly,
                                          ],
                                          style: TextStyle(
                                            color: colors.onSurface,
                                            fontWeight: FontWeight.bold,
                                          ),
                                          decoration: InputDecoration(
                                            labelText: 'Reps',
                                            hintText: set.reps.toString(),
                                            isDense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 12,
                                            ),
                                            filled: true,
                                            fillColor:
                                                colors.surfaceContainerHighest,
                                            border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: BorderSide(
                                                color: colors.outlineVariant,
                                              ),
                                            ),
                                            enabledBorder: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              borderSide: BorderSide(
                                                color: colors.outlineVariant,
                                              ),
                                            ),
                                          ),
                                          onChanged: (value) =>
                                              _onSetNumberEdited(
                                            index,
                                            setIndex,
                                            reps: int.tryParse(value) ?? 0,
                                          ),
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Remove set',
                                      constraints: const BoxConstraints(
                                          minWidth: 48, minHeight: 48),
                                      onPressed: item.sets.length <= 1
                                          ? null
                                          : () => _removeSet(index, setIndex),
                                      icon: const Icon(
                                        Icons.remove_circle_outline,
                                        size: 20,
                                      ),
                                    ),
                                  ],
                                ),
                                SetSequenceEditor(
                                  set: set,
                                  onBeforeChange: _pushUndoSnapshot,
                                  onChanged: () {
                                    setState(() {});
                                    _markDirty();
                                  },
                                  chooseExercise: () =>
                                      _pickSupersetExercise(item.name),
                                ),
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => _addSet(index),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: colors.outlineVariant),
                                minimumSize: const Size(0, 48),
                              ),
                              icon: const Icon(Icons.add, size: 18),
                              label: const Text('Add set'),
                            ),
                            const Spacer(),
                            if (index < total - 1)
                              TextButton.icon(
                                onPressed: () => _focusCard(index + 1),
                                icon: const Icon(Icons.arrow_downward_rounded,
                                    size: 18),
                                label: const Text('Next'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildPublishBar(
    FolderWorkoutDraft draft,
    AppTheme theme,
    ColorScheme colors,
  ) {
    final validExercises = draft.toLoggedExercises().length;
    final validSets = draft.validSetCount;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$validExercises ex · $validSets ${validSets == 1 ? "set" : "sets"}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      _dateLabel(draft.targetDate),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                onPressed: _publishing || validExercises == 0 ? null : _publish,
                style: FilledButton.styleFrom(
                  backgroundColor: theme.accent,
                  foregroundColor: colors.onPrimary,
                  minimumSize: const Size(124, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: _publishing
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.onPrimary,
                        ),
                      )
                    : const Icon(Icons.publish_rounded, size: 20),
                label: Text(
                  _publishing ? 'Publishing…' : 'Publish',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
