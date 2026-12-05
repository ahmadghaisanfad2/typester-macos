import AppKit
import SwiftUI
import TypesterCore

/// A draggable app-bundle tile for granting Accessibility permission.
///
/// Dropping the tile on Privacy & Security → Accessibility adds Alir and
/// switches it on, so the user never has to hunt for the app with the plus
/// button.
struct DraggableAppIconTile: View {
    /// Edge length of the tile.
    var size: CGFloat = 46
    /// Marching dashed outline that invites a drag (the prominent onboarding tile).
    var invitesDrag = false

    @State private var hovering = false
    @State private var dashPhase: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Real `.app` bundles can be dropped onto System Settings. A `swift run`
    /// binary has no bundle URL worth dragging.
    private var appBundleURL: URL? {
        AlirAppIcon.runsFromAppBundle ? Bundle.main.bundleURL : nil
    }

    private var radius: CGFloat { size * 0.24 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Codex.surface)
                .shadow(color: .black.opacity(hovering ? 0.16 : 0.08), radius: hovering ? 10 : 5, y: hovering ? 4 : 2)

            if invitesDrag {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(
                        Codex.accent.opacity(0.7),
                        style: StrokeStyle(lineWidth: 1.4, dash: [5, 4], dashPhase: dashPhase)
                    )
                    .padding(1)
            } else {
                HairlineBorder(cornerRadius: radius, color: Codex.cardBorder)
            }

            Image(nsImage: AlirAppIcon.image)
                .resizable()
                .interpolation(.high)
                .frame(width: size * 0.78, height: size * 0.78)
                .opacity(appBundleURL == nil ? 0.55 : 1)
        }
        .frame(width: size, height: size)
        .scaleEffect(hovering && appBundleURL != nil ? 1.04 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovering)
        .overlay {
            if let appBundleURL {
                AppBundleDragSource(bundleURL: appBundleURL)
            } else {
                Color.clear
                    .contentShape(Rectangle())
                    .help("Install \(AppBrand.bundleFileName) to drag it into Accessibility")
            }
        }
        .onHover { hovering = $0 }
        .onAppear {
            guard invitesDrag, !reduceMotion, OnboardingDebug.frozenAnimationTime == nil else { return }
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                dashPhase = -18
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(AppBrand.name) app icon")
        .accessibilityHint("Drag into the Accessibility list in System Settings to allow \(AppBrand.name).")
    }
}

/// AppKit drag source overlaid on the tile.
///
/// SwiftUI's `.onDrag` can only vend `NSItemProvider` data, and the previous
/// implementation (`NSItemProvider(contentsOf:)`) asked macOS to copy the
/// whole `.app` bundle into a temporary directory before the drop target
/// could read it — so the Accessibility entry appeared late or never, and
/// TCC could end up pointing at the temp copy instead of the installed app.
///
/// An AppKit dragging session instead hands over the real bundle URL
/// instantly, carrying the same pasteboard types a Finder drag does
/// (`public.file-url` plus the legacy `NSFilenamesPboardType`), which the
/// System Settings permission lists accept in place.
private final class AppBundleDragSourceView: NSView, NSPasteboardItemDataProvider, NSDraggingSource {
    private static let filenamesType = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    private let bundleURL: URL

    init(bundleURL: URL) {
        self.bundleURL = bundleURL
        super.init(frame: .zero)
        toolTip = "Drag me into the Accessibility list"
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        let item = NSPasteboardItem()
        item.setDataProvider(self, forTypes: [.fileURL, Self.filenamesType])

        let dragItem = NSDraggingItem(pasteboardWriter: item)
        dragItem.setDraggingFrame(bounds, contents: dragImage)

        let session = beginDraggingSession(with: [dragItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func pasteboard(
        _ pasteboard: NSPasteboard?,
        item: NSPasteboardItem,
        provideDataForType type: NSPasteboard.PasteboardType
    ) {
        switch type {
        case .fileURL:
            item.setData(bundleURL.dataRepresentation, forType: type)
        case Self.filenamesType:
            item.setPropertyList([bundleURL.path], forType: type)
        default:
            break
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    private var dragImage: NSImage {
        let icon = NSWorkspace.shared.icon(forFile: bundleURL.path)
        icon.size = bounds.size == .zero ? NSSize(width: 46, height: 46) : bounds.size
        return icon
    }
}

private struct AppBundleDragSource: NSViewRepresentable {
    let bundleURL: URL

    func makeNSView(context: Context) -> AppBundleDragSourceView {
        AppBundleDragSourceView(bundleURL: bundleURL)
    }

    func updateNSView(_ nsView: AppBundleDragSourceView, context: Context) {}
}
