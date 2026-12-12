import SwiftUI
import WebKit
import WidgetKit
import UserNotifications

@main
struct OGHApp: App {
    @StateObject private var web = WebModel()

    var body: some Scene {
        WindowGroup {
            WebContainer(model: web)
                .ignoresSafeArea()
                .background(Color("LaunchBackground"))
                .onOpenURL { url in web.open(url) }
        }
    }
}

/// Holds the single web view that runs OGH and talks to it.
final class WebModel: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate, UNUserNotificationCenterDelegate {
    let webView: WKWebView
    private var pendingHash: String?
    private var loaded = false

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        let widgetID = Bundle.main.object(forInfoDictionaryKey: "OGHWidgetID") as? String ?? ""
        let boot = "window.OGH_NATIVE = true; window.OGH_WIDGET_ID = '\(widgetID)';"
        config.userContentController.addUserScript(WKUserScript(source: boot, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        config.userContentController.add(self, name: "ogh")
        webView.navigationDelegate = self
        webView.isOpaque = false
        webView.backgroundColor = UIColor(named: "LaunchBackground")
        webView.scrollView.backgroundColor = UIColor(named: "LaunchBackground")
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        UNUserNotificationCenter.current().delegate = self
        let urlString = Bundle.main.object(forInfoDictionaryKey: "OGHAppURL") as? String ?? "https://hobbywitholi.github.io/meg-training/"
        if let url = URL(string: urlString) {
            webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy))
        }
    }

    // ogh://start-push, ogh://start-pull, ogh://start-legs, ogh://food, ogh://home
    func open(_ url: URL) {
        guard url.scheme == "ogh" else { return }
        let target = (url.host ?? "") + url.path
        let hash = target.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !hash.isEmpty, hash != "home" else { return }
        if loaded { setHash(hash) } else { pendingHash = hash }
    }

    private func setHash(_ hash: String) {
        let safe = hash.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        webView.evaluateJavaScript("location.hash = '#\(safe)';", completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        if let h = pendingHash { pendingHash = nil; setHash(h) }
    }

    // Messages from the web app: window.webkit.messageHandlers.ogh.postMessage({...})
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "reloadWidgets":
            WidgetCenter.shared.reloadAllTimelines()
        case "notifPermission":
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                DispatchQueue.main.async {
                    self.webView.evaluateJavaScript("window.oghNotifResult && window.oghNotifResult(\(granted ? "true" : "false"));", completionHandler: nil)
                }
            }
        case "schedule":
            Reminders.schedule(body["items"] as? [[String: Any]] ?? [])
        case "test":
            Reminders.test()
        default:
            break
        }
    }

    // Show reminders even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

struct WebContainer: UIViewRepresentable {
    let model: WebModel
    func makeUIView(context: Context) -> WKWebView { model.webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Reminders are scheduled on the phone (free Apple accounts can't use push).
enum Reminders {
    static func schedule(_ items: [[String: Any]]) {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        for item in items.prefix(60) {
            guard let id = item["id"] as? String,
                  let title = item["title"] as? String,
                  let body = item["body"] as? String,
                  let y = item["y"] as? Int, let mo = item["mo"] as? Int, let d = item["d"] as? Int,
                  let h = item["h"] as? Int, let mi = item["mi"] as? Int else { continue }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            var when = DateComponents()
            when.year = y; when.month = mo; when.day = d; when.hour = h; when.minute = mi
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
    }

    static func test() {
        let content = UNMutableNotificationContent()
        content.title = "Notifications are on"
        content.body = "This is how OGH reminders will look."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "test", content: content, trigger: trigger))
    }
}
