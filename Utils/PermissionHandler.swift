import Foundation
import AVFoundation

class PermissionHandler {

    static func hasCameraPermission() -> Bool {
        return AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    }

    static func requestCameraPermission(onGranted: @escaping () -> Void, onDenied: @escaping () -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                if granted { onGranted() } else { onDenied() }
            }
        }
    }
}
