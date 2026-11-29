import BookmaniaCore
import SwiftUI
import UIKit
import WebKit

/// Cloudflare's checks in the extensions' requests (E-2, CloudflareChallenge): the check page opens in a web view, in
/// a window of its own above the app (a reader or a sheet can be open), where Cloudflare's script runs; some checks ask
/// the user to tick a box. When the clearance cookie appears the window closes and ExtensionNetwork sends the request
/// again with the site's cookies. The web view keeps nothing (a store of its own for each check), shows only the
/// site's pages (other sites open nothing) and opens no new windows. One check per site at a time: requests to a site
/// being checked wait for that check.
@MainActor
final class CloudflareSolver {
    static let shared = CloudflareSolver()

    /// How long a check can take, the user's part included. The host waits for a held request 120 seconds more than
    /// its timeout (NetworkPlatform.challengeWaitTimeoutMillis).
    static let timeout: TimeInterval = 100

    enum Outcome: Sendable {
        case passed([HostCookie])
        case failed(String)
    }

    private var running: [String: Task<Outcome, Never>] = [:]

    /// The check of `url`'s site: its cookies once the check passed, or why it did not.
    func solve(url: URL, userAgent: String?) async -> Outcome {
        let site = url.host?.lowercased() ?? url.absoluteString
        if let check = running[site] { return await check.value }
        let check = Task { await self.run(url: url, userAgent: userAgent) }
        running[site] = check
        let outcome = await check.value
        running[site] = nil
        return outcome
    }

    private func run(url: URL, userAgent: String?) async -> Outcome {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else {
            return .failed("the app is not in the foreground")
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        // Cloudflare ties its cookie to the browser it checked: the request's.
        if let userAgent, !userAgent.isEmpty { webView.customUserAgent = userAgent }
        let guardian = SiteOnly(host: url.host?.lowercased() ?? "")
        webView.navigationDelegate = guardian
        webView.uiDelegate = guardian

        var cancelled = false
        let previousKey = scene.windows.first { $0.isKeyWindow }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: CloudflareCheckView(
            site: url.host ?? url.absoluteString, webView: webView, cancel: { cancelled = true }))
        window.makeKeyAndVisible()
        defer {
            webView.stopLoading()
            window.isHidden = true
            previousKey?.makeKey()
            // The web view holds its delegate weakly: kept until here.
            withExtendedLifetime(guardian) {}
        }
        webView.load(URLRequest(url: url))

        let store = webView.configuration.websiteDataStore.httpCookieStore
        let deadline = Date().addingTimeInterval(Self.timeout)
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if cancelled { return .failed("the check was cancelled") }
            let cookies = await store.allCookies().map(HostCookie.init)
            if let site = CloudflareChallenge.clearance(cookies, for: url) {
                return .passed(site)
            }
        }
        return .failed("the check did not finish in \(Int(Self.timeout)) seconds")
    }
}

/// Keeps the check's web view on the site: pages of other sites, other schemes and new windows are not opened (the
/// check's own frames, such as Cloudflare's, load inside the page).
@MainActor
private final class SiteOnly: NSObject, WKNavigationDelegate, WKUIDelegate {
    let host: String

    init(host: String) {
        self.host = host
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        let url = navigationAction.request.url
        let scheme = url?.scheme?.lowercased()
        guard scheme == "https" || scheme == "http" else { return .cancel }
        let mainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        return !mainFrame || url?.host?.lowercased() == host ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil
    }
}

private struct CloudflareCheckView: View {
    let site: String
    let webView: WKWebView
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("cloudflare_help")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("cloudflare_help")
                CheckWebView(webView: webView)
            }
            .navigationTitle(Text(verbatim: site))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: cancel)
                }
            }
        }
    }
}

private struct CheckWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView { webView }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
