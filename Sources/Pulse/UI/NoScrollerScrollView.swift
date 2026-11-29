import AppKit
import SwiftUI

/// A drop-in vertical scroll container with no scroller at all.
///
/// SwiftUI's `ScrollView` keeps its scroll indicator even with
/// `showsIndicators: false` / `.scrollIndicators(.never)` when the system
/// preference is "Show scroll bars: Always". This wrapper hosts the content in
/// an NSScrollView whose scrollers are permanently disabled; the trackpad and
/// mouse wheel still scroll it.
struct NoScrollerScrollView<Content: View>: NSViewRepresentable {
    /// Changing this value scrolls back to the top without destroying and
    /// recreating the NSScrollView. The old implementation used `.id(tab)`
    /// which rebuilt the whole hierarchy (and reset child @State) on every tab
    /// switch.
    var resetToken: Int = 0
    /// True while the document is at (or short enough to fit) the bottom. The
    /// page uses it to hide the scroll fade once there is nothing below.
    @Binding var isAtEnd: Bool
    let content: Content

    init(
        resetToken: Int = 0,
        isAtEnd: Binding<Bool> = .constant(true),
        @ViewBuilder content: () -> Content
    ) {
        self.resetToken = resetToken
        _isAtEnd = isAtEnd
        self.content = content()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .allowed
        scrollView.horizontalScrollElasticity = .none
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        // Do NOT use an autoresizing mask: the view is created while the clip
        // view still has zero width, and `.width` autoresizing adds the whole
        // clip width as a delta when the panel appears (320 -> 640), which drew
        // the content offset to the right.
        let hosting = NSHostingView(rootView: AnyView(content))
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = true
        hosting.frame = NSRect(x: 0, y: 0, width: 320, height: 1)
        scrollView.documentView = hosting
        context.coordinator.hosting = hosting
        context.coordinator.clipView = scrollView.contentView
        context.coordinator.isAtEnd = $isAtEnd
        context.coordinator.lastResetToken = .min

        let coordinator = context.coordinator
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            coordinator,
            selector: #selector(Coordinator.clipBoundsDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        installContent(in: scrollView, coordinator: coordinator, width: 320)
        DispatchQueue.main.async { coordinator.report() }

        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard context.coordinator.hosting != nil else { return }
        context.coordinator.isAtEnd = $isAtEnd
        let clipWidth = nsView.contentView.bounds.width
        installContent(
            in: nsView,
            coordinator: context.coordinator,
            width: clipWidth > 0 ? clipWidth : 320
        )
        DispatchQueue.main.async { context.coordinator.report() }

        if context.coordinator.lastResetToken != resetToken {
            context.coordinator.lastResetToken = resetToken
            context.coordinator.didScrollBottom = false
            DispatchQueue.main.async {
                nsView.contentView.scroll(to: .zero)
                nsView.reflectScrolledClipView(nsView.contentView)
            }
        }

        // Screenshot hook: PULSE_SCROLL_BOTTOM=1 opens long pages at the end
        // so the layout check can see what sits below the fold.
        if !context.coordinator.didScrollBottom,
           ProcessInfo.processInfo.environment["PULSE_SCROLL_BOTTOM"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let clipHeight = nsView.contentView.bounds.height
                let documentHeight = nsView.documentView?.frame.height ?? 0
                guard documentHeight > clipHeight else { return }
                context.coordinator.didScrollBottom = true
                nsView.contentView.scroll(
                    to: NSPoint(x: 0, y: documentHeight - clipHeight)
                )
                nsView.reflectScrolledClipView(nsView.contentView)
            }
        }
    }

    /// Hands the content to the hosting view at a fixed width and learns its
    /// natural height from SwiftUI's own layout.
    ///
    /// Measuring the hosting view's `intrinsicContentSize` here is not usable:
    /// right after `rootView` is set the value still belongs to the previous
    /// layout, and once SwiftUI commits the new layout nothing re-reads it.
    /// Without an exact height the document ends up shorter than its content,
    /// so SwiftUI centers the overflow and clips the first and last cards. The
    /// preference below is reported during layout, so the document frame always
    /// matches the content that was actually laid out.
    private func installContent(
        in scrollView: NSScrollView,
        coordinator: Coordinator,
        width: CGFloat
    ) {
        guard let hosting = coordinator.hosting else { return }
        let measured = MeasuredScrollContent(content: content, width: width) { rawHeight in
            guard rawHeight > 0 else { return }
            let height = ceil(rawHeight)
            if abs(hosting.frame.height - height) > 0.5 {
                hosting.frame.size.height = height
                hosting.needsLayout = true
            }
            DispatchQueue.main.async { coordinator.report() }
        }
        hosting.rootView = AnyView(measured)
    }

    final class Coordinator {
        var hosting: NSHostingView<AnyView>?
        weak var clipView: NSClipView?
        var isAtEnd: Binding<Bool> = .constant(true)
        var lastResetToken: Int = 0
        var didScrollBottom = false

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc func clipBoundsDidChange(_ notification: Notification) {
            report()
        }

        /// Publishes whether the last pixel of the document is visible. Short
        /// pages count as at-end so the fade never covers a card that fits.
        func report() {
            guard let clipView,
                  let documentView = clipView.enclosingScrollView?.documentView else {
                return
            }
            let clipHeight = clipView.bounds.height
            let documentHeight = documentView.frame.height
            let atEnd = documentHeight <= clipHeight + 0.5
                || clipView.bounds.maxY >= documentHeight - 0.5

            guard isAtEnd.wrappedValue != atEnd else { return }
            let binding = isAtEnd
            // Layout and bounds notifications can fire during a SwiftUI update;
            // publish on the next runloop to avoid mutating state mid-layout.
            DispatchQueue.main.async {
                binding.wrappedValue = atEnd
            }
        }
    }
}

private struct ScrollContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Lays the page out at a fixed width without constraining its height, then
/// reports that height once SwiftUI has computed it.
private struct MeasuredScrollContent<Content: View>: View {
    let content: Content
    let width: CGFloat
    let onHeight: (CGFloat) -> Void

    var body: some View {
        content
            .frame(width: width, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { proxy in
                    Color.clear
                        .preference(key: ScrollContentHeightKey.self, value: proxy.size.height)
                }
            )
            .onPreferenceChange(ScrollContentHeightKey.self) { height in
                onHeight(height)
            }
    }
}
