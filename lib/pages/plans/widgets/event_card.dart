import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/constants/app_strings.dart';
import '../../../core/constants/app_typography.dart';
import '../../../core/constants/ui_constants.dart';
import '../../../data/models/event_definition.dart';
import '../../../data/models/occurrence.dart';
import '../../../data/repositories/docket_repository.dart';
import '../../../domain/occurrence/in_force.dart';
import '../../../shared/utils/date_utils.dart';
import '../../../shared/utils/editor_text.dart';
import '../../../shared/widgets/card_badge.dart';
import '../../../shared/widgets/label_chip.dart';

/// Card for displaying an event definition in the List view.
///
/// Uses [HandDrawnContainer] for consistent styling with [TaskCard]. Tap to
/// edit, long-press to delete with confirmation. A one-off whose occurrence is
/// cancelled has its title greyed and struck through and its colour the
/// cancelled grey.
class EventCard extends StatelessWidget {
  const EventCard({
    required this.event,
    required this.repository,
    required this.onTap,
    required this.onDelete,
    required this.today,
    this.occurrence,
    this.convertedTo,
    super.key,
  });

  final EventDefinition event;

  /// The one-off's occurrence the list loaded; null for a series or an
  /// archived card.
  final EventOccurrence? occurrence;
  final DocketRepository repository;

  /// The date of the one-off this archived series was converted into, when one
  /// references it.
  final DateTime? convertedTo;

  /// The day the card shows the event as of (the controller's clock).
  final DateTime today;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    // The card shows the event as it stands today.
    final now = InForce.on(event, today);
    final label = now.labelId != null
        ? repository.getLabel(now.labelId!)
        : null;
    final isCancelled = occurrence?.isCancelled ?? false;
    final color = AppColors.eventColor(label?.color, isCancelled: isCancelled);

    return GestureDetector(
      onTap: onTap,
      onLongPress: onDelete,
      child: HandDrawnContainer(
        strokeColor: isCancelled || label != null
            ? color
            : AppColors.borderSubtle,
        backgroundColor: AppColors.cardBackground,
        strokeWidth: UIConstants.cardStrokeWidth,
        irregularity: UIConstants.cardIrregularity,
        seed: event.id.hashCode,
        padding: const EdgeInsets.all(UIConstants.spacingM),
        child: Row(
          children: [
            // Colour bar.
            Container(
              width: UIConstants.eventCardBarWidth,
              height: UIConstants.eventCardBarHeight,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(UIConstants.radiusTiny),
              ),
            ),
            const SizedBox(width: UIConstants.spacingSM),
            // Content.
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          now.title,
                          style: AppTypography.title(
                            fontSize: UIConstants.fontSizeBody,
                            fontWeight: FontWeight.w600,
                            struck: isCancelled,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (event.recurring?.isPausedOn(today) ?? false)
                        const CardBadge(
                          text: AppStrings.paused,
                          color: AppColors.skipped,
                        ),
                      if (convertedTo case final date?)
                        CardBadge(
                          text:
                              '${AppStrings.convertedToOneOffPrefix} (${AppDateUtils.formatShortDate(date)})',
                          color: AppColors.textSecondary,
                        )
                      else if (event.isArchived)
                        const CardBadge(
                          text: AppStrings.archived,
                          color: AppColors.textSecondary,
                        ),
                    ],
                  ),
                  if (now.description case final description?
                      when description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(
                        top: UIConstants.spacingXXS,
                      ),
                      child: Text(
                        description,
                        style: const TextStyle(
                          fontSize: UIConstants.fontSizeSmall,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  const SizedBox(height: UIConstants.spacingXS),
                  // Date / recurrence info.
                  Row(
                    children: [
                      Icon(
                        event.isRecurring ? Icons.repeat : Icons.event,
                        size: UIConstants.iconSizeXS,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: UIConstants.spacingXS),
                      Expanded(
                        child: Text(
                          _dateInfo(now),
                          style: const TextStyle(
                            fontSize: UIConstants.fontSizeXS,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (label != null) ...[
              const SizedBox(width: UIConstants.spacingS),
              LabelChip(name: label.name, color: label.color),
            ],
          ],
        ),
      ),
    );
  }

  String _dateInfo(InForce now) {
    final parts = <String>[];

    final d = event.oneOff?.date ?? event.recurring!.startDate;
    parts.add(AppDateUtils.formatShortDate(d));
    parts.add(EditorText.describeTiming(now.timing));
    if (now.recurrence case final recurrence?) {
      parts.add(recurrence.displayText);
    }

    return parts.join(' · ');
  }
}
