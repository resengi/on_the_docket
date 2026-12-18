import 'package:flutter/widgets.dart';

import '../data/services/notification_service.dart';

class NotificationProvider extends ChangeNotifier {
  NotificationProvider({required NotificationService notificationService})
    : _notificationService = notificationService;

  final NotificationService _notificationService;
  bool _permissionsGranted = false;

  bool get permissionsGranted => _permissionsGranted;
  NotificationService get service => _notificationService;

  Future<void> refreshPermissions() async {
    _permissionsGranted = await _notificationService.arePermissionsGranted();
    notifyListeners();
  }

  Future<bool> requestPermissions() async {
    _permissionsGranted = await _notificationService.requestPermissions();
    notifyListeners();
    return _permissionsGranted;
  }

  @override
  void dispose() {
    _notificationService.dispose();
    super.dispose();
  }
}
