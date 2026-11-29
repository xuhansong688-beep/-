import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let notifications = ReminderNotificationDelegate()
  private var pushChannel: FlutterMethodChannel?
  private var token: String?
  private var pendingRecord: String?
  private lazy var deviceID: String = {
    let defaults = UserDefaults.standard
    if let existing = defaults.string(forKey: "daynote.deviceID") { return existing }
    let id = UUID().uuidString
    defaults.set(id, forKey: "daynote.deviceID")
    return id
  }()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    notifications.didOpen = { [weak self] info in self?.captureNotification(info) }
    UNUserNotificationCenter.current().delegate = notifications
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let channel = FlutterMethodChannel(
      name: "daynote/push", binaryMessenger: engineBridge.applicationRegistrar.messenger())
    pushChannel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterMethodNotImplemented); return }
      switch call.method {
      case "deviceID": result(self.deviceID)
      case "registration": result(self.registration())
      case "takeOpenedMemo":
        let pending = self.pendingRecord
        self.pendingRecord = nil
        result(pending)
      case "refreshPermission": self.registerIfAllowed(result)
      case "requestPermission":
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) {
          [weak self] _, error in
          if let error {
            DispatchQueue.main.async {
              result(FlutterError(code: "permission", message: error.localizedDescription, details: nil))
            }
          } else {
            self?.registerIfAllowed(result)
          }
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }

  override func application(
    _ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    token = deviceToken.map { String(format: "%02x", $0) }.joined()
    pushChannel?.invokeMethod("registrationChanged", arguments: nil)
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    pushChannel?.invokeMethod("registrationFailed", arguments: nil)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  func captureNotification(_ info: [AnyHashable: Any]) {
    guard info["kind"] as? String == "memo", let id = info["record_id"] as? String else { return }
    pendingRecord = id
    pushChannel?.invokeMethod("memoOpened", arguments: nil)
  }

  private func registerIfAllowed(_ result: @escaping FlutterResult) {
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      let allowed = settings.authorizationStatus == .authorized ||
        settings.authorizationStatus == .provisional || settings.authorizationStatus == .ephemeral
      DispatchQueue.main.async {
        if allowed {
          UIApplication.shared.registerForRemoteNotifications()
        } else {
          self?.token = nil
        }
        result(allowed)
      }
    }
  }

  private func registration() -> [String: String]? {
    guard let token, let environment = Bundle.main.object(forInfoDictionaryKey: "DaynoteAPNSEnvironment") as? String else {
      return nil
    }
    return ["id": deviceID, "token": token, "environment": environment]
  }
}

private class ReminderNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
  var didOpen: (([AnyHashable: Any]) -> Void)?

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound, .list])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    DispatchQueue.main.async {
      self.didOpen?(response.notification.request.content.userInfo)
      completionHandler()
    }
  }
}
