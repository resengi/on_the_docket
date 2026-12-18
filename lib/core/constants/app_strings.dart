/// The wording the app shows in more than one place: one name per phrase, so a
/// control and the review of a change to it say the same thing. Wording shown
/// in one place stays where it is shown.
abstract final class AppStrings {
  // ── Actions ───────────────────────────────────────────────────────────────
  static const String cancel = 'Cancel';
  static const String save = 'Save';
  static const String saveChanges = 'Save Changes';
  static const String undo = 'Undo';
  static const String delete = 'Delete';
  static const String back = 'Back';
  static const String done = 'Done';
  static const String add = 'Add';
  static const String apply = 'Apply';
  static const String reset = 'Reset';
  static const String keepBoth = 'Keep both';
  static const String empty = 'Empty';
  static const String addEvent = 'Add Event';
  static const String addTask = 'Add Task';
  static const String addReminder = 'Add Reminder';
  static const String cancelOccurrence = 'Cancel occurrence';
  static const String deleteTaskDefinition = 'Delete Task Definition';
  static const String deleteEventDefinition = 'Delete Event Definition';
  static const String addFilter = 'Add filter';
  static const String addNote = 'Add note';
  static const String editNote = 'Edit note';
  static const String copyToAnotherDay = 'Copy to Another Day';

  // ── Hints ─────────────────────────────────────────────────────────────────
  static const String addNoteHint = 'Add a note...';

  // ── Dates ─────────────────────────────────────────────────────────────────
  static const String today = 'Today';

  // ── Fields ────────────────────────────────────────────────────────────────
  static const String title = 'Title';
  static const String description = 'Description';
  static const String location = 'Location';
  static const String label = 'Label';
  static const String labelName = 'Label name';
  static const String labelId = 'Label ID';
  static const String checklist = 'Checklist';
  static const String reminders = 'Reminders';
  static const String reminder = 'Reminder';
  static const String note = 'Note';
  static const String status = 'Status';
  static const String completedOn = 'Completed On';
  static const String value = 'Value';
  static const String repeats = 'Repeats';
  static const String patternFrom = 'Pattern from';
  static const String starts = 'Starts';
  static const String ends = 'Ends';
  static const String duration = 'Duration';
  static const String endsOnAnotherDay = 'Ends on another day…';
  static const String due = 'Due';
  static const String date = 'Date';
  static const String startDate = 'Start Date';
  static const String allDay = 'All Day';
  static const String sameTimeAcrossZones = 'Same time across all time zones';
  static const String hideCompletedDaysFromCalendar =
      'Hide completed days from the calendar';
  static const String hideFromAnalytics = 'Hide from analytics';
  static const String daysBeforeAt = 'Days before at…';
  static const String widgetTitle = 'Widget title';

  // ── Values ────────────────────────────────────────────────────────────────
  static const String yes = 'Yes';
  static const String no = 'No';
  static const String none = 'None';
  static const String all = 'All';
  static const String recurring = 'Recurring';
  static const String oneOff = 'One-off';

  // ── Statuses ──────────────────────────────────────────────────────────────
  static const String archived = 'Archived';

  /// A cancelled occurrence takes no fact; shown at the surfaces, by the
  /// import and by the restore.
  static const String reinstateToChange =
      'Reinstate the occurrence to change it.';

  // Conversion: shown on both the task and the event surfaces.
  static const String convertToOneOff = 'Convert to a one-off';
  static const String makeItRepeat = 'Make it repeat';
  static const String convertedToOneOffPrefix = 'Converted to One-off';
  static const String paused = 'Paused';
  static const String skipped = 'Skipped';
  static const String completed = 'Completed';
  static const String cancelled = 'Cancelled';

  /// The verbs of the occurrence actions, as the buttons and the review's
  /// rows say them.
  static const String complete = 'Complete';
  static const String skip = 'Skip';
  static const String reinstate = 'Reinstate';

  // ── Sections ──────────────────────────────────────────────────────────────
  static const String tasks = 'Tasks';
  static const String events = 'Events';
  static const String analytics = 'Analytics';
  static const String settings = 'Settings';
  static const String preview = 'Preview';
  static const String trash = 'Trash';
  static const String overdueTasks = 'Overdue Tasks';
  static const String resetAllData = 'Reset All Data';
  static const String importData = 'Import Data';
  static const String taskStreaks = 'Task streaks';
  static const String privacyAndSecurity = 'Privacy & Security';
  static const String oldPlanners = 'Old Planners';

  // ── Messages ──────────────────────────────────────────────────────────────
  static const String noPreviewAvailable = 'No preview available.';
  static const String noMatchingItems = 'No matching items';

  /// [n] and [noun], the noun plural unless [n] is one either way: "1 day",
  /// "-1 day", "0 items", "3 items".
  static String plural(int n, String noun) =>
      '$n $noun${n.abs() == 1 ? '' : 's'}';

  // The task sections of the Plans list and the day popup.
  static const String recurringTasks = 'Recurring Tasks';
  static const String oneOffTasks = 'One-Off Tasks';

  /// A replacement of the recovery key that failed, or could not start.
  static const String keyNotReplaced =
      'Your recovery key could not be replaced. Nothing was changed.';

  // ── Notifications ─────────────────────────────────────────────────────────

  /// What a notification says in place of its details while Hide Details
  /// in Notifications is on, and what the setting says it shows.
  static const String hiddenReminderTitle = 'Upcoming Reminder';
  static const String hiddenNotificationBody = 'Tap to view details';
}
