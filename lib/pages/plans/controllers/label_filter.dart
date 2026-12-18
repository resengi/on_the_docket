/// Which of the Plans tab's label chips are on: one chip per label, and "No
/// label" for the rows that show none. A row is listed when the chip for the
/// label it shows is on.
///
/// Every chip is on until it is turned off, so a label created later starts
/// on.
final class LabelFilter {
  /// Every chip on.
  const LabelFilter() : _off = const {}, _noLabelOff = false;

  const LabelFilter._(this._off, this._noLabelOff);

  /// The labels whose chips are off.
  final Set<String> _off;
  final bool _noLabelOff;

  /// Whether a row that shows [labelId], or no label when null, is listed.
  bool passes(String? labelId) =>
      labelId == null ? !_noLabelOff : !_off.contains(labelId);

  /// Whether every chip is on, [labels] being the labels that have one.
  bool allOn(Iterable<String> labels) =>
      !_noLabelOff && !labels.any(_off.contains);

  /// Whether every chip is off, [labels] being the labels that have one.
  bool allOff(Iterable<String> labels) =>
      _noLabelOff && labels.every(_off.contains);

  /// With [labelId]'s chip switched.
  LabelFilter toggling(String labelId) => LabelFilter._(
    _off.contains(labelId) ? _off.difference({labelId}) : {..._off, labelId},
    _noLabelOff,
  );

  /// With the "No label" chip switched.
  LabelFilter togglingNoLabel() => LabelFilter._(_off, !_noLabelOff);

  /// With every chip on; or, when every chip is on, with every chip off.
  LabelFilter togglingAll(Iterable<String> labels) =>
      allOn(labels) ? LabelFilter._({...labels}, true) : const LabelFilter();

  /// What is remembered of the chips that are shown: one for each of
  /// [labels] and "No label", or none at all when there is no label.
  LabelFilter among(Iterable<String> labels) {
    final shown = labels.toSet();
    return shown.isEmpty
        ? const LabelFilter()
        : LabelFilter._(_off.intersection(shown), _noLabelOff);
  }
}
