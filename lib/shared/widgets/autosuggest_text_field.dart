import 'package:hand_drawn_toolkit/hand_drawn_toolkit.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/ui_constants.dart';
import '../services/simple_autosuggest.dart';
import 'docket_text_field.dart';

/// A [DocketTextField] with a typo-tolerant name-suggestion dropdown.
///
/// Suggestions come from [names] via [SimpleAutosuggest]: prefix matches
/// from the first character, with one edit of typo tolerance once the
/// input reaches three characters. Selecting a suggestion fills the
/// field. A suggestion identical to the current input is not shown, and
/// an empty field shows no dropdown.
class AutosuggestTextField extends StatefulWidget {
  /// Creates a text field that suggests completions from [names].
  const AutosuggestTextField({
    required this.controller,
    required this.names,
    required this.seed,
    super.key,
    this.hintText,
    this.autofocus = false,
  });

  /// Controls the text being edited.
  final TextEditingController controller;

  /// The pool of existing names to suggest from.
  ///
  /// The suggestion trie is rebuilt when a different set instance is
  /// supplied, so pass a stable set and replace it wholesale on change.
  final Set<String> names;

  /// Seed for the field's hand-drawn underline wobble; the dropdown
  /// panel derives its border wobble from it.
  final int seed;

  /// Placeholder shown while the field is empty.
  final String? hintText;

  /// Whether the field focuses itself when first built.
  final bool autofocus;

  @override
  State<AutosuggestTextField> createState() => _AutosuggestTextFieldState();
}

class _AutosuggestTextFieldState extends State<AutosuggestTextField> {
  final _focusNode = FocusNode();
  late SimpleAutosuggest _suggest = SimpleAutosuggest(words: widget.names);

  /// Width of the rendered field, captured at layout so the options
  /// panel can match it.
  double _fieldWidth = 0;

  @override
  void didUpdateWidget(AutosuggestTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.names, widget.names)) {
      _suggest = SimpleAutosuggest(words: widget.names);
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Iterable<String> _buildOptions(TextEditingValue value) {
    final text = value.text;
    if (text.trim().isEmpty) return const Iterable.empty();
    final scores = _suggest.autocomplete(
      wordToComplete: text,
      typoTolerance: text.length < 3 ? 0 : 1,
    );
    final lower = text.toLowerCase();
    return scores.keys.where((name) => name.toLowerCase() != lower);
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focusNode,
      optionsBuilder: _buildOptions,
      fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
        // The keyboard's done action is intentionally not wired to
        // onFieldSubmitted: submitting must keep the typed text rather
        // than adopt the highlighted suggestion.
        return LayoutBuilder(
          builder: (context, constraints) {
            _fieldWidth = constraints.maxWidth;
            return DocketTextField(
              controller: controller,
              focusNode: focusNode,
              hintText: widget.hintText,
              autofocus: widget.autofocus,
              seed: widget.seed,
            );
          },
        );
      },
      optionsViewBuilder: (context, onSelected, options) {
        return Align(
          alignment: Alignment.topLeft,
          // Suggestion taps must count as "inside" the field's tap
          // region, or the app-wide outside-tap keyboard dismissal
          // would drop focus — hiding the options — on pointer down.
          child: TextFieldTapRegion(
            child: SizedBox(
              width: _fieldWidth,
              child: HandDrawnContainer(
                backgroundColor: AppColors.cardBackground,
                strokeColor: AppColors.borderSubtle,
                padding: EdgeInsets.zero,
                seed: widget.seed + 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxHeight: UIConstants.suggestionListMaxHeight,
                  ),
                  child: ListView.builder(
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    itemCount: options.length,
                    itemBuilder: (context, index) {
                      final option = options.elementAt(index);
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onSelected(option),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: UIConstants.spacingML,
                            vertical: UIConstants.spacingSM,
                          ),
                          child: Text(
                            option,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: UIConstants.fontSizeBody,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
