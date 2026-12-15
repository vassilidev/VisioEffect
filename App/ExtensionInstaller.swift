// Installs (or updates) the camera extension embedded in the app. macOS asks the user to allow it once.
import Foundation
import SystemExtensions

final class ExtensionInstaller: NSObject, OSSystemExtensionRequestDelegate {
    enum State { case unknown, installing, needsApproval, needsRestart, ready, failed(String) }

    var onChange: ((State) -> Void)?
    private(set) var state = State.unknown { didSet { onChange?(state) } }

    func install() {
        state = .installing
        submit(.activationRequest(forExtensionWithIdentifier: Bundle.main.bundleIdentifier! + ".camera", queue: .main))
    }

    /// Removes the camera from macOS (uninstall.sh runs the app with --remove-camera before deleting it).
    func uninstall() {
        submit(.deactivationRequest(forExtensionWithIdentifier: Bundle.main.bundleIdentifier! + ".camera", queue: .main))
    }

    private func submit(_ request: OSSystemExtensionRequest) {
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    /// A replaced camera only runs after a restart. Its bundle version is a checksum of its code (install.sh):
    /// the same one means nothing changed, whatever the app's version, so the camera in place stays.
    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        existing.bundleVersion == ext.bundleVersion && existing.isEnabled && !existing.isAwaitingUserApproval && !existing.isUninstalling
            ? .cancel : .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        state = .needsApproval
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        state = result == .willCompleteAfterReboot ? .needsRestart : .ready
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        let kept = (error as? OSSystemExtensionError)?.code == .requestCanceled   // the camera in place stays
        state = kept ? .ready : .failed(error.localizedDescription)
    }
}
