import 'dart:async';

import 'package:flutter/material.dart';

import '../models/fitness_schema.dart';
import '../services/needle_workout_service.dart';
import '../services/steel_chat_service.dart';
import '../services/steel_guardrails.dart';
import '../services/theme_service.dart';
import '../utils/weight_reps_format.dart';
import 'steel_delete_confirmation_dialog.dart';

class SteelChatDialogResult {
  final bool openPlanner;
  final WorkoutLogDraft? draft;

  const SteelChatDialogResult({this.openPlanner = false, this.draft});
}

class SteelChatDialog extends StatefulWidget {
  final VoidCallback onDataChanged;

  const SteelChatDialog({super.key, required this.onDataChanged});

  @override
  State<SteelChatDialog> createState() => _SteelChatDialogState();
}

class _SteelChatDialogState extends State<SteelChatDialog> {
  static const _maxExchanges = 10;
  static const _suggestions = [
    ('Build a workout', 'Use my recent training and equipment.'),
    ('Log a workout', 'Help me turn a workout into a draft.'),
    ('Ask my history', 'What did I do last time?'),
    ('Weekly recap', 'Summarize my training this week.'),
  ];

  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <_SteelMessage>[
    _SteelMessage(
      role: 'assistant',
      text:
          'Hi, I’m Steel. Ask me about your training, or tell me what you need.',
    ),
  ];
  final _history = <Map<String, String>>[];
  int _exchangeCount = 0;
  int _loaded = 0;
  int _total = -1;
  bool _working = false;

  AppTheme get _theme => ThemeService().getResolvedTheme(context);
  String get _memoryLabel => _exchangeCount <= _maxExchanges
      ? '$_exchangeCount/$_maxExchanges exchanges in memory'
      : 'Remembering the last $_maxExchanges of $_exchangeCount exchanges';

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    unawaited(NeedleWorkoutService.resetConversation().catchError((_) {}));
    super.dispose();
  }

  Future<void> _send([String? message]) async {
    final request = (message ?? _input.text).trim();
    if (_working || request.isEmpty) return;
    if (request.length > 1200) {
      setState(() => _messages.add(_SteelMessage(
            role: 'assistant',
            text:
                'Keep each message under 1,200 characters and I can help with it.',
            isError: true,
          )));
      _scrollToEnd();
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _input.clear();
      _working = true;
      _loaded = 0;
      _total = -1;
      _messages.add(_SteelMessage(role: 'user', text: request));
    });
    _scrollToEnd();
    try {
      final reply = await SteelChatService.ask(
        request,
        sessionHistory: List.unmodifiable(_history),
        onProgress: (loaded, total) {
          if (mounted)
            setState(() {
              _loaded = loaded;
              _total = total;
            });
        },
      );
      if (!mounted) return;
      setState(() {
        _messages.add(_SteelMessage(
          role: 'assistant',
          text: reply.text,
          reply: reply,
          request: request,
        ));
        _remember(request, reply.text);
      });
    } catch (error) {
      if (!mounted) return;
      final message = _friendlyError(error);
      setState(() {
        _messages.add(_SteelMessage(
          role: 'assistant',
          text: message,
          isError: true,
        ));
        _remember(request, message);
      });
    } finally {
      if (mounted) {
        setState(() => _working = false);
        _scrollToEnd();
      }
    }
  }

  String _friendlyError(Object error) {
    if (error is FormatException) return error.message.toString();
    if (error is UnsupportedError ||
        error.toString().contains('UnsupportedError')) {
      return 'Steel needs a supported ARM Android device. Your workout data stays in the app, and you can still use the regular workout logger.';
    }
    return 'I couldn’t finish that. Try asking about one exercise, workout, or change at a time.';
  }

  void _remember(String request, String response) {
    _exchangeCount++;
    _history
      ..add({'role': 'user', 'content': _limit(request)})
      ..add({'role': 'assistant', 'content': _limit(response)});
    while (_history.length > _maxExchanges * 2) {
      _history.removeAt(0);
    }
  }

  String _limit(String text) =>
      text.length <= 300 ? text : '${text.substring(0, 297)}...';

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _selectSuggestion(int index) {
    if (index == 0) {
      Navigator.pop(context, const SteelChatDialogResult(openPlanner: true));
      return;
    }
    _send(_suggestions[index].$2);
  }

  Future<void> _approve(_SteelMessage message) async {
    final action = message.reply?.action;
    if (action == null || action.operation == 'read' || _working) return;
    final request = message.request ?? '';
    if (!SteelGuardrails.allowsOperation(request, action.operation)) {
      setState(() => message.text = action.operation == 'delete'
          ? 'I can delete one item at a time. Please name one record.'
          : 'I can only apply a change you clearly asked me to make.');
      return;
    }
    setState(() => _working = true);
    try {
      if (action.operation == 'delete') {
        final approved = await SteelDeleteConfirmationDialog.show(
          context,
          summary: action.summary,
          cardColor: _theme.card,
          textColor: _theme.text,
          secondaryTextColor: _theme.subText,
        );
        if (approved != true || !mounted) return;
      }
      await NeedleWorkoutService.applyApprovedDataAction(action);
      if (!mounted) return;
      setState(() {
        message.text = switch (action.operation) {
          'create' => 'Done. I added it to your local app data.',
          'update' => 'Done. I saved that change on this device.',
          'delete' => 'Done. I deleted the selected item.',
          _ => 'Done.',
        };
        message.reply = null;
      });
      widget.onDataChanged();
    } catch (error) {
      if (mounted)
        setState(() => message.text = error is FormatException
            ? error.message
            : 'I couldn’t confirm that change finished. Check the record before trying again.');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = _theme;
    final colors = Theme.of(context).colorScheme;
    return Dialog(
      backgroundColor: theme.card,
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 560,
          maxHeight: MediaQuery.sizeOf(context).height * .92,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Column(children: [
            Row(children: [
              CircleAvatar(
                  backgroundColor: colors.surfaceContainerHighest,
                  child:
                      Icon(Icons.auto_awesome, size: 21, color: theme.accent)),
              const SizedBox(width: 12),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text('Steel',
                        style: Theme.of(context).textTheme.titleLarge),
                    Text('On-device training assistant',
                        style: TextStyle(
                            color: colors.onSurfaceVariant, fontSize: 12)),
                  ])),
              IconButton(
                tooltip: 'Close',
                onPressed: _working ? null : () => Navigator.pop(context),
                icon: Icon(Icons.close, color: theme.subText),
              ),
            ]),
            const Divider(height: 16),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _messages.length + (_working ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_working && index == _messages.length) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 36, 10),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            LinearProgressIndicator(
                              value: _total > 0
                                  ? (_loaded / _total).clamp(0, 1)
                                  : null,
                              color: theme.accent,
                              backgroundColor: theme.background,
                            ),
                            const SizedBox(height: 8),
                            Text(
                                _loaded == 0
                                    ? 'Getting Steel ready…'
                                    : 'Steel is thinking…',
                                style: TextStyle(
                                    color: theme.subText, fontSize: 12)),
                          ]),
                    );
                  }
                  final bubble = _messageBubble(_messages[index], theme);
                  if (index != 0) return bubble;
                  return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bubble,
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            children: List.generate(
                                _suggestions.length,
                                (i) => ActionChip(
                                      avatar: Icon(
                                          const [
                                            Icons.fitness_center,
                                            Icons.edit_note,
                                            Icons.manage_search,
                                            Icons.insights
                                          ][i],
                                          color: colors.primary,
                                          size: 18),
                                      label: Text(_suggestions[i].$1),
                                      onPressed: _working
                                          ? null
                                          : () => _selectSuggestion(i),
                                      backgroundColor: colors.surface,
                                      side: BorderSide(
                                          color: colors.outlineVariant),
                                    )),
                          ),
                        ),
                      ]);
                },
              ),
            ),
            const Divider(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 1,
                  maxLines: 4,
                  enabled: !_working,
                  maxLength: 1200,
                  buildCounter: (context,
                          {required currentLength,
                          required isFocused,
                          maxLength}) =>
                      null,
                  textCapitalization: TextCapitalization.sentences,
                  onSubmitted: (_) => _send(),
                  style: TextStyle(color: theme.text),
                  decoration: InputDecoration(
                    hintText: 'Ask Steel anything…',
                    hintStyle: TextStyle(color: colors.onSurfaceVariant),
                    helperText: _memoryLabel,
                    helperStyle:
                        TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
                    filled: true,
                    fillColor: colors.surfaceContainerHighest,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(18),
                        borderSide: BorderSide.none),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Send',
                onPressed: _working || _input.text.trim().isEmpty
                    ? null
                    : () => _send(),
                style: IconButton.styleFrom(
                    backgroundColor: theme.accent,
                    foregroundColor: colors.onPrimary),
                icon: const Icon(Icons.send_rounded),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _messageBubble(_SteelMessage message, AppTheme theme) {
    final fromUser = message.role == 'user';
    final reply = message.reply;
    final colors = Theme.of(context).colorScheme;
    final hasSections = reply != null && reply.sections.isNotEmpty;
    final displayText = hasSections
        ? (reply.headline ?? message.text.split('\n').first)
        : message.text;
    final readLines = reply != null &&
            reply.action == null &&
            !hasSections &&
            !fromUser &&
            displayText.contains('\n')
        ? displayText
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList()
        : const <String>[];
    final showSplitLines = readLines.length >= 2;
    return Align(
      alignment: fromUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 440),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color:
              fromUser ? theme.accent.withValues(alpha: .16) : theme.background,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(fromUser ? 16 : 4),
            bottomRight: Radius.circular(fromUser ? 4 : 16),
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (showSplitLines)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (idx, line) in readLines.indexed) ...[
                    if (idx > 0) Divider(height: 10, color: colors.outlineVariant),
                    Text(line,
                        style: TextStyle(
                            color: message.isError ? theme.accent : theme.text,
                            fontSize: 13,
                            height: 1.35)),
                  ],
                ],
              ),
            )
          else
            Text(displayText,
                style: TextStyle(
                    color: message.isError ? theme.accent : theme.text,
                    fontSize: hasSections ? 14 : 15,
                    fontWeight:
                        hasSections ? FontWeight.w600 : FontWeight.normal,
                    height: 1.4)),
          if (hasSections) ...[
            const SizedBox(height: 8),
            for (final (idx, section) in reply.sections.indexed) ...[
              if (idx > 0) const SizedBox(height: 8),
              _sectionCard(
                theme,
                colors,
                section,
                showTitle:
                    section.title != displayText || section.badge != null,
              ),
            ],
          ],
          if (reply?.draft case final draft?) ...[
            const SizedBox(height: 10),
            _detailCard(
              theme,
              colors,
              Icons.edit_note,
              draft.exercise.name,
              [
                for (final (idx, set) in draft.sets.indexed)
                  'Set ${idx + 1}: ${formatWeightReps(set.weight, set.reps)}',
              ],
              badge: 'Draft',
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.pop(context, SteelChatDialogResult(draft: draft)),
              icon: const Icon(Icons.fact_check_outlined, size: 17),
              label: const Text('Review in logger'),
            ),
          ],
          if (reply?.action case final action?) ...[
            const SizedBox(height: 10),
            _detailCard(
              theme,
              colors,
              Icons.storage_outlined,
              'Proposed change',
              [action.summary],
              badge: action.operation.toUpperCase(),
            ),
            if (action.operation != 'read') ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: _working ? null : () => _approve(message),
                style: FilledButton.styleFrom(
                    backgroundColor: theme.accent,
                    foregroundColor: colors.onPrimary),
                icon: const Icon(Icons.check, size: 17),
                label: Text(action.operation == 'delete'
                    ? 'Review deletion'
                    : 'Approve change'),
              ),
            ],
          ],
          if (reply != null && reply.selectedExercises.isNotEmpty) ...[
            const SizedBox(height: 10),
            _exerciseListCard(theme, colors, reply.selectedExercises),
          ],
          if (reply != null && reply.sources.isNotEmpty) ...[
            const SizedBox(height: 10),
            Divider(height: 1, color: colors.outlineVariant),
            const SizedBox(height: 8),
            Text('Sources',
                style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 11,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: reply.sources
                  .take(4)
                  .map((source) => Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: theme.card,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: colors.outlineVariant),
                        ),
                        child: Text(source,
                            style: TextStyle(
                                color: colors.onSurfaceVariant, fontSize: 11)),
                      ))
                  .toList(),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _sectionCard(
    AppTheme theme,
    ColorScheme colors,
    SteelReplySection section, {
    bool showTitle = true,
  }) {
    final hasHeader = showTitle || section.badge != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (hasHeader)
          Row(children: [
            if (showTitle)
              Expanded(
                child: Text(section.title,
                    style: TextStyle(
                        color: theme.text,
                        fontWeight: FontWeight.w700,
                        fontSize: 13)),
              ),
            if (section.badge case final badge?)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(badge,
                    style: TextStyle(
                        color: theme.accent,
                        fontSize: 10,
                        fontWeight: FontWeight.w700)),
              ),
          ]),
        if (section.items.isNotEmpty) ...[
          if (hasHeader) const SizedBox(height: 8),
          if (section.compactGrid)
            LayoutBuilder(builder: (context, constraints) {
              const spacing = 8.0;
              final tileWidth = (constraints.maxWidth - spacing) / 2;
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: section.items
                    .map((item) => SizedBox(
                          width: tileWidth,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: theme.background,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(item.value,
                                    style: TextStyle(
                                        color: theme.text,
                                        fontSize: 15,
                                        fontWeight: FontWeight.bold)),
                                const SizedBox(height: 2),
                                Text(item.label,
                                    style: TextStyle(
                                        color: colors.onSurfaceVariant,
                                        fontSize: 11)),
                              ],
                            ),
                          ),
                        ))
                    .toList(),
              );
            })
          else
            ...section.items.map((item) => Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(item.label,
                          style: TextStyle(
                              color: colors.onSurfaceVariant, fontSize: 12)),
                      Text(item.value,
                          style: TextStyle(
                              color: theme.text,
                              fontSize: 13,
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                )),
        ],
        if (section.rows.isNotEmpty) ...[
          const SizedBox(height: 6),
          Divider(height: 1, color: colors.outlineVariant),
          const SizedBox(height: 6),
          for (final row in section.rows)
            Padding(
              padding: EdgeInsets.only(
                  left: row.startsWith('↳') ? 10 : 0, top: 3, bottom: 2),
              child: Text(row,
                  style: TextStyle(
                      color: row.startsWith('↳')
                          ? colors.onSurfaceVariant
                          : theme.text,
                      fontSize: row.startsWith('↳') ? 12 : 13,
                      height: 1.35)),
            ),
        ],
      ]),
    );
  }

  Widget _exerciseListCard(
      AppTheme theme, ColorScheme colors, List<Exercise> exercises) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.fitness_center, size: 15, color: theme.accent),
          const SizedBox(width: 6),
          Text('Suggested exercises',
              style: TextStyle(
                  color: theme.text,
                  fontWeight: FontWeight.w700,
                  fontSize: 13)),
        ]),
        const SizedBox(height: 6),
        for (final (idx, exercise) in exercises.indexed) ...[
          if (idx > 0) Divider(height: 10, color: colors.outlineVariant),
          Row(children: [
            Expanded(
              child: Text(exercise.name,
                  style: TextStyle(
                      color: theme.text,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            Text(
              exercise.targetMuscle.replaceAll('_', ' ').toUpperCase(),
              style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 10,
                  fontWeight: FontWeight.w600),
            ),
          ]),
        ],
      ]),
    );
  }

  Widget _detailCard(AppTheme theme, ColorScheme colors, IconData icon,
          String title, List<String> lines, {String? badge}) =>
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: theme.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 16, color: theme.accent),
            const SizedBox(width: 7),
            Expanded(
              child: Text(title,
                  style: TextStyle(
                      color: theme.text,
                      fontWeight: FontWeight.w700,
                      fontSize: 13)),
            ),
            if (badge != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(badge,
                    style: TextStyle(
                        color: theme.accent,
                        fontSize: 10,
                        fontWeight: FontWeight.w700)),
              ),
          ]),
          const SizedBox(height: 6),
          Divider(height: 1, color: colors.outlineVariant),
          const SizedBox(height: 6),
          ...lines.map((line) => Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(line,
                  style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 13,
                      height: 1.35)))),
        ]),
      );
}

class _SteelMessage {
  final String role;
  String text;
  SteelChatReply? reply;
  final bool isError;
  final String? request;

  _SteelMessage({
    required this.role,
    required this.text,
    this.reply,
    this.isError = false,
    this.request,
  });
}
