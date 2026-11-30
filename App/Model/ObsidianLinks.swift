import AppKit
import Observation
import VaultKit

/// This Mac's settings for `obsidian://` links, kept in the user defaults rather than the vault, as Obsidian
/// keeps Allow URI callbacks on each device.
///
/// Obsidian.app owns `obsidian://` until the user hands it over with Open obsidian:// Links in Obsidian Swift.
/// The app never takes it on its own, and a link that reaches it before then goes on to Obsidian.app. Obsidian.app
/// takes the links back each time it starts, and then this app lets them go too.
@Observable
final class ObsidianLinks {
    static let shared = ObsidianLinks()

    static let obsidianBundleIdentifier = "md.obsidian"

    /// Set once the user makes this app the default for `obsidian://`, and cleared when they give it back or when
    /// Launch Services sends the links to another app.
    private(set) var opensObsidianLinks = UserDefaults.standard.bool(forKey: "opensObsidianLinks") {
        didSet { UserDefaults.standard.set(opensObsidianLinks, forKey: "opensObsidianLinks") }
    }

    private init() {
        checkChoice()
        // The user may have opened Obsidian.app while away.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkChoice() }
        }
    }

    /// Lets the links go once Launch Services no longer sends them here.
    func checkChoice() {
        guard opensObsidianLinks else { return }
        let handler = URL(string: "\(ObsidianURI.obsidianScheme)://")
            .flatMap(NSWorkspace.shared.urlForApplication(toOpen:))
            .flatMap { Bundle(url: $0)?.bundleIdentifier }
        if !ObsidianURI.choiceHolds(optedIn: true, handler: handler, thisApp: Bundle.main.bundleIdentifier) {
            opensObsidianLinks = false
        }
    }

    /// Whether `x-success` and `x-error` are followed. Off unless the user turns it on: a callback opens any
    /// address the link gives, with the note's name and path.
    var allowsCallbacks = UserDefaults.standard.bool(forKey: "allowsURICallbacks") {
        didSet { UserDefaults.standard.set(allowsCallbacks, forKey: "allowsURICallbacks") }
    }

    /// Obsidian.app, when it's installed.
    var obsidianApp: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.obsidianBundleIdentifier)
    }

    /// Whether this build claims `obsidian://` in its Info.plist. Only release builds do.
    let claimsObsidianScheme: Bool = {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        return types.contains { ($0["CFBundleURLSchemes"] as? [String])?.contains(ObsidianURI.obsidianScheme) == true }
    }()

    /// Where a link from outside the app goes.
    func route(_ url: URL) -> ObsidianURI.Route {
        checkChoice()
        return ObsidianURI.route(
            scheme: url.scheme ?? "", isDefaultForObsidianLinks: opensObsidianLinks, isObsidianInstalled: obsidianApp != nil
        )
    }

    /// Hands `url` to Obsidian.app as it came. Opening it by its scheme could come back here.
    func forward(_ url: URL) {
        guard let obsidianApp else { return }
        NSWorkspace.shared.open([url], withApplicationAt: obsidianApp, configuration: NSWorkspace.OpenConfiguration())
    }

    /// Makes this app the system's default for `obsidian://`. macOS may ask the user to confirm.
    func openObsidianLinksHere() async throws {
        try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: ObsidianURI.obsidianScheme)
        opensObsidianLinks = true
    }

    /// Makes Obsidian.app the default for `obsidian://` again.
    func giveObsidianLinksBack() async throws {
        // Whatever happens next, links stop opening here.
        opensObsidianLinks = false
        guard let obsidianApp else { return }
        try await NSWorkspace.shared.setDefaultApplication(at: obsidianApp, toOpenURLsWithScheme: ObsidianURI.obsidianScheme)
    }
}
