import UIKit
import UniformTypeIdentifiers

/// "Read with Canto" in the Share sheet. Safari hands over the page as it looks on screen (see ExtractPage.js),
/// the extension drops it in the shared App Group folder, and Lark picks it up and starts reading.
final class ShareViewController: UIViewController {
    private struct Page: Codable { var url: String?; var title: String?; var text: String? }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.043, green: 0.041, blue: 0.039, alpha: 1)
        let label = UILabel()
        label.text = "Sending to Canto…"
        label.textColor = UIColor(red: 0.93, green: 0.90, blue: 0.84, alpha: 1)
        label.font = .preferredFont(forTextStyle: .headline)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo: view.centerXAnchor), label.centerYAnchor.constraint(equalTo: view.centerYAnchor)])
        Task { await handOver() }
    }

    private func handOver() async {
        var page = Page()
        for item in (extensionContext?.inputItems as? [NSExtensionItem]) ?? [] {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier),
                   let dict = try? await provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier) as? [String: Any],
                   let results = dict[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any] {
                    page.url = results["url"] as? String
                    page.title = results["title"] as? String
                    page.text = results["text"] as? String
                } else if page.url == nil, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                          let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
                    page.url = url.absoluteString
                } else if page.text == nil, provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    page.text = text
                }
            }
        }
        if let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.app.lark.reader")?.appendingPathComponent("inbox") {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(page) { try? data.write(to: dir.appendingPathComponent(UUID().uuidString + ".json")) }
        }
        extensionContext?.completeRequest(returningItems: nil)
    }
}
