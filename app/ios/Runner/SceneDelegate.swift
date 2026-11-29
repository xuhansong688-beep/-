import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    if let info = connectionOptions.notificationResponse?.notification.request.content.userInfo {
      (UIApplication.shared.delegate as? AppDelegate)?.captureNotification(info)
    }
    super.scene(scene, willConnectTo: session, options: connectionOptions)
  }
}
