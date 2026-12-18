import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_strings.dart';
import '../../core/constants/ui_constants.dart';

/// The editors' archive controls: the Archived switch and, while it is on, the
/// line explaining what archiving does and the two checkboxes governing the
/// completed days — the only days an archived item shows or counts — both on by
/// default, set in the same save that archives and changeable while archived.
/// The archive day is the day of the save that archived.
class ArchiveSwitches extends StatelessWidget {
  const ArchiveSwitches({
    required this.archive,
    required this.hideFromCalendar,
    required this.hideFromAnalytics,
    required this.onChanged,
    this.lockedMessage,
    super.key,
  });

  final bool archive;
  final bool hideFromCalendar;
  final bool hideFromAnalytics;

  /// When set, the Archived switch does not move and a tap shows this
  /// message instead (a series a one-off was made from is brought back by
  /// making the one-off repeat).
  final String? lockedMessage;

  final void Function(
    bool archive,
    bool hideFromCalendar,
    bool hideFromAnalytics,
  )
  onChanged;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SwitchListTile(
        title: const Text(AppStrings.archived),
        subtitle: archive
            ? const Text(
                'Only completed days can stay, greyed and read-only; no reminder fires and nothing is overdue; the rest is kept hidden.',
                style: TextStyle(fontSize: UIConstants.fontSizeSmall),
              )
            : null,
        value: archive,
        onChanged: (v) => switch (lockedMessage) {
          final message? => ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(message))),
          null => onChanged(v, hideFromCalendar, hideFromAnalytics),
        },
        contentPadding: EdgeInsets.zero,
      ),
      if (archive) ...[
        CheckboxListTile(
          title: const Text(
            AppStrings.hideCompletedDaysFromCalendar,
            style: TextStyle(fontSize: UIConstants.fontSizeBody),
          ),
          subtitle: const Text(
            'Off: they stay, greyed and read-only',
            style: TextStyle(fontSize: UIConstants.fontSizeSmall),
          ),
          value: hideFromCalendar,
          onChanged: (v) => onChanged(archive, v ?? true, hideFromAnalytics),
          contentPadding: const EdgeInsets.only(left: UIConstants.spacingL),
          controlAffinity: ListTileControlAffinity.leading,
          dense: true,
        ),
        CheckboxListTile(
          title: const Text(
            AppStrings.hideFromAnalytics,
            style: TextStyle(fontSize: UIConstants.fontSizeBody),
          ),
          subtitle: const Text(
            'Off: counted, never in a live streak',
            style: TextStyle(fontSize: UIConstants.fontSizeSmall),
          ),
          value: hideFromAnalytics,
          onChanged: (v) => onChanged(archive, hideFromCalendar, v ?? true),
          contentPadding: const EdgeInsets.only(left: UIConstants.spacingL),
          controlAffinity: ListTileControlAffinity.leading,
          dense: true,
        ),
      ],
    ],
  );
}
