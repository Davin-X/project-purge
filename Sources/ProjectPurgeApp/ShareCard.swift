import SwiftUI

/// The shareable image. It takes a size only, so no path or project name can end up in it.
struct ShareCard: View {
    let bytes: UInt64

    // "Moved", not "freed": the space comes back only after the Trash is emptied.
    static func sentence(_ bytes: UInt64) -> String {
        "I moved \(AppModel.size(bytes)) of developer clutter to the Trash with Project Purge"
    }

    var body: some View {
        VStack(spacing: 6) {
            Text("I moved")
            Text(AppModel.size(bytes)).font(.system(size: 64, weight: .bold, design: .rounded))
            Text("of developer clutter to the Trash")
            Text("with Project Purge").fontWeight(.semibold).padding(.top, 14)
        }
        .font(.system(size: 20))
        .foregroundStyle(.white)  // fixed colors: the pasted image must not follow dark mode
        .frame(width: 480, height: 252)
        .background(Color(red: 0.11, green: 0.12, blue: 0.16))
    }

    @MainActor func image() -> NSImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 2.5  // 1200 × 630, the usual link-preview size
        return renderer.nsImage
    }
}

struct ShareCardOffer: View {
    let bytes: UInt64
    @Binding var copied: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShareCard(bytes: bytes)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ShareCard.sentence(bytes))
            Button(copied ? "Copied" : "Copy Image") {
                guard let image = ShareCard(bytes: bytes).image() else { return }
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.writeObjects([image])
            }
        }
    }
}
