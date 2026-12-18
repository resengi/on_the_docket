import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Route notification taps and foreground presentation through the
    // Flutter plugins (flutter_local_notifications). Without this, iOS
    // never delivers notification responses to the app.
    UNUserNotificationCenter.current().delegate = self
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    DocketPlatform.register(
      with: engineBridge.pluginRegistry.registrar(forPlugin: "DocketPlatform")!
    )
    KeychainStore.register(
      with: engineBridge.pluginRegistry.registrar(forPlugin: "KeychainStore")!
    )
  }
}
