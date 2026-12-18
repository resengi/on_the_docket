/// Schema documentation text for the formatted export feature. Describes
/// the JSON the app produces and accepts, key by key. Every collection of
/// the occurrence data domain is exported, importable, and documented
/// here; device and UI preferences are outside it.
const String schemaDocsText =
    r'''# On the Docket — Export/Import Schema Documentation

## Overview

On the Docket has two export shapes and two import shapes.

- A **range export** describes a date range as the app resolves it: every occurrence that lands in the range, fully resolved, plus the raw definitions and records behind them so an edit can be expressed precisely. Send it to an assistant for planning; send back a **range import** payload of actions.
- A **full backup** is the raw database: every table's rows exactly as stored. Restore it with a **full import**. It carries no actions, scopes, or merge concepts — it is state, not edits.

Every On the Docket JSON document — exported or authored — begins with the same envelope:

```
{ "app": "docket", "version": "1.0", "kind": "backup" | "rangeExport" | "rangeImport", ... }
```

`app` guards against importing another app's JSON; `kind` says which shape follows and is how the app routes an import. A document without the envelope is rejected as unrecognized.

All dates are `yyyy-mm-dd`. All timestamps are ISO 8601.

## Definitions and schedules

A **definition** is a task or an event: its fields, its `timing`, and one `schedule`.

Fields, both kinds: `id` (stable; an update or delete names it), `title`, `description`, `labelId` (a label's id, never its name or color), `timing`, `reminders`, `archive`. Events add `location`; tasks add `checklist` (template items `{id, text, sortOrder}` with stable ids).

`schedule` is one of:

- `{"type": "recurring", "startDate", "recurrence", "rules", "pausedRanges"}` — a recurrence counted from `startDate`, modified forward by `rules`, with `pausedRanges` as generation gaps.
- `{"type": "oneOff", "date", "convertedFromId"}` — a single day. `convertedFromId` names the archived series this one-off was made from (null for a one-off created as one); that series is archived with both switches off and its completed days are its only days.

### timing
- `{"mode": "allDay", "spanDays": N}` — N = 0 is a single day.
- `{"mode": "timed", "startMinutes": M, "durationMinutes": D, "zone": Z}` — M in 0–1439 of the day's clock, D ≥ 0 (0 is a point in time: a task's due time) and may exceed 1440. Z is an IANA zone name such as `America/New_York`; with no `zone` the clock floats, read in whatever zone the device is in. The end is exclusive: M + D = 1440 ends at the midnight that closes the day. Each occurrence's instant is derived from the clock and the zone and shown in the device's zone.

### recurrence
`{"pattern": {...}, "end": {...}, "includeStartDate": false}`. On a series' own `recurrence`, `includeStartDate: true` makes the start date occurrence one even when the pattern misses it; the start date is where generation begins and where the cadence counts from. On a `recurrence` rule value and on an edit's `recurrence` value it must be `false` (the key is required): the edit's own `includeStartDate` field states it.

Patterns (`kind`): `daily {interval}`, `weekly {interval, weekdays[1-7]}`, `monthlyByDay {interval, day, missingDay}`, `monthlyByWeekday {interval, weekday, position}`, `yearly {interval, month, day, missingDay}`. `missingDay` (required) is `useLastDay` or `skip`, for months lacking the day; `position` is `first`, `second`, `third`, `fourth` or `last`.

Ends (`kind`): `never`, `onDate {date: {year, month, day}}`, `afterCount {count}`. A count is counted on its own schedule window from that window's start.

### rules — the forward-only chain
A recurring definition's history is never rewritten. A "this and future" change appends a **rule** governing a date window: `{id, startDate, endDate, field, value}`; `endDate` null means open, and a date means only that the next window begins the day after it — a series' end is always in a recurrence value, never in an `endDate`. Fields and value types:

- `recurrence` (a recurrence object; the pattern counts from the window's `startDate`, its cadence origin)
- `shiftDays`, `shiftMinutes` (integers; cumulative start movement)
- `timing` (a timing object; establishes the mode)
- `timedDurationMinutes` (an integer, at least 1), `allDaySpanDays` (an integer, at least 0) — mode-specific length
- `title` (string), `description`, `labelId`, `location` (string or null — null is an explicit clear), `checklist` (item array)
- `keptOccurrence` (value null; a one-day window, `startDate` = `endDate`): the day stays a member of the series although the pattern in force no longer produces it — written when a pattern change drops a day something was recorded on and the user answers *keep*.

At most one rule per field per day. A pattern or shift rule may start on any day on or after `startDate`; a dated change over a later dated change of the same field asks *keep* / *replace* (shifts and checklists also *both*); a pattern change over a later shift asks whether the shifted occurrences are kept as they are or replaced, and once replaced whether the shift is kept on the new pattern or erased — nothing stacks silently.

### pausedRanges
`[{start, end (null = open-ended)}]`. Calendar days; an occurrence shown on a paused day is hidden unless it was completed. Ranges are kept exactly as entered, any number of them.

### definition-level
`reminders` (`[{type: relative, minutesBefore}]`, `[{type: dayOf, timeOfDayMinutes, daysBefore?, zone?}]`, `[{type: absolute, date, timeOfDayMinutes, zone?}]` — every clock is a clock in an IANA zone, like a timing; with no `zone` it floats), `archive` (`null`, or `{archivedOn, hideFromCalendar, hideFromAnalytics}`: while archived, the completed days are the only days, whenever they fall — on the calendar greyed and read-only unless `hideFromCalendar`, counted unless `hideFromAnalytics`; every other day is hidden and remembered, no reminder fires and nothing is overdue; the app writes `archivedOn` as the day it archived, a document states it), `createdAt`, `updatedAt`.

## Occurrence records

A row exists only when it carries something. Identity is `(definitionId, anchorDate)`. A one-off holds a record on its own day only, with empty `intents`: a one-off is changed on the definition itself.

`{id, definitionId, anchorDate, isCancelled, origin, intents, createdAt}`; task rows add `facts`.

- `origin`: `recurring` or `oneOff` — how the occurrence came to exist; never changed by a later type conversion.
- `intents` — what the user expressed about this anchor alone: `{timingPin?, dayDelta?, minuteDelta?, timedDurationMinutes?, allDaySpanDays?, pins?: {field: value}}` (a zero delta and empty pins are omitted). A pin key present with a null value clears the field; an absent key leaves it alone. `pins.reminders` is the occurrence's whole reminder list (any kind), replacing the definition's relative and day-of reminders for this anchor; it is never a dated rule and is kept when the definition's reminders change.
- `facts` (tasks): `{status: pending|completed|skipped, completedOn (a calendar day for a date-only task; a UTC instant for a timed one; either shape is read, so a task switched between the two keeps its completions), note, checklistState: [{itemId, status}], occurrenceChecklistItems: [{id, text, sortOrder, status}]}`; a checklist item's `status` is `pending`, `completed` or `skipped`, and a template item's state may also be `deletedForOccurrence`. A completed occurrence always carries `completedOn`: the day it was marked done, which analytics count completions on; the occurrence stays on its own day.
- `isCancelled`: rendered struck through, non-viable, restorable. Only a pending occurrence can be cancelled.

## Full backup (kind: "backup")

```
{
  "app": "docket", "version": "1.0", "kind": "backup", "exportedAt": "...",
  "labels": [...], "tasks": [...], "events": [...],
  "taskOccurrences": [...], "eventOccurrences": [...],
  "dayNotes": [{id, date, content, timestamp}],
  "trash": [{id, itemId, kind: task|event, title, deletedAt, payload}]
}
```

Restoring compares the backup to the device row by row, by identity. Rows only in the backup are added; rows only on the device are left alone (a restore never deletes); identical rows need nothing; rows that differ are shown in the preview with their differences, and the user chooses the device's or the backup's value per differing field, dated interval and fact — *both* for reminders, checklists and day notes — or fills every choice one way with the two buttons. A Trash row that differs is reported and left as it is, not chosen; a one-off whose origin series differs, or a row whose schedule kind differs, is skipped with the reason, and so are its records. Rows that cannot be restored — an owner of the wrong kind, an id used by both a task and an event, a duplicate identity, an edit the kind cannot hold, a one-off's record on another day or with `intents` — are shown as problems and skipped. A Trash row's definitions and records are held to the same rules, each record being of the definition it is stored with; a row that breaks one is skipped whole. A label a Trash row names that is not stored is not a problem: it is cleared when the item leaves the Trash. The approved set is written as one transaction or not at all.

## Range export (kind: "rangeExport")

```
{
  "app": "docket", "version": "1.0", "kind": "rangeExport", "exportedAt": "...",
  "range": {"start": "...", "end": "..."},
  "occurrences": [...],
  "labels": [...], "tasks": [...], "events": [...],
  "taskOccurrences": [...], "eventOccurrences": [...],
  "dayNotes": [...]
}
```

Each **occurrence** is fully resolved:

```
{
  "identity": {"definitionId": "...", "anchorDate": "..."},
  "type": "task" | "event",
  "title", "description", "labelId",
  "startDay", "endDay", "timing",
  "visibility": "live" | "cancelled",
  "origin": "recurring" | "oneOff",
  "existenceSource": "schedule" | "fact",
  events: "location";
  tasks: "status", "completedOn", "note", "checklist": [{id, text, status}], "templateItemCount"
}
```

`anchorDate` is the identity to address the occurrence with in an import; `startDay` is where it currently lands (they differ when it has been moved). The raw `tasks`/`events` are the involved definitions in full; the record collections are the rows behind the listed occurrences.

## Range import (kind: "rangeImport") — actions

Never rebuild a recurring item as a new one to change it; act on the existing id. Never modify anything outside the actions you send.

**How the app treats your list.** Every action is shown in a preview before anything is written. Where two actions meet on one item, the preview asks the user rather than guessing: two updates to one item are merged (different fields combine; the same field set differently is a choice between the two values, each shown with the scope or count answer its own update stated); a delete plus any other change to one item asks *delete* or *keep and apply*; two contradictory actions on one occurrence (cancel and complete, reset and anything, two edits pinning one field differently) asks which; an occurrence action on an item whose definition also changes is checked against the item as it will be. A change is also compared with what is recorded: an occurrence the new pattern no longer produces, with something recorded on it, asks *keep* (the day stays a member of the series) / *next* or *previous* (what was recorded moves onto the new pattern's occurrence after or before the day it is shown on; where that occurrence already has its own record, each differing field asks which; an occurrence moved by hand then asks whether the move is kept relative to its new occurrence or erased) / *erase*; a pinned value the new series value differs from asks which, on the same screen; an occurrence moved by hand onto a day the series also produces asks *keep both* / *make it that day's* / *move back*. An action applies exactly as written or is skipped with its reason; nothing it states is dropped, reduced or substituted, save that a key no verb reads is not read (an unknown key, or an `edit` key on another verb). A field the item cannot take (`location` on a task, `checklist` on an event, an end time or a length on a task), a value that does not fit (an unknown `scope`, a pin to an unknown label, a move that puts the day where its series hides it (past its end or inside a pause), a malformed date, an unknown `countResolution` or one without a `recurrence` change), a fact field (`note`, `completedOn`, `checklistState`, `occurrenceChecklistItems`) on an occurrence action that does not use it, a second identical occurrence action, a second `delete` or a second `create` of one id, and an action that cannot apply at all (an occurrence that does not exist) each skip the whole action. Skipped actions are listed as skipped, with the reason. The approved set is applied as one transaction, in the order labels → creates → updates → deletes → occurrence actions → notes; if any approved action cannot be applied, nothing is applied and the reason is shown.

```
{
  "app": "docket", "version": "1.0", "kind": "rangeImport",
  "labels": [{id, name, colorValue, sortOrder, createdAt}],   // created if the id is new; a blank `name` skips the label
  "tasks": [...], "events": [...],
  "occurrences": [...],
  "dayNotes": [...]
}
```

### Definition actions (`tasks` / `events`)

`{"action": "create" | "update" | "delete", ...}` — `action` absent reads as `create`.

**create** — a new definition. Every field below is an object `{"value": ...}` (so `"title": {"value": "Call"}`); the `from`/`until` keys of the object are for `update` only (a create stating them is skipped). Fields: `title` (required), `description`, `labelId`, `reminders`; a `recurrence` makes it recurring, from `startDate` (default today), with `pausedRanges` and `includeStartDate` (a boolean, default false: the start date is occurrence one even when the pattern misses it); without one, `date` (required) makes it a one-off; either: `timing` (default all-day); events: `location`; tasks: `checklist` (items as `{text}`, strings, or template items `{id, text, sortOrder}`). A create takes no `archive` (archive the item by an update in a later import), no `date` beside a `recurrence`, and no `startDate`, `includeStartDate` or `pausedRanges` without one; a create stating them is skipped. An update of the new id in the same document folds into its create, judged against what is folded so far; one the new item cannot take is skipped alone, with its reason.

**update** — `id` plus any subset of the same fields, each an object `{"value": ..., "from"?: date, "until"?: date}`; omitted fields keep their effective value today. Semantics match the editor exactly:
- On a recurring definition, schedule mechanics apply forward: `recurrence`, `timing` and `checklist` from today; history is never rewritten. `startDate` moves the day the base cadence counts from: rules keep their dates; before the new start a completed day stays as a kept day and a pending or skipped one is erased, with no question; from the new start on, a recorded day the re-counted cadence no longer produces asks *keep* / *next* / *previous* / *erase* as a pattern change does. `includeStartDate` is the series' base rule's flag, never dated.
- A field that keeps a dated history (`title`, `description`, `labelId`, `location`, `checklist`, `timing`, `recurrence`) may state a window: `from` (a date on or after `startDate`; default today, or `startDate` while the series has not started) and `until` (default open). The value then applies over exactly that window — past days included — and rules outside it stay as they are, the piece of a rule the window cuts resuming after it with its own value (a recurrence on the first day its own pattern produces after the window; any other field the day after); a window with `until` raises no overlap question, while an open-ended `recurrence` change over a later dated pattern change asks *keep* / *replace* as the editor does. A scope stated for a windowed field, or `from`/`until` on any other field, skips the action.
- The other dated histories a series keeps take a window too, and nothing without one: `shiftDays` and `shiftMinutes` (a whole number, 0 for none), `timedDurationMinutes`, `allDaySpanDays` (a whole number), `kept` (true or false: whether each day of the window is kept as a member of the series), `paused` (true or false over the window).
- Metadata (`title`, `description`, `labelId`, `location`) applies forward by default. Add `"scopes": {"title": "all"}` (per field, `future` or `all`) to rewrite history for that field; without a scope the preview asks and defaults to future. A `scopes` entry naming a field that is not metadata, or one this update does not change, skips the update.
- Changing the pattern of a count-limited series asks how the count applies: `"countResolution": "remaining"` (apply the new schedule to what is left of the count) or `"fresh"` (start the count over from today). Without it the preview asks.
- A `recurrence` on a one-off makes it recurring in place, from `startDate` if given, else its own day; a past day backfills to today as overdue. A recurring definition is not made one-off by an update: converting is an action on an occurrence in the app, and a document that wants the result states the archived series and the one-off that references it.
- Input the item cannot take skips the action, each field named in the reason: `location` on a task, `checklist` on an event, an end time, `timedDurationMinutes` or `allDaySpanDays` on a task, `date` on a recurring item or on a one-off made recurring (its day is the start), `startDate`, `includeStartDate` or `pausedRanges` on a one-off that states no `recurrence`, and a window on a one-off's field.
- A record on a day the new pattern no longer produces asks *keep* / *next* / *previous* / *erase* in the preview (see above); a day the series ended before, or a paused day, is hidden and remembered without a question.

**delete** — `id`. Moves the definition and its records to the Trash, where it can be restored from Settings.

### Occurrence actions (`occurrences`)

`{"definitionId": "...", "anchorDate": "..."}` addresses an occurrence. Plus `"action"`; a cancelled occurrence takes no fact until it is reinstated (a `reinstate` earlier in the same document counts, and a fact after a `cancel` is refused):

- `complete` (tasks; optional `note` — stated null or blank it clears the note, absent it keeps it — `completedOn` — a calendar day or a UTC instant, either read whatever the task's timing is; absent, the completion is stamped now, a day for a date-only task and an instant for a timed one — and `checklistState`), `skip` (tasks; optional `note`, read the same way), `uncomplete` (tasks)
- `setNote` (tasks; `note` or null to clear)
- `setChecklist` (tasks; `checklistState`: `[{itemId, status}]` and/or `occurrenceChecklistItems`: `[{id, text, sortOrder, status}]`, each replacing that part as given)
- `cancel` (pending only), `reinstate`
- `reset` (back to the definition's values: clears status, note, checklist state, edits, and cancellation)
- `edit` — intents relative to the occurrence as it currently lands: `moveDays`, `moveMinutes`, `timing` (mode change), `durationMinutes`, `spanDays` (on a task these, a `timing` with an end and a `location` pin each skip the edit), `pins` (`{title, description, labelId, location | checklist, reminders}`; null clears `description`, `labelId` and `location`, while `title`, `checklist` and `reminders` take a value; `reminders` is a whole list, `[]` for none). Add `"scope": "thisAndFuture"` to apply from this anchor forward on the series (`pins.reminders` is refused there: it applies to one occurrence; `update.reminders` changes every occurrence) (a rule from this anchor; over a later dated change of the same field the preview asks *keep* / *replace* / *both*). A move onto a day the series also produces keeps both: the document states the move's outcome.

### Day note actions (`dayNotes`)

`{"action": "create", "date", "content"}` (`action` absent reads as `create`; `content` must not be blank) or `{"action": "delete", "id"}`.
''';
