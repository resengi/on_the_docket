import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_strings.dart';
import '../../core/constants/scaled_layout.dart';
import '../../core/constants/ui_constants.dart';
import '../../data/models/occurrence_state.dart';
import '../../data/repositories/docket_repository.dart';
import '../../data/services/change_set.dart';
import '../../domain/definition_edit.dart';
import '../../domain/occurrence/edit_census.dart';
import '../utils/date_utils.dart';
import '../utils/field_change.dart';
import 'change_review_model.dart';
import 'field_change_list.dart';
import 'hand_drawn_action_button.dart';
import 'load_failure.dart';

/// The review of a change set — the editor's save, an import, a restore, or
/// ending a series before an occurrence: what will be done, a range import's
/// field rows per updated item, the shaping choices (scope, count) and every
/// question the comparison raised — two values for one field, an occurrence the
/// pattern does not produce, a move onto a produced day, a delete that meets a
/// change, contradicting actions, differing backup rows — and the problems it
/// reports. Every answer that changes what will be written reshapes the set
/// through the repository, so the diffs and the questions on screen are always
/// those of the plan that will be applied; an answer the planner refuses, or
/// whose re-plan fails a read, is reported and the answers return to the last
/// accepted plan's, so the chosen options are always the plan's too. Apply
/// pops with a [ReviewOutcome]: that set and the answers; cancelling pops with
/// null. Document problems offer cancel only. Presented as a page, or —
/// through [ChangeReviewPage.show] — as a sheet when there is one action and
/// one question.
class ChangeReviewPage extends StatefulWidget {
  const ChangeReviewPage({
    required this.set,
    required this.repository,
    this.compact = false,
    super.key,
  });

  final ChangeSet set;
  final DocketRepository repository;

  /// The sheet form: no app bar or summary, just the decision and buttons.
  final bool compact;

  /// Shows the review for [set] and returns the reshaped set with its
  /// answers, or null when the user cancels. A single action with a single
  /// choice or question is a sheet; anything more is a page.
  static Future<ReviewOutcome?> show(
    BuildContext context,
    ChangeSet set,
    DocketRepository repository,
  ) {
    final single =
        set.actions.length == 1 &&
        set.shaping.length + set.questions.length == 1 &&
        set.problems.isEmpty &&
        set.documentProblems.isEmpty;
    if (single) {
      return showModalBottomSheet<ReviewOutcome>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SafeArea(
          child: ChangeReviewPage(
            set: set,
            repository: repository,
            compact: true,
          ),
        ),
      );
    }
    return Navigator.push<ReviewOutcome>(
      context,
      MaterialPageRoute(
        builder: (_) => ChangeReviewPage(set: set, repository: repository),
      ),
    );
  }

  @override
  State<ChangeReviewPage> createState() => _ChangeReviewPageState();
}

class _ChangeReviewPageState extends State<ChangeReviewPage> {
  final _scopes = <String, Map<PinField, MetadataScope>>{};
  final _counts = <String, CountResolution>{};
  final _values = <String, ValueAnswer>{};
  final _existence = <String, ExistenceAnswer>{};
  final _collisions = <String, CollisionAnswer>{};
  late ChangeReviewModel _vm;

  /// The answers the plan on screen was built under; a refused or failed
  /// reshape returns the answer maps to these, any answer recorded while it
  /// ran with the refused one.
  late ChangeResolutions _accepted;

  /// Reshapes queued while one is running; the last answers win.
  bool _reshaping = false;
  bool _reshapeAgain = false;

  @override
  void initState() {
    super.initState();
    _vm = ChangeReviewModel(widget.set);
    _seedDefaults();
    _accepted = _resolutions;
  }

  void _restoreAnswers(ChangeResolutions a) {
    _scopes
      ..clear()
      ..addAll({
        for (final e in a.metadataScopes.entries) e.key: Map.of(e.value),
      });
    _counts
      ..clear()
      ..addAll(a.countResolutions);
    _values
      ..clear()
      ..addAll(a.values);
    _existence
      ..clear()
      ..addAll(a.existence);
    _collisions
      ..clear()
      ..addAll(a.collisions);
  }

  /// Pre-answers what has a ruled default: a scope applies to future
  /// occurrences. A count question has no default; every comparison question, a
  /// restore's device-or-backup rows included, is the user's to answer.
  void _seedDefaults() {
    for (final s in _vm.shaping) {
      if (s case ScopeChoice(:final definitionId, :final field)) {
        (_scopes[definitionId] ??= {})[field] ??= MetadataScope.applyToFuture;
      }
    }
  }

  /// Every device-or-backup decision set to [side] at once, nothing applied;
  /// any row can be changed afterwards.
  void _fillAll(ValueAnswer side) => _answer(() {
    for (final q in _vm.questions) {
      if (q is ValueQuestion && q.deviceOrBackup) {
        _values[q.key] = side;
      }
    }
  });

  bool get _allAnswered =>
      _vm.shaping.every(
        (s) => switch (s) {
          ScopeChoice() => true,
          CountQuestion(:final definitionId) => _counts.containsKey(
            definitionId,
          ),
        },
      ) &&
      _vm.questions.every(
        (q) => switch (q) {
          ValueQuestion() => _values.containsKey(q.key),
          ExistenceQuestion() => _existence.containsKey(q.key),
          CollisionQuestion() => _collisions.containsKey(q.key),
        },
      );

  /// Records an answer that changes what will be written and re-plans the
  /// set under all answers so far; the questions and diffs shown follow.
  void _answer(void Function() record) {
    setState(record);
    _reshape();
  }

  Future<void> _reshape() async {
    if (_reshaping) {
      _reshapeAgain = true;
      return;
    }
    _reshaping = true;
    try {
      do {
        _reshapeAgain = false;
        // Planned from the set the review opened with, under the answers as
        // they stand now: an answer changed back undoes what the earlier one
        // chose.
        final asked = _resolutions;
        final ChangeSet shaped;
        try {
          shaped = await widget.repository.reshape(widget.set, asked);
        } on Exception catch (e) {
          // The planner refuses with a FormatException; any other exception
          // is a read that failed.
          if (mounted) {
            setState(() {
              _restoreAnswers(_accepted);
              _seedDefaults();
            });
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(switch (e) {
                  FormatException(:final message) =>
                    'This choice cannot apply: $message',
                  _ => LoadFailure.sentence('this choice'),
                }),
              ),
            );
          }
          continue;
        }
        if (!mounted) {
          return;
        }
        setState(() {
          _vm = ChangeReviewModel(shaped);
          _seedDefaults();
          _accepted = asked;
        });
      } while (_reshapeAgain);
    } finally {
      _reshaping = false;
    }
  }

  /// The answers as one object, a copy: the constructor copies the flat
  /// maps, the scope maps are copied here.
  ChangeResolutions get _resolutions => ChangeResolutions(
    metadataScopes: {for (final e in _scopes.entries) e.key: Map.of(e.value)},
    countResolutions: _counts,
    values: _values,
    existence: _existence,
    collisions: _collisions,
  );

  /// Whether the current answers drop [d]: a delete that is one of several
  /// changes to its subject, answered to keep the subject.
  bool _dropped(DefinitionDelete d) =>
      d.otherKeys.isNotEmpty && _values[d.questionKey] == ValueAnswer.before;

  /// Actions the problems and the current answers drop, for the summary.
  List<String> get _skippedDescriptions {
    final v = _vm.set;
    final out = <String>[for (final p in v.problems) p.describe];
    for (final d in v.deletes) {
      final n = d.otherKeys.length;
      if (_dropped(d)) {
        out.add('${d.describe} (kept instead)');
      } else if (n > 0 && _values[d.questionKey] == ValueAnswer.after) {
        out.add(
          '${AppStrings.plural(n, 'other change')} to "${d.subject}" (deleted instead)',
        );
      }
    }
    for (final pair in v.pairs) {
      final losers = pair.losers(_values);
      for (final o in pair.options) {
        if (losers.contains(o.key)) {
          out.add(o.describe);
        }
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      return _compact(context);
    }
    final set = _vm.set;
    final skipped = _skippedDescriptions;
    final all = [
      ..._vm.shaping.map(_shapingDecision),
      for (final q in _vm.questions) _questionDecision(q),
    ];
    final decisions = _grouped(all);
    return Scaffold(
      backgroundColor: AppColors.backgroundPrimary,
      appBar: AppBar(
        title: Text(_vm.isRestore ? 'Review restore' : 'Review changes'),
        backgroundColor: AppColors.backgroundPrimary,
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(UIConstants.spacingL),
        children: [
          if (set.documentProblems.isNotEmpty) ...[
            _heading(
              'This document cannot be imported',
              color: AppColors.error,
            ),
            const SizedBox(height: UIConstants.spacingS),
            ...set.documentProblems.map(
              (m) => _MessageRow(
                icon: Icons.error_outline,
                color: AppColors.error,
                text: m,
              ),
            ),
          ] else ...[
            if (_vm.showSummary) ...[
              _heading('Summary'),
              const SizedBox(height: UIConstants.spacingS),
            ],
            for (final section in _vm.sections)
              _ExpandableSummaryRow(
                icon: switch (section.category) {
                  ReviewCategory.create => Icons.add_circle_outline,
                  ReviewCategory.update => Icons.edit_outlined,
                  ReviewCategory.delete => Icons.delete_outlined,
                },
                text: section.label,
                isDestructive: section.category == ReviewCategory.delete,
                children: section.details
                    .map(
                      (d) => _DetailRow(
                        d,
                        isDestructive:
                            section.category == ReviewCategory.delete,
                      ),
                    )
                    .toList(),
              ),
            if (set.updates.isNotEmpty && _vm.showSummary)
              _ExpandableSummaryRow(
                icon: Icons.edit_outlined,
                text:
                    '${AppStrings.plural(set.updates.length, 'existing item')} to update',
                children: [
                  for (final u in set.updates)
                    _SummaryItem(
                      title: u.sourceKeys.length > 1
                          ? '${u.subject} (${u.sourceKeys.length} updates merged)'
                          : u.subject,
                      changes: _vm.diffs[u.existing.id] ?? const [],
                    ),
                ],
              ),
            if (set.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: UIConstants.spacingS),
                child: Text(
                  'Nothing to import.',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
            if (skipped.isNotEmpty) ...[
              const SizedBox(height: UIConstants.spacingM),
              _ExpandableSummaryRow(
                icon: Icons.remove_circle_outline,
                text: '${skipped.length} skipped',
                children: skipped.map((d) => _DetailRow(d)).toList(),
              ),
            ],
            if (set.problems.isNotEmpty) ...[
              const SizedBox(height: UIConstants.spacingL),
              _heading('Problems', color: AppColors.warning),
              const SizedBox(height: UIConstants.spacingS),
              for (final p in set.problems)
                _MessageRow(
                  icon: Icons.block_outlined,
                  color: AppColors.warning,
                  text: 'Skipped ${p.describe}: ${p.message}',
                ),
            ],
            if (decisions.isNotEmpty) ...[
              const SizedBox(height: UIConstants.spacingL),
              _heading('Decisions'),
              const SizedBox(height: UIConstants.spacingS),
              if (set.fromBackup) ...[
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: HandDrawnActionButton(
                          label: "Use the backup's for everything",
                          color: AppColors.textSecondary,
                          textColor: AppColors.textPrimary,
                          backgroundColor: AppColors.cardBackground,
                          onTap: () => _fillAll(ValueAnswer.after),
                        ),
                      ),
                      const SizedBox(width: UIConstants.spacingM),
                      Expanded(
                        child: HandDrawnActionButton(
                          label: "Use the device's for everything",
                          color: AppColors.textSecondary,
                          textColor: AppColors.textPrimary,
                          backgroundColor: AppColors.cardBackground,
                          onTap: () => _fillAll(ValueAnswer.before),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: UIConstants.spacingM),
              ],
              ...decisions,
            ],
          ],
          const SizedBox(height: UIConstants.spacingXXL),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text(AppStrings.cancel),
                ),
              ),
              const SizedBox(width: UIConstants.spacingM),
              Expanded(
                child: FilledButton(
                  onPressed: _vm.canApply && _allAnswered && !_reshaping
                      ? _onApply
                      : null,
                  child: const Text(AppStrings.apply),
                ),
              ),
            ],
          ),
          const SizedBox(height: UIConstants.spacingL),
        ],
      ),
    );
  }

  /// The sheet form: the decision card(s) and the two buttons.
  Widget _compact(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      UIConstants.spacingL,
      UIConstants.spacingL,
      UIConstants.spacingL,
      UIConstants.spacingXXL,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final s in _vm.shaping) _shapingCard(s),
        for (final q in _vm.questions) _questionCard(q),
        const SizedBox(height: UIConstants.spacingS),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text(AppStrings.cancel),
              ),
            ),
            const SizedBox(width: UIConstants.spacingM),
            Expanded(
              child: FilledButton(
                onPressed: _vm.canApply && _allAnswered && !_reshaping
                    ? _onApply
                    : null,
                child: const Text(AppStrings.apply),
              ),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _heading(String text, {Color color = AppColors.textPrimary}) => Text(
    text,
    style: TextStyle(
      fontSize: UIConstants.fontSizeMedium,
      fontWeight: FontWeight.w600,
      color: color,
    ),
  );

  // ── Shaping choices ─────────────────────────────────────────────────

  Widget _shapingCard(Shaping s) => _card(_shapingDecision(s));
  Widget _questionCard(Question q) => _card(_questionDecision(q));

  _Decision _shapingDecision(Shaping s) => switch (s) {
    ScopeChoice(:final definitionId, :final subject, :final field) => _Decision(
      subject: subject,
      fieldLabel: QuestionField.ofPin(field).heading,
      body:
          'Apply the new value to future occurrences only, or to all, past and future?',
      definitionId: definitionId,
      options: [
        for (final (value, label) in const [
          (MetadataScope.applyToFuture, 'Future'),
          (MetadataScope.applyToAll, AppStrings.all),
        ])
          _Option(
            label,
            chosen: _scopes[definitionId]![field] == value,
            choose: () => _answer(() => _scopes[definitionId]![field] = value),
          ),
      ],
    ),
    CountQuestion(:final definitionId, :final subject, :final choice) => _Decision(
      subject: subject,
      fieldLabel: 'Occurrence Count',
      body: choice.remaining == 0
          ? 'This series has already reached its ${AppStrings.plural(choice.count, 'occurrence')}. '
                'The new schedule starts ${AppStrings.plural(choice.count, 'new one')} from '
                '${AppDateUtils.formatShortDate(choice.boundary)}.'
          : 'The series ends after ${choice.count}; ${choice.consumed} '
                '${choice.consumed == 1 ? 'has' : 'have'} happened. Apply the new schedule '
                'to the remaining ${choice.remaining}, or start ${choice.count} new?',
      definitionId: definitionId,
      options: [
        for (final (value, label) in [
          if (choice.remaining > 0)
            (CountResolution.remaining, 'Remaining (${choice.remaining})'),
          (CountResolution.fresh, 'New (${choice.count})'),
        ])
          _Option(
            label,
            chosen: _counts[definitionId] == value,
            choose: () => _answer(() => _counts[definitionId] = value),
          ),
      ],
    ),
  };

  // ── Questions ───────────────────────────────────────────────────────

  _Decision _questionDecision(Question q) => switch (q) {
    ValueQuestion(
      :final subject,
      :final field,
      :final before,
      :final after,
      :final bothAllowed,
      :final deviceOrBackup,
      :final definitionId,
      :final day,
      :final from,
      :final until,
      :final beforeColour,
      :final afterColour,
    ) =>
      _Decision(
        subject: subject,
        fieldLabel: field.heading,
        body: switch (field) {
          _ when deviceOrBackup =>
            'The device and the backup differ here. Which applies?'
                '${bothAllowed ? ' Both keeps the device\'s and adds the backup\'s.' : ''}',
          QuestionField.existence =>
            'This change set deletes the item and also changes it.',
          QuestionField.action =>
            'These changes to the same occurrence contradict each other. Which applies?',
          QuestionField.move =>
            'This occurrence was moved by hand. Keep the move on its new occurrence, or erase it?',
          QuestionField.occurrences =>
            'These occurrences are shifted. Keep them as they are, or replace them with the new pattern?',
          _ =>
            'Two changes meet here. Which applies?'
                '${bothAllowed ? ' Both applies both from the later date.' : ''}',
        },
        definitionId: definitionId,
        day: day,
        deviceOrBackup: deviceOrBackup,
        from: from,
        until: until,
        options: [
          for (final (value, label, colour) in [
            (ValueAnswer.before, before, beforeColour),
            (ValueAnswer.after, after, afterColour),
            if (bothAllowed) (ValueAnswer.both, 'Both', null),
          ])
            _Option(
              label,
              colour: colour,
              chosen: _values[q.key] == value,
              choose: () => _answer(() => _values[q.key] = value),
            ),
        ],
      ),
    ExistenceQuestion(
      :final subject,
      :final shownDay,
      :final nextDay,
      :final previousDay,
      :final definitionId,
    ) =>
      _Decision(
        subject: subject,
        fieldLabel: 'Occurrence',
        body:
            'The new pattern no longer produces this occurrence, which has '
            'something recorded on it. Keep it as a member of the series, '
            'move what was recorded to the next or previous occurrence, or '
            'erase it.',
        definitionId: definitionId,
        day: shownDay,
        options: [
          for (final (value, label) in [
            (
              ExistenceAnswer.keep,
              'Keep (${AppDateUtils.formatShortDate(shownDay)})',
            ),
            if (nextDay != null)
              (
                ExistenceAnswer.next,
                'Next (${AppDateUtils.formatShortDate(nextDay)})',
              ),
            if (previousDay != null)
              (
                ExistenceAnswer.previous,
                'Previous (${AppDateUtils.formatShortDate(previousDay)})',
              ),
            (ExistenceAnswer.erase, 'Erase'),
          ])
            _Option(
              label,
              chosen: _existence[q.key] == value,
              choose: () => _answer(() => _existence[q.key] = value),
            ),
        ],
      ),
    CollisionQuestion(
      :final subject,
      :final moved,
      :final own,
      :final definitionId,
      :final day,
    ) =>
      _Decision(
        subject: subject,
        fieldLabel: 'Occurrence',
        body:
            'The occurrence of ${AppDateUtils.formatShortDate(moved.anchorDate)} '
            'was moved onto ${AppDateUtils.formatShortDate(own.placement.startDay)}, '
            'which the series also produces. Keep both, make it that day\'s '
            'occurrence, or move it back?',
        definitionId: definitionId,
        day: day,
        options: [
          for (final (value, label) in const [
            (CollisionAnswer.keepBoth, AppStrings.keepBoth),
            (CollisionAnswer.makeThatDays, 'Make it that day\'s'),
            (CollisionAnswer.moveBack, 'Move back'),
          ])
            _Option(
              label,
              chosen: _collisions[q.key] == value,
              choose: () => _answer(() => _collisions[q.key] = value),
            ),
        ],
      ),
  };

  // ── The decisions ────────────────────────────────────────────────────────

  /// The sheet's single decision: one card with its segmented choices,
  /// the two sides named where they are the device's and the backup's.
  Widget _card(_Decision d) => _choiceCard(
    title: [
      d.subject,
      if (d.day != null) AppDateUtils.formatShortDate(d.day!),
      d.fieldLabel,
      ?AppDateUtils.describeInterval(d.from, d.until),
    ].join(' · '),
    body: d.body,
    control: SegmentedButton<_Option>(
      segments: [
        for (final (i, o) in d.options.indexed)
          ButtonSegment(
            value: o,
            label: _OptionText(
              o,
              prefix: !d.deviceOrBackup || o.colour != null
                  ? null
                  : switch (i) {
                      0 => "Keep the device's",
                      1 => "Take the backup's",
                      _ => null,
                    },
            ),
          ),
      ],
      selected: {for (final o in d.options.where((o) => o.chosen)) o},
      emptySelectionAllowed: true,
      onSelectionChanged: (chosen) {
        if (chosen.isNotEmpty) {
          chosen.first.choose();
        }
      },
    ),
  );

  /// One card per item, then per day note, then per label. Under the
  /// column headers, the item's own rows form a block; each day's rows
  /// form a block under its date. A device-or-backup row is the field,
  /// the two values as equal cells, and a Both strip where the union is
  /// offered; any other decision is its question and its choices as equal
  /// cells, two to a line when there are four.
  List<Widget> _grouped(List<_Decision> all) {
    final groups = <String, List<_Decision>>{};
    for (final d in all) {
      final key = d.definitionId != null
          ? 'item:${d.definitionId}'
          : d.day != null
          ? 'note:${d.day}'
          : 'label:${d.subject}';
      (groups[key] ??= []).add(d);
    }
    final ordered = [
      for (final prefix in const ['item:', 'note:', 'label:'])
        for (final e in groups.entries)
          if (e.key.startsWith(prefix)) e.value,
    ];
    return [
      for (final rows in ordered)
        _GroupCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                rows.first.subject,
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeBody,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (rows.any((d) => d.deviceOrBackup))
                const _Block(line: false, children: [_ColumnHeads()]),
              if (rows.any((d) => d.day == null))
                _Block(
                  children: _divided(
                    gap: const EdgeInsets.only(top: UIConstants.spacingM),
                    [for (final d in rows.where((d) => d.day == null)) _row(d)],
                  ),
                ),
              for (final day in {
                for (final d in rows)
                  if (d.day != null) d.day!,
              }.toList()..sort()) ...[
                _DayHeading(day),
                _Block(
                  children: _divided(
                    gap: const EdgeInsets.only(top: UIConstants.spacingM),
                    [for (final d in rows.where((d) => d.day == day)) _row(d)],
                  ),
                ),
              ],
            ],
          ),
        ),
    ];
  }

  Widget _row(_Decision d) =>
      d.deviceOrBackup ? _SideBySideRow(d) : _ChoicesRow(d);

  Widget _choiceCard({
    required String title,
    required String body,
    required Widget control,
  }) => Card(
    margin: const EdgeInsets.only(bottom: UIConstants.spacingS),
    color: AppColors.cardBackground,
    child: Padding(
      padding: const EdgeInsets.all(UIConstants.spacingM),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: UIConstants.partGap),
          Text(
            body,
            style: const TextStyle(
              fontSize: UIConstants.fontSizeSmall,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: UIConstants.spacingS),
          control,
        ],
      ),
    ),
  );

  // ── Apply ───────────────────────────────────────────────────────────

  /// Confirms what the apply removes, counted under the answers: definitions
  /// go to the Trash, day notes are deleted. Only a range import removes.
  void _onApply() {
    final set = _vm.set;
    final trashed = set.deletes.where((d) => !_dropped(d)).length;
    final notes = set.noteDeletes.length;
    if (trashed == 0 && notes == 0) {
      Navigator.pop(context, _outcome);
      return;
    }
    final effects = [
      if (trashed > 0)
        'moves ${AppStrings.plural(trashed, 'item')} to the Trash',
      if (notes > 0) 'deletes ${AppStrings.plural(notes, 'day note')}',
    ].join(' and ');
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm'),
        content: Text('This import $effects.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text(AppStrings.cancel),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              Navigator.pop(context, _outcome);
            },
            child: const Text(AppStrings.apply),
          ),
        ],
      ),
    );
  }

  ReviewOutcome get _outcome =>
      ReviewOutcome(set: _vm.set, answers: _resolutions);
}

class _MessageRow extends StatelessWidget {
  const _MessageRow({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: UIConstants.spacingXS),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: UIConstants.iconSizeM, color: color),
        const SizedBox(width: UIConstants.spacingS),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: UIConstants.fontSizeCompact,
              color: color,
            ),
          ),
        ),
      ],
    ),
  );
}

/// A summary row that expands to show detail children when tapped.
class _ExpandableSummaryRow extends StatefulWidget {
  const _ExpandableSummaryRow({
    required this.icon,
    required this.text,
    required this.children,
    this.isDestructive = false,
  });

  final IconData icon;
  final String text;
  final List<Widget> children;
  final bool isDestructive;

  @override
  State<_ExpandableSummaryRow> createState() => _ExpandableSummaryRowState();
}

class _ExpandableSummaryRowState extends State<_ExpandableSummaryRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.isDestructive
        ? AppColors.error
        : AppColors.textPrimary;
    final iconColor = widget.isDestructive
        ? AppColors.error
        : AppColors.textSecondary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: widget.children.isEmpty
              ? null
              : () => setState(() => _expanded = !_expanded),
          borderRadius: BorderRadius.circular(UIConstants.radiusSmall),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: UIConstants.spacingXS,
            ),
            child: Row(
              children: [
                Icon(
                  widget.icon,
                  size: UIConstants.iconSizeL,
                  color: iconColor,
                ),
                const SizedBox(width: UIConstants.spacingS),
                Expanded(
                  child: Text(
                    widget.text,
                    style: TextStyle(
                      fontSize: UIConstants.fontSizeBody,
                      color: color,
                    ),
                  ),
                ),
                if (widget.children.isNotEmpty)
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: UIConstants.iconSizeL,
                    color: AppColors.textSecondary,
                  ),
              ],
            ),
          ),
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.only(bottom: UIConstants.spacingS),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(width: UIConstants.iconSizeL),
                const SizedBox(width: UIConstants.spacingS),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _items(widget.children),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow(this.text, {this.isDestructive = false});

  final String text;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: UIConstants.spacingXS),
    child: Text(
      text,
      style: TextStyle(
        fontSize: UIConstants.fontSizeSmall,
        color: isDestructive ? AppColors.errorSoft : AppColors.textSecondary,
      ),
    ),
  );
}

/// [parts] with a hand-drawn divider between one and the next, [gap]
/// above each divider.
List<Widget> _divided(List<Widget> parts, {required EdgeInsets gap}) => [
  for (final (i, part) in parts.indexed) ...[
    if (i > 0)
      Padding(
        padding: gap,
        child: const HandDrawnDivider(
          color: AppColors.borderSubtle,
          thickness: UIConstants.dividerThicknessThin,
        ),
      ),
    part,
  ],
];

/// The items under an expanded Summary row: each with the vertical line on its
/// left, a hand-drawn divider between them.
List<Widget> _items(List<Widget> items) => _divided([
  for (final item in items) _Block(children: [item]),
], gap: const EdgeInsets.symmetric(vertical: UIConstants.spacingXS));

/// An updated item in the Summary: its name, then its field rows (a range
/// import's); a restore's item is its name alone, its changes
/// being the decisions below.
class _SummaryItem extends StatelessWidget {
  const _SummaryItem({required this.title, required this.changes});

  final String title;
  final List<FieldChange> changes;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(bottom: UIConstants.spacingXS),
        child: Text(
          title,
          style: const TextStyle(
            fontSize: UIConstants.fontSizeCompact,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary,
          ),
        ),
      ),
      if (changes.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(left: UIConstants.spacingS),
          child: FieldChangeList(changes: changes),
        ),
    ],
  );
}

/// One decision as the page shows it: whose it is (the item, and the
/// day for an occurrence), the field, the question, the choices.
class _Decision {
  const _Decision({
    required this.subject,
    required this.fieldLabel,
    required this.body,
    required this.options,
    this.definitionId,
    this.day,
    this.deviceOrBackup = false,
    this.from,
    this.until,
  });

  final String subject;
  final String fieldLabel;
  final String body;

  /// For a device-or-backup row: the device's, the backup's, then Both
  /// where the union is offered. Any other decision: its choices in order.
  final List<_Option> options;
  final String? definitionId;
  final DateTime? day;
  final bool deviceOrBackup;

  /// The interval of days a dated row covers.
  final DateTime? from;
  final DateTime? until;

  _Option? get both =>
      deviceOrBackup && options.length == 3 ? options[2] : null;
}

/// One choice: its label (and colour, for a colour field), whether it is
/// the chosen one, and what choosing it does.
class _Option {
  const _Option(
    this.label, {
    required this.chosen,
    required this.choose,
    this.colour,
  });

  final String label;
  final bool chosen;
  final VoidCallback choose;
  final int? colour;
}

/// A choice's label, with its colour as a swatch for a colour field and
/// an optional leading phrase.
class _OptionText extends StatelessWidget {
  const _OptionText(this.option, {this.prefix});

  final _Option option;
  final String? prefix;

  @override
  Widget build(BuildContext context) {
    final text = [?prefix, option.label].where((t) => t.isNotEmpty).join(': ');
    final colour = option.colour;
    if (colour == null) {
      return Text(text);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (text.isNotEmpty) ...[
          Text(text),
          const SizedBox(width: UIConstants.spacingXS),
        ],
        Container(
          width: UIConstants.iconSizeM,
          height: UIConstants.iconSizeM,
          decoration: BoxDecoration(
            color: Color(colour),
            borderRadius: BorderRadius.circular(UIConstants.radiusSmall),
            border: Border.all(color: AppColors.borderSubtle),
          ),
        ),
      ],
    );
  }
}

/// The "Device" and "Backup" headers over the two value columns, laid out
/// as a row is (the field column, then the two cells), so they align by
/// the same structure.
class _ColumnHeads extends StatelessWidget {
  const _ColumnHeads();

  @override
  Widget build(BuildContext context) => const _RowShell(
    label: SizedBox.shrink(),
    cells: [_ColumnHead('Device'), _ColumnHead('Backup')],
  );
}

class _ColumnHead extends StatelessWidget {
  const _ColumnHead(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: UIConstants.decisionCellPadding,
    ),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: UIConstants.fontSizeSmall,
        fontWeight: FontWeight.w600,
        color: AppColors.textSecondary,
      ),
    ),
  );
}

/// The shape every side-by-side row and the column headers share: the
/// field column at the scaled label width, then the cells as equal
/// flexes with one gap between them, all stretched to one height.
class _RowShell extends StatelessWidget {
  const _RowShell({required this.label, required this.cells, this.below});

  final Widget label;
  final List<Widget> cells;

  /// Spans the cells' full width under them (the Both strip).
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final layout = ScaledLayout.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: layout.decisionLabelWidth, child: label),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, cell) in cells.indexed) ...[
                      if (i > 0) const SizedBox(width: UIConstants.partGap),
                      Expanded(child: cell),
                    ],
                  ],
                ),
              ),
              if (below != null)
                Padding(
                  padding: const EdgeInsets.only(top: UIConstants.partGap),
                  child: below,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A device-or-backup row: the field, the two values as cells, the Both
/// strip where offered.
class _SideBySideRow extends StatelessWidget {
  const _SideBySideRow(this.decision);

  final _Decision decision;

  @override
  Widget build(BuildContext context) {
    final d = decision;
    final both = d.both;
    return Padding(
      padding: const EdgeInsets.only(top: UIConstants.spacingS),
      child: _RowShell(
        label: _FieldLabel(d.fieldLabel),
        cells: [
          _Cell(d.options[0], interval: (d.from, d.until)),
          _Cell(d.options[1]),
        ],
        below: both == null ? null : _Cell(both, slim: true),
      ),
    );
  }
}

/// Any other decision: the field, its question, then its choices as equal
/// cells, two to a line when there are four.
class _ChoicesRow extends StatelessWidget {
  const _ChoicesRow(this.decision);

  final _Decision decision;

  @override
  Widget build(BuildContext context) {
    final d = decision;
    final lines = d.options.length == 4
        ? [d.options.sublist(0, 2), d.options.sublist(2)]
        : [d.options];
    return Padding(
      padding: const EdgeInsets.only(top: UIConstants.spacingS),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FieldLabel(d.fieldLabel),
          const SizedBox(height: UIConstants.partGap),
          Text(
            d.body,
            style: const TextStyle(
              fontSize: UIConstants.fontSizeSmall,
              color: AppColors.textSecondary,
            ),
          ),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: UIConstants.partGap),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, option) in line.indexed) ...[
                      if (i > 0) const SizedBox(width: UIConstants.partGap),
                      Expanded(child: _Cell(option)),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: UIConstants.decisionCellPadding,
      right: UIConstants.partGap,
    ),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: UIConstants.fontSizeSmall,
        fontWeight: FontWeight.w600,
        color: AppColors.textSecondary,
      ),
    ),
  );
}

/// One choice as a tappable cell: the value (a swatch for a colour), the
/// interval it covers on its own dimmer line, filled soft blue when
/// chosen. A [slim] cell is the Both strip.
class _Cell extends StatelessWidget {
  const _Cell(this.option, {this.interval, this.slim = false});

  final _Option option;
  final (DateTime?, DateTime?)? interval;
  final bool slim;

  @override
  Widget build(BuildContext context) {
    final layout = ScaledLayout.of(context);
    final chosen = option.chosen;
    final (from, until) = interval ?? (null, null);
    final qualifier = AppDateUtils.describeInterval(from, until);
    return InkWell(
      onTap: option.choose,
      borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
      child: Container(
        constraints: BoxConstraints(
          minHeight: slim
              ? layout.decisionStripMinHeight
              : layout.decisionCellMinHeight,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: UIConstants.decisionCellPadding,
          vertical: slim ? UIConstants.spacingXS : UIConstants.spacingS,
        ),
        decoration: BoxDecoration(
          color: chosen
              ? AppColors.seriesPrimary.withValues(
                  alpha: UIConstants.opacityLight,
                )
              : AppColors.cardBackground,
          border: Border.all(
            color: chosen ? AppColors.seriesPrimary : AppColors.borderSubtle,
            width: chosen
                ? UIConstants.decisionCellBorderWidthChosen
                : UIConstants.decisionCellBorderWidth,
          ),
          borderRadius: BorderRadius.circular(UIConstants.radiusMedium),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: slim
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: UIConstants.fontSizeCompact,
                fontWeight: chosen ? FontWeight.w600 : FontWeight.w400,
                color: AppColors.textPrimary,
              ),
              child: _OptionText(option),
            ),
            if (qualifier != null)
              Text(
                qualifier,
                style: const TextStyle(
                  fontSize: UIConstants.fontSizeBadge,
                  color: AppColors.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A block of rows that belong together (the definition's own, or one date's),
/// indented behind a line down its left; the column headers take the same
/// indent without the line.
class _Block extends StatelessWidget {
  const _Block({required this.children, this.line = true});

  final List<Widget> children;
  final bool line;

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: UIConstants.decisionGutterWidth,
          margin: const EdgeInsets.only(
            top: UIConstants.spacingS,
            bottom: UIConstants.spacingXS,
          ),
          decoration: BoxDecoration(
            color: line ? AppColors.borderSubtle : Colors.transparent,
            borderRadius: BorderRadius.circular(
              UIConstants.decisionGutterWidth / 2,
            ),
          ),
        ),
        const SizedBox(width: UIConstants.spacingM),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    ),
  );
}

/// A day's heading inside an item's card.
class _DayHeading extends StatelessWidget {
  const _DayHeading(this.day);

  final DateTime day;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      top: UIConstants.spacingS,
      bottom: UIConstants.spacingXS,
    ),
    child: Text(
      AppDateUtils.formatShortDate(day),
      style: const TextStyle(
        fontSize: UIConstants.fontSizeSmall,
        fontWeight: FontWeight.w600,
        color: AppColors.textSecondary,
      ),
    ),
  );
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: UIConstants.spacingS),
    color: AppColors.cardBackground,
    child: Padding(
      padding: const EdgeInsets.all(UIConstants.spacingM),
      child: child,
    ),
  );
}
