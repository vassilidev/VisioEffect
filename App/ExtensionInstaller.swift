// Installs (or updates) the camera extension embedded in the app. macOS asks the user to allow it once.
import Foundation
import SystemExtensions

final class ExtensionInstaller: NSObject, OSSystemExtensionRequestDelegate {
    enum State { case unknown, installing, needsApproval, ready, failed(String) }

    var onChange: ((State) -> Void)?
    private(set) var state = State.unknown { didSet { onChange?(state) } }

    func install() {
        state = .installing
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: Bundle.main.bundleIdentifier! + ".camera", queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        state = .needsApproval
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        state = .ready
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        state = .failed(error.localizedDescription)
    }
}
