import LinkPresentation
import SwiftUI

/// A workout's link on its way out, with the name the share sheet and an email subject show.
struct SharedLink: Identifiable {
    let url: URL
    let title: String
    var id: URL { url }
}

/// The system share sheet. `ShareLink` needs its link up front; this one opens once the workout is
/// on the server and the link works.
struct ShareSheet: UIViewControllerRepresentable {
    let link: SharedLink

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [Item(link)], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}

    private final class Item: NSObject, UIActivityItemSource {
        let link: SharedLink
        init(_ link: SharedLink) { self.link = link }

        func activityViewControllerPlaceholderItem(_: UIActivityViewController) -> Any { link.url }
        func activityViewController(_: UIActivityViewController, itemForActivityType _: UIActivity.ActivityType?) -> Any? { link.url }
        func activityViewController(_: UIActivityViewController, subjectForActivityType _: UIActivity.ActivityType?) -> String { link.title }
        func activityViewControllerLinkMetadata(_: UIActivityViewController) -> LPLinkMetadata? {
            let data = LPLinkMetadata()
            data.originalURL = link.url
            data.url = link.url
            data.title = link.title
            return data
        }
    }
}
