import AppKit
import SwiftUI
import WebKit

/// Corps HTML d'un message, rendu sans JavaScript.
///
/// Les ressources internes à Roundcube (images intégrées) passent par le schéma privé `chpsmail:`,
/// servi par la session de l'app ; une politique CSP bloque tout contenu distant tant que l'utilisateur
/// ne l'a pas autorisé. Les liens s'ouvrent dans le navigateur, les `mailto:` dans la rédaction.
struct MailBodyView: NSViewRepresentable {
    let html: String
    let allowRemote: Bool
    let onMailto: (String) -> Void

    @Environment(MailService.self) private var mail

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Le corps prend exactement la place proposée : sans cela, WebKit annonce la taille du contenu
    /// (une newsletter de 900 pt de large) et toute la fenêtre déborde.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: WKWebView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 320, height: proposal.height ?? 320)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(context.coordinator.handler, forURLScheme: MailResourceHandler.scheme)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = true
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.handler.mail = mail
        coordinator.onMailto = onMailto
        let document = Self.document(body: html, allowRemote: allowRemote)
        guard document != coordinator.loaded else { return }
        coordinator.loaded = document
        view.loadHTMLString(document, baseURL: URL(string: "\(MailResourceHandler.scheme)://message/"))
    }

    // MARK: Document

    static func document(body: String, allowRemote: Bool) -> String {
        let scheme = MailResourceHandler.scheme
        var content = body
        for attribute in ["src", "background", "href"] {
            content = content.replacingOccurrences(of: "\(attribute)=\"./", with: "\(attribute)=\"\(scheme)://r/./")
            content = content.replacingOccurrences(of: "\(attribute)=\"static.php/", with: "\(attribute)=\"\(scheme)://r/static.php/")
            content = content.replacingOccurrences(of: "\(attribute)=\"program/", with: "\(attribute)=\"\(scheme)://r/program/")
        }
        let images = allowRemote ? "\(scheme): data: https: http:" : "\(scheme): data:"
        let policy = "default-src 'none'; img-src \(images); style-src 'unsafe-inline' \(allowRemote ? "https:" : ""); font-src data: \(allowRemote ? "https:" : ""); media-src 'none'; frame-src 'none'; form-action 'none'"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <style>
        html { color-scheme: light; }
        body { margin: 0; padding: 24px; background: #FFFFFF; color: #241C16;
               font: 13px/1.5 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif;
               overflow-wrap: anywhere; }
        img { max-width: 100%; height: auto; }
        table { max-width: 100%; }
        a { color: #C4531F; }
        blockquote { margin: 8px 0 8px 4px; padding: 0 0 0 12px; border-left: 2px solid #E4D9CB; color: #5C5048; }
        pre, div.pre { white-space: pre-wrap; font: 12px/1.5 ui-monospace, "SF Mono", Menlo, monospace; margin: 0; }
        #remote-objects-message, .voice { display: none !important; }
        </style></head><body>\(content)</body></html>
        """
    }

    // MARK: Coordinateur

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let handler = MailResourceHandler()
        var onMailto: (String) -> Void = { _ in }
        var loaded: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard action.navigationType == .linkActivated, let url = action.request.url else {
                // Chargement du document lui-même : rien d'autre n'est autorisé à naviguer.
                let isInitial = action.navigationType == .other && action.targetFrame?.isMainFrame == true
                    && action.request.url?.scheme == MailResourceHandler.scheme
                decisionHandler(isInitial || action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
                return
            }
            open(url)
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { open(url) }
            return nil
        }

        private func open(_ url: URL) {
            switch url.scheme?.lowercased() {
            case "mailto":
                let address = url.absoluteString.dropFirst("mailto:".count).components(separatedBy: "?").first ?? ""
                onMailto(address.removingPercentEncoding ?? address)
            case "http", "https":
                NSWorkspace.shared.open(url)
            case MailResourceHandler.scheme:
                // Lien interne Roundcube (pièce jointe, autre message) : on l'ouvre dans le webmail.
                let path = url.absoluteString.replacingOccurrences(of: "\(MailResourceHandler.scheme)://r/", with: "")
                if let target = URL(string: path, relativeTo: MailEndpoint.base)?.absoluteURL { NSWorkspace.shared.open(target) }
            default:
                break
            }
        }
    }
}

/// Sert les ressources `chpsmail://r/<chemin Roundcube>` à partir de la session du webmail.
@MainActor
final class MailResourceHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "chpsmail"

    weak var mail: MailService?
    private var active: Set<ObjectIdentifier> = []

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let key = ObjectIdentifier(task)
        active.insert(key)
        guard let url = task.request.url, url.host == "r", let mail else {
            fail(task, key: key)
            return
        }
        let path = url.absoluteString.replacingOccurrences(of: "\(Self.scheme)://r/", with: "")
        Task { @MainActor in
            do {
                let (data, mimeType) = try await mail.resource(path)
                guard active.contains(key) else { return }
                task.didReceive(URLResponse(url: url, mimeType: mimeType, expectedContentLength: data.count, textEncodingName: nil))
                task.didReceive(data)
                task.didFinish()
                active.remove(key)
            } catch {
                fail(task, key: key)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        active.remove(ObjectIdentifier(task))
    }

    private func fail(_ task: any WKURLSchemeTask, key: ObjectIdentifier) {
        guard active.contains(key) else { return }
        active.remove(key)
        task.didFailWithError(URLError(.resourceUnavailable))
    }
}
