import SwiftUI
import WebKit

struct BrowserPane: View {
    @Environment(Store.self) private var store
    let browser: Browser

    var body: some View {
        VStack(spacing: 0) {
            BrowserBar(browser: browser)
            Rectangle().fill(Theme.divider).frame(height: 1)
            GeometryReader { space in
                let shown = fitted(in: space.size)
                VStack(spacing: 14) {
                    WebStage(browser: browser, awake: browser.rest == .awake, generation: browser.generation, size: shown)
                        .frame(width: shown.width, height: shown.height)
                        .overlay {
                            if let still = browser.still {
                                Image(nsImage: still).resizable().allowsHitTesting(false).accessibilityHidden(true).transition(.opacity)
                            }
                        }
                        .animation(.easeOut(duration: 0.2), value: browser.still == nil)
                        .overlay(alignment: .topLeading) { TargetRing(box: browser.target) }
                        .clipShape(.rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(browser.working ? Theme.accent : Theme.border) }
                    TraceList(trace: browser.trace, working: browser.working)
                }
                .frame(maxWidth: .infinity)
                .padding(12)
            }
        }
        .background(Theme.main)
        .onChange(of: store.windowShown, initial: true) { _, shown in browser.watch(shown) }
        .onDisappear { browser.watch(false) }
    }

    private func fitted(in space: CGSize) -> CGSize {
        let full = browser.size.points
        let scale = max(min(1, (space.width - 24) / full.width, (space.height - 24) / full.height), 0.05)
        return CGSize(width: (full.width * scale).rounded(), height: (full.height * scale).rounded())
    }
}

struct BrowserBar: View {
    @State private var text = ""
    @FocusState private var typing: Bool
    let browser: Browser

    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "chevron.left", help: "Previous page", size: 12, action: browser.back)
                .disabled(!browser.canGoBack)
                .opacity(browser.canGoBack ? 1 : 0.35)
            IconButton(symbol: "chevron.right", help: "Next page", size: 12, action: browser.forward)
                .disabled(!browser.canGoForward)
                .opacity(browser.canGoForward ? 1 : 0.35)
            TextField("Address", text: $text, prompt: Text("Search or type an address"))
                .textFieldStyle(.plain)
                .font(Theme.small)
                .focused($typing)
                .onSubmit {
                    browser.visit(text)
                    typing = false
                }
                .padding(.leading, 12)
                .padding(.trailing, 30)
                .frame(height: 26)
                .background(Theme.code, in: .capsule)
                .overlay(alignment: .trailing) {
                    Button(action: browser.reload) {
                        Image(systemName: browser.loading ? "xmark" : "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 28, height: 26)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(browser.loading ? "Stop loading" : "Reload")
                }
                .padding(.horizontal, 4)
            Menu {
                Picker("Window size", selection: Bindable(browser).size) {
                    ForEach(BrowserSize.allCases) { size in
                        Label("\(size.title), \(Int(size.points.width)) × \(Int(size.points.height))", systemImage: size.symbol).tag(size)
                    }
                }
                .pickerStyle(.inline)
                Button("Open in Your Browser") {
                    if let url = URL(string: browser.address) { NSWorkspace.shared.open(url) }
                }
                .disabled(browser.address.isEmpty)
            } label: {
                Image(systemName: browser.size.symbol).font(.system(size: 13)).frame(width: 28, height: 26).contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(RowButton(radius: 7))
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Window size")
        }
        .padding(.horizontal, 8)
        .frame(height: 38)
        .onAppear { text = browser.address }
        .onChange(of: browser.address) { _, address in if !typing { text = address } }
        .onChange(of: typing) { _, now in if !now { text = browser.address } }
    }
}

struct TargetRing: View {
    let box: CGRect?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let box {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Theme.accent, lineWidth: 2.5)
                    .background(Theme.accent.opacity(0.14), in: .rect(cornerRadius: 6))
                    .frame(width: box.width + 8, height: box.height + 8)
                    .offset(x: box.minX - 4, y: box.minY - 4)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: box)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct TraceList: View {
    let trace: [BrowserTrace]
    let working: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(trace.reversed()) { step in
                    let now = working && step == trace.last
                    HStack(spacing: 8) {
                        ZStack {
                            if now {
                                Spinner()
                            } else {
                                Image(systemName: step.failed ? "xmark" : "checkmark").font(.system(size: 9.5, weight: .semibold))
                            }
                        }
                        .frame(width: 14)
                        Text(step.text).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(step.failed ? Theme.removed : now ? Theme.text : Theme.muted)
                }
            }
            .font(Theme.small)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WebStage: NSViewRepresentable {
    let browser: Browser
    let awake: Bool
    let generation: Int
    let size: CGSize

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ stage: NSView, context: Context) {
        guard awake else { return }
        let web = browser.view()
        if web.superview !== stage {
            stage.subviews.forEach { $0.removeFromSuperview() }
            stage.addSubview(web)
        }
        web.frame = CGRect(origin: .zero, size: size)
        web.pageZoom = size.width / browser.size.points.width
    }

    static func dismantleNSView(_ stage: NSView, coordinator: ()) {
        for case let web as WKWebView in stage.subviews { Browser.detach(web) }
    }
}

struct PaneHandle: View {
    @Binding var width: Double
    let limit: Double
    @State private var start: Double?

    var body: some View {
        Rectangle()
            .fill(Theme.divider)
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { drag in
                                let from = start ?? min(width, limit)
                                start = from
                                width = min(max(from - drag.translation.width, 340), max(limit, 340))
                            }
                            .onEnded { _ in start = nil }
                    )
            }
            .zIndex(1)
    }
}
