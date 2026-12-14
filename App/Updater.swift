// Keeps VisioEffect up to date from its GitHub releases: checks at launch and every six hours, downloads
// the new version, makes sure it is signed by the same developer, and swaps it in when nothing is going on
// (no call, window closed), then relaunches. Nothing is installed that fails the signature check.
import AppKit
import Security

final class Updater: ObservableObject {
    static let feed = URL(string: "https://api.github.com/repos/vassilidev/VisioEffect/releases/latest")!
    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

    /// The version downloaded, checked and ready to install.
    @Published private(set) var available: String?
    private var staged: URL?
    private var timer: Timer?

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String; let browser_download_url: URL }
        let tag_name: String
        let assets: [Asset]
    }

    func start() {
        guard Updater.team != nil else { return }   // a copy built without signing cannot check what it downloads
        check()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.check() }
    }

    func check() {
        guard staged == nil else { return }
        URLSession.shared.dataTask(with: Updater.feed) { data, _, _ in
            guard let data, let release = try? JSONDecoder().decode(Release.self, from: data),
                  let zip = release.assets.first(where: { $0.name.hasSuffix(".zip") }) else { return }
            let version = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "v"))
            guard Updater.isNewer(version, than: Updater.version) else { return }
            self.download(zip.browser_download_url, version: version)
        }.resume()
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        version.compare(current, options: .numeric) == .orderedDescending
    }

    private func download(_ url: URL, version: String) {
        URLSession.shared.downloadTask(with: url) { file, _, _ in
            guard let file else { return }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VisioEffect-update-\(version)")
            try? FileManager.default.removeItem(at: folder)
            let unzip = Process()
            unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unzip.arguments = ["-x", "-k", file.path, folder.path]
            guard (try? unzip.run()) != nil else { return }
            unzip.waitUntilExit()
            let app = folder.appendingPathComponent("VisioEffect.app")
            guard unzip.terminationStatus == 0, Updater.trusted(app) else { return }
            DispatchQueue.main.async {
                self.staged = app
                self.available = version
            }
        }.resume()
    }

    /// Replaces this copy with the new one and starts it.
    func install() {
        guard let staged else { return }
        let here = Bundle.main.bundleURL
        guard (try? FileManager.default.replaceItemAt(here, withItemAt: staged)) != nil else { return }
        Updater.relaunch()
    }

    /// Quits, then starts again once this process is gone; without the window if it is closed now.
    static func relaunch() {
        let background = NSApp.activationPolicy() != .regular
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while /bin/kill -0 $1 2>/dev/null; do sleep 0.2; done; shift; exec /usr/bin/open \"$0\" \"$@\"",
                          Bundle.main.bundlePath, String(getpid())] + (background ? ["--args", "--background"] : [])
        try? task.run()
        NSApp.terminate(nil)
    }

    /// Intact, same identifier, and signed by the same Apple developer team as this copy.
    static func trusted(_ app: URL) -> Bool {
        guard let team, let id = Bundle.main.bundleIdentifier else { return false }
        var code: SecStaticCode?, requirement: SecRequirement?
        let rule = "anchor apple generic and identifier \"\(id)\" and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    /// The team that signed this copy.
    static let team: String? = {
        var me: SecCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &me) == errSecSuccess, let me else { return nil }
        var staticMe: SecStaticCode?
        guard SecCodeCopyStaticCode(me, [], &staticMe) == errSecSuccess, let staticMe,
              SecCodeCopySigningInformation(staticMe, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }()
}
