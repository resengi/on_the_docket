import 'dart:async';

import 'package:flutter/widgets.dart';

import '../data/models/user_settings.dart';
import '../data/repositories/settings_repository.dart';

class SettingsProvider extends ChangeNotifier {
  SettingsProvider({required SettingsRepository repository})
    : _repository = repository {
    _settings = _repository.currentSettings;

    _subscription = _repository.settingsStream.listen((newSettings) {
      _settings = newSettings;
      notifyListeners();
    });
  }

  final SettingsRepository _repository;
  late UserSettings _settings;
  StreamSubscription<UserSettings>? _subscription;

  UserSettings get settings => _settings;

  // ── Convenience getters ──────────────────────────────────────────────────

  bool get showCancelledOccurrences => _settings.showCancelledOccurrences;
  int get firstDayOfWeek => _settings.firstDayOfWeek;

  // ── Updates ──────────────────────────────────────────────────────────────

  /// Apply a mutation to the current settings and persist. True when the
  /// mutation changes nothing; otherwise whether the save succeeded.
  Future<bool> updateSettings(
    UserSettings Function(UserSettings current) updater,
  ) async {
    final updated = updater(_settings);
    if (updated == _settings) return true;
    return _repository.saveSettings(updated);
  }

  Future<bool> resetToDefaults() => _repository.resetToDefaults();

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }
}
