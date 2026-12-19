import DeclaredAgeRange
import Flutter
import UIKit

/// The app's own platform channel: the app's version, a clock the user
/// can't set, the system share sheet, links opened in other apps, what the
/// app hides as it leaves the foreground, and Apple's age check. The Dart
/// side is `lib/shared/services/platform_bridge.dart`.
final class DocketPlatform: NSObject, FlutterPlugin {
  private static let channelName = "io.resengi.docket/platform"

  private let privacyCover = PrivacyCover()
  private let sheetCloser = SheetCloser()

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: registrar.messenger()
    )
    registrar.addMethodCallDelegate(DocketPlatform(), channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "appInfo":
      appInfo(result: result)
    case "elapsedTime":
      // The continuous clock counts while the device sleeps, and setting
      // the date and time doesn't move it.
      result(Int(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000))
    case "shareText":
      shareText(call.arguments, result: result)
    case "openUrl":
      openUrl(call.arguments, result: result)
    case "setLeavingBehaviour":
      setLeavingBehaviour(call.arguments, result: result)
    case "requestAgeRange":
      requestAgeRange(call.arguments, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func appInfo(result: @escaping FlutterResult) {
    let bundle = Bundle.main
    guard
      let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
      let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    else {
      result(FlutterError(
        code: "no-version",
        message: "Info.plist has no version or build number.",
        details: nil
      ))
      return
    }
    result([
      "version": version,
      "build": build,
      "osName": UIDevice.current.systemName,
      "osVersion": UIDevice.current.systemVersion,
    ])
  }

  private func shareText(_ arguments: Any?, result: @escaping FlutterResult) {
    guard
      let arguments = arguments as? [String: Any],
      let text = arguments["text"] as? String,
      let originX = arguments["originX"] as? Double,
      let originY = arguments["originY"] as? Double,
      let originWidth = arguments["originWidth"] as? Double,
      let originHeight = arguments["originHeight"] as? Double
    else {
      result(Self.badArguments("shareText"))
      return
    }
    guard let presenter = Self.topViewController() else {
      result(FlutterError(
        code: "no-window",
        message: "No window is showing to present the share sheet from.",
        details: nil
      ))
      return
    }
    // The sheet offers Print for a print formatter, not for text alone.
    let sheet = UIActivityViewController(
      activityItems: [text, UISimpleTextPrintFormatter(text: text)],
      applicationActivities: nil
    )
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(x: originX, y: originY, width: originWidth, height: originHeight)
    }
    presenter.present(sheet, animated: true) { result(nil) }
  }

  /// Opens the address outside the app, in the app the system chooses for
  /// it: the browser for a web address, the mail app for an email address.
  /// Answers whether it opened.
  private func openUrl(_ arguments: Any?, result: @escaping FlutterResult) {
    guard
      let arguments = arguments as? [String: Any],
      let address = arguments["url"] as? String,
      let url = URL(string: address)
    else {
      result(Self.badArguments("openUrl"))
      return
    }
    UIApplication.shared.open(url) { opened in result(opened) }
  }

  private func setLeavingBehaviour(_ arguments: Any?, result: @escaping FlutterResult) {
    guard
      let arguments = arguments as? [String: Any],
      let coverAppSwitcher = arguments["coverAppSwitcher"] as? Bool,
      let closeSheets = arguments["closeSheets"] as? Bool
    else {
      result(Self.badArguments("setLeavingBehaviour"))
      return
    }
    privacyCover.enabled = coverAppSwitcher
    sheetCloser.enabled = closeSheets
    result(nil)
  }

  /// Apple's age check. Answers `unavailable` on a system older than the
  /// check (before iOS 26.2); otherwise see `ageRange(gates:)`.
  private func requestAgeRange(_ arguments: Any?, result: @escaping FlutterResult) {
    guard
      let arguments = arguments as? [String: Any],
      let gates = arguments["ageGates"] as? [Int],
      (1...3).contains(gates.count)
    else {
      result(Self.badArguments("requestAgeRange"))
      return
    }
    guard #available(iOS 26.2, *) else {
      result(["status": "unavailable"])
      return
    }
    Task { @MainActor in
      result(await DocketPlatform.ageRange(gates: gates))
    }
  }

  /// The view controller at the top of the foreground window's
  /// presentation stack.
  private static func topViewController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }?
      .keyWindow
    var top = window?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  private static func badArguments(_ method: String) -> FlutterError {
    FlutterError(code: "bad-arguments", message: "Invalid arguments for \(method).", details: nil)
  }
}

@available(iOS 26.2, *)
extension DocketPlatform {
  /// Asks the system whether a law where the person is requires apps to
  /// ask for their age range: on iOS 26.4 and later, whether the
  /// regulatory features it requires include the age range; before, whether
  /// the person is eligible for age features. Answers `notRequired` when
  /// the system doesn't indicate that the app must ask for the person's
  /// age range. Only when it indicates so, asks for the age range, with
  /// `gates` dividing the ranges, from a sheet over the app: answers
  /// `declined`, or `shared` with the range's `lowerBound`, absent when the
  /// range starts below the lowest gate. Answers a FlutterError when the
  /// system refuses or can't finish.
  @MainActor
  fileprivate static func ageRange(gates: [Int]) async -> Any {
    let service = AgeRangeService.shared
    do {
      let required: Bool
      if #available(iOS 26.4, *) {
        required = try await service.requiredRegulatoryFeatures
          .contains(.declaredAgeRangeRequired)
      } else {
        required = try await service.isEligibleForAgeFeatures
      }
      guard required else {
        return ["status": "notRequired"]
      }
      guard let presenter = topViewController() else {
        return FlutterError(
          code: "no-window",
          message: "No window is showing to present the age check from.",
          details: nil
        )
      }
      let response = try await service.requestAgeRange(
        ageGates: gates[0],
        gates.dropFirst().first,
        gates.dropFirst(2).first,
        in: presenter
      )
      switch response {
      case .declinedSharing:
        return ["status": "declined"]
      case .sharing(let range):
        var reply: [String: Any] = ["status": "shared"]
        if let lowerBound = range.lowerBound {
          reply["lowerBound"] = lowerBound
        }
        return reply
      @unknown default:
        return FlutterError(
          code: "age-check-failed",
          message: "The age check gave an answer this app doesn't know.",
          details: nil
        )
      }
    } catch {
      return FlutterError(code: "age-check-failed", message: "\(error)", details: nil)
    }
  }
}

/// While enabled, covers the app's window with a plain view whenever its
/// scene stops being active, so the app switcher's snapshot shows the
/// cover instead of the app's screen.
private final class PrivacyCover {
  var enabled = false {
    didSet {
      if !enabled { remove() }
    }
  }

  private var cover: UIView?
  private var observers: [NSObjectProtocol] = []

  init() {
    let center = NotificationCenter.default
    observers = [
      center.addObserver(
        forName: UIScene.willDeactivateNotification,
        object: nil,
        queue: .main
      ) { [weak self] notification in
        self?.show(over: notification.object as? UIWindowScene)
      },
      center.addObserver(
        forName: UIScene.didActivateNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.remove()
      },
    ]
  }

  deinit {
    observers.forEach(NotificationCenter.default.removeObserver)
  }

  private func show(over scene: UIWindowScene?) {
    guard enabled, cover == nil, let window = scene?.keyWindow else { return }
    let view = UIView(frame: window.bounds)
    view.backgroundColor = .systemBackground
    view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    window.addSubview(view)
    cover = view
  }

  private func remove() {
    cover?.removeFromSuperview()
    cover = nil
  }
}

/// While enabled, closes every view controller presented over the app's
/// screen, such as the share sheet and the file pickers, as the app's scene
/// enters the background, so that none of them is open over the app lock
/// when the app comes back. Each one's presentation delegate is told of the
/// dismissal, as it is when the user swipes a sheet away, so the code that
/// presented it ends its request.
private final class SheetCloser {
  var enabled = false

  private var observer: NSObjectProtocol?

  init() {
    observer = NotificationCenter.default.addObserver(
      forName: UIScene.didEnterBackgroundNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      guard self?.enabled == true, let scene = notification.object as? UIWindowScene else {
        return
      }
      scene.windows.forEach(SheetCloser.closeSheets(over:))
    }
  }

  deinit {
    if let observer {
      NotificationCenter.default.removeObserver(observer)
    }
  }

  private static func closeSheets(over window: UIWindow) {
    guard let root = window.rootViewController, root.presentedViewController != nil else {
      return
    }
    var presentations: [UIPresentationController] = []
    var presented = root.presentedViewController
    while let controller = presented {
      if let presentation = controller.presentationController {
        presentations.append(presentation)
      }
      presented = controller.presentedViewController
    }
    root.dismiss(animated: false) {
      for presentation in presentations.reversed() {
        presentation.delegate?.presentationControllerDidDismiss?(presentation)
      }
    }
  }
}
