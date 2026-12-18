import 'dart:collection';
import 'dart:math';

/// A single node in the [SimpleAutosuggest] trie.
class _TrieNode {
  /// All words that pass through this node.
  final List<String> words = [];

  /// Next-character branches.
  final Map<String, _TrieNode> children = {};
}

/// Typo-tolerant prefix completion over a fixed set of words.
///
/// The trie is built once, at construction; the word set cannot change
/// afterwards — construct a new instance when it does. [autocomplete]
/// walks the trie breadth-first, spending up to `typoTolerance` edits
/// (delete, insert, substitute, or transpose) while consuming the input
/// as a prefix, and ranks the words it reaches by their lowest edit cost.
class SimpleAutosuggest {
  /// Builds the trie for [words]. Matching is case-insensitive; results
  /// preserve the original casing.
  SimpleAutosuggest({required Set<String> words}) {
    _root.words.addAll(words);

    for (final word in words) {
      var node = _root;
      for (final char in word.toLowerCase().split('')) {
        node = node.children.putIfAbsent(char, () => _TrieNode());
        node.words.add(word);
      }
    }
  }

  final _TrieNode _root = _TrieNode();

  /// Returns up to five completions of [wordToComplete], each mapped to a
  /// score of `1 - edits / input length`, which lies in `[0, 1]` while
  /// [typoTolerance] is at most the input's length.
  ///
  /// Results are deterministic — ordered by edit distance, then by
  /// [String.compareTo] — and the returned map preserves that order. An
  /// empty or whitespace-only input returns an empty map.
  Map<String, double> autocomplete({
    required String wordToComplete,
    int typoTolerance = 1,
  }) {
    const maxSuggestions = 5;
    if (wordToComplete.trim().isEmpty) return const {};

    final Map<String, int> bestDistances = {};
    final queue = Queue<_SearchState>();
    final lower = wordToComplete.toLowerCase();

    queue.add(
      _SearchState(
        node: _root,
        currentChars: '',
        remainingChars: lower,
        distance: 0,
      ),
    );

    final visited = <String>{};

    while (queue.isNotEmpty) {
      final state = queue.removeFirst();
      if (state.distance > typoTolerance) continue;

      final key =
          '${state.currentChars}|${state.remainingChars}|${state.distance}';
      if (!visited.add(key)) continue;

      // if we've consumed the input, record all words at this node
      if (state.remainingChars.isEmpty) {
        for (final w in state.node.words) {
          bestDistances[w] = min(
            bestDistances[w] ?? state.distance,
            state.distance,
          );
        }

        if (state.distance == 0 && state.node.words.length >= maxSuggestions) {
          break;
        }
      }

      // 1) Exact match
      if (state.remainingChars.isNotEmpty) {
        final c = state.remainingChars[0];
        final child = state.node.children[c];
        if (child != null) {
          queue.add(
            _SearchState(
              node: child,
              currentChars: state.currentChars + c,
              remainingChars: state.remainingChars.substring(1),
              distance: state.distance,
            ),
          );
        }
      }

      // 2) Delete a char
      if (state.distance < typoTolerance && state.remainingChars.isNotEmpty) {
        queue.add(
          _SearchState(
            node: state.node,
            currentChars: state.currentChars,
            remainingChars: state.remainingChars.substring(1),
            distance: state.distance + 1,
          ),
        );
      }

      // 3) Insert a char
      if (state.distance < typoTolerance) {
        for (final entry in state.node.children.entries) {
          queue.add(
            _SearchState(
              node: entry.value,
              currentChars: state.currentChars + entry.key,
              remainingChars: state.remainingChars,
              distance: state.distance + 1,
            ),
          );
        }
      }

      // 4) Substitute a char
      if (state.distance < typoTolerance && state.remainingChars.isNotEmpty) {
        final c = state.remainingChars[0];
        for (final entry in state.node.children.entries) {
          if (entry.key != c) {
            queue.add(
              _SearchState(
                node: entry.value,
                currentChars: state.currentChars + entry.key,
                remainingChars: state.remainingChars.substring(1),
                distance: state.distance + 1,
              ),
            );
          }
        }
      }

      // 5) Transpose two chars
      if (state.distance < typoTolerance && state.remainingChars.length >= 2) {
        final c1 = state.remainingChars[0];
        final c2 = state.remainingChars[1];
        final node2 = state.node.children[c2];
        if (node2 != null && node2.children.containsKey(c1)) {
          final node12 = node2.children[c1]!;
          queue.add(
            _SearchState(
              node: node12,
              currentChars: state.currentChars + c2 + c1,
              remainingChars: state.remainingChars.substring(2),
              distance: state.distance + 1,
            ),
          );
        }
      }
    }

    final total = wordToComplete.length.toDouble();
    final Map<String, double> scores = {};
    final sorted = bestDistances.entries.toList()
      ..sort((a, b) {
        final distanceCompare = a.value.compareTo(b.value);
        if (distanceCompare != 0) return distanceCompare;
        return a.key.compareTo(b.key);
      });

    for (var i = 0; i < sorted.length && i < maxSuggestions; i++) {
      final word = sorted[i];
      final matchCount = total - word.value;
      scores[word.key] = matchCount / total;
    }
    return scores;
  }
}

class _SearchState {
  _SearchState({
    required this.node,
    required this.currentChars,
    required this.remainingChars,
    required this.distance,
  });

  final _TrieNode node;
  final String currentChars;
  final String remainingChars;
  final int distance;
}
