import SwiftUI
import AppKit
import AuthenticationServices

// MARK: - Navigation

enum MainTab: String, CaseIterable, Identifiable {
    case reader, books, readings
    var id: String { rawValue }
    var title: String {
        switch self { case .reader: return "Reader"; case .books: return "Books"; case .readings: return "Readings" }
    }
    var symbol: String {
        switch self { case .reader: return "text.book.closed"; case .books: return "books.vertical"; case .readings: return "doc.text" }
    }
}

@MainActor
final class Navigation: ObservableObject {
    static let shared = Navigation()
    @Published var tab: MainTab = .reader
    /// Rows selected in the sidebar (⌘-click selects several).
    @Published var selection: Set<UUID> = []
    /// The reading shown on the Readings tab.
    @Published var viewingID: UUID?
    /// The book shown on the Books tab (nil = the whole shelf).
    @Published var bookID: UUID?
    /// Showing the "new reading" page on the Reader tab.
    @Published var composing = false
    @Published var search = ""
    @Published var sidebarVisible = true
    /// Bumped by ⌘⌫ / Edit → Delete; the sidebar removes whatever is selected.
    @Published var deleteRequest = 0

    var showingShelf: Bool { tab == .books && bookID == nil }

    func compose() {
        tab = .reader
        selection = []
        composing = true
    }

    /// Show what's being read in the Reader.
    func show(_ id: UUID?) {
        guard id != nil else { return }
        composing = false
        tab = .reader
    }

    func showShelf() {
        tab = .books
        bookID = nil
        selection = []
    }

    func showBook(_ id: UUID) {
        tab = .books
        bookID = id
        selection = [id]
    }
}

// MARK: - Window

/// The normal app window. While it's open Lark shows in the Dock; close it and Lark lives in the menu bar.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var chrome: TrafficLights?

    func show(composing: Bool = false) {
        if composing { Navigation.shared.compose() }
        if window == nil {
            let state = AppState.shared
            let root = MainView()
                .environmentObject(state)
                .environmentObject(state.settings)
                .environmentObject(state.player)
                .environmentObject(state.library)
                .environmentObject(BookStore.shared)
                .environmentObject(Navigation.shared)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Canto"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.contentView = NSHostingView(rootView: root)
            w.minSize = NSSize(width: 860, height: 560)
            w.isReleasedWhenClosed = false
            w.setFrameAutosaveName("LarkMainV4")
            if !w.setFrameUsingName("LarkMainV4") { w.center() }
            w.delegate = self
            window = w
            chrome = TrafficLights(window: w)
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    var isVisible: Bool { window?.isVisible == true && window?.isMiniaturized == false }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

/// Larger close / minimise / zoom buttons, centred in Lark's top bar.
@MainActor
final class TrafficLights: NSObject {
    static let left: CGFloat = 18
    static let scale: CGFloat = 1.25
    static let spacing: CGFloat = 26
    private weak var window: NSWindow?
    private var baseSize: NSSize?
    private var observers: [NSObjectProtocol] = []
    private var applying = false

    init(window: NSWindow) {
        self.window = window
        super.init()
        let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                                          NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification,
                                          NSWindow.didResignKeyNotification, NSWindow.didUpdateNotification]
        for n in names {
            observers.append(NotificationCenter.default.addObserver(forName: n, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.apply() }
            })
        }
        apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.apply() }
    }

    func apply() {
        guard !applying, let w = window, !w.styleMask.contains(.fullScreen),
              let close = w.standardWindowButton(.closeButton),
              let titlebar = close.superview, let container = titlebar.superview else { return }
        applying = true
        defer { applying = false }
        if baseSize == nil { baseSize = close.bounds.size }
        let base = baseSize!
        let size = NSSize(width: (base.width * Self.scale).rounded(), height: (base.height * Self.scale).rounded())
        let centerY = TopBar.height / 2
        let height = centerY + size.height / 2 + 8
        let width = Self.left + 2 * Self.spacing + size.width + 10
        var f = container.frame
        if abs(f.height - height) > 0.5 || abs(f.width - width) > 0.5 || abs(f.origin.y - (w.frame.height - height)) > 0.5 {
            f.origin = CGPoint(x: 0, y: w.frame.height - height)
            f.size = NSSize(width: width, height: height)
            container.frame = f
            titlebar.frame = container.bounds
        }
        for (i, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
            guard let b = w.standardWindowButton(type) else { continue }
            let target = NSRect(x: Self.left + CGFloat(i) * Self.spacing,
                                y: (titlebar.bounds.height - centerY - size.height / 2).rounded(),
                                width: size.width, height: size.height)
            if b.frame != target { b.frame = target }
            let bounds = NSRect(origin: .zero, size: base)
            if b.bounds != bounds { b.bounds = bounds }
        }
    }
}

/// Lets an empty area drag the window (used behind the top bar). Double-click zooms, like a title bar.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}
}

// MARK: - Layout

struct MainView: View {
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var nav: Navigation
    @AppStorage("lark.sidebarWidth") private var sidebarWidth: Double = 272

    var body: some View {
        let accent = Accent.color(settings.accent)
        VStack(spacing: 0) {
            TopBar()
            HStack(spacing: 0) {
                if nav.sidebarVisible {
                    Sidebar()
                        .frame(width: sidebarWidth)
                        .background(Palette.sidebar)
                        .overlay(alignment: .trailing) { ResizeHandle(width: $sidebarWidth) }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                DetailPane()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.paper)
            }
            TransportBar()
        }
        .background(Palette.paper)
        .ignoresSafeArea()
        .tint(accent)
        .accentColor(accent)
        .animation(.easeInOut(duration: 0.22), value: nav.sidebarVisible)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            BookImport.load(providers)
            nav.showShelf()
            return true
        }
    }
}

/// Drag the sidebar's right edge to resize it.
private struct ResizeHandle: View {
    @Binding var width: Double
    @State private var start: Double?
    @State private var hover = false

    var body: some View {
        Rectangle()
            .fill(hover || start != nil ? Color.accentColor.opacity(0.6) : Palette.hairline)
            .frame(width: hover || start != nil ? 2 : 1)
            .frame(width: 8)
            .contentShape(Rectangle())
            .onHover { h in
                hover = h
                if h { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if start == nil { start = width }
                    width = min(420, max(220, (start ?? width) + v.translation.width))
                }
                .onEnded { _ in start = nil })
            .offset(x: 4)
    }
}

// MARK: - Top bar

struct TopBar: View {
    static let height: CGFloat = 56
    @EnvironmentObject var nav: Navigation
    @State private var showProfile = false
    @State private var searchOpen = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack {
            WindowDragArea()

            HStack(spacing: 10) {
                // Room for the (larger) close / minimise / zoom buttons.
                Color.clear.frame(width: TrafficLights.left + 2 * TrafficLights.spacing + 22, height: 1)
                BarIcon(symbol: "sidebar.left", help: nav.sidebarVisible ? "Hide sidebar" : "Show sidebar") {
                    nav.sidebarVisible.toggle()
                }
                Spacer(minLength: 12)
                TabSwitcher(selection: $nav.tab).layoutPriority(2)
                Spacer(minLength: 12)
                // Full search field when there's room; a magnifying glass that expands when there isn't.
                ViewThatFits(in: .horizontal) {
                    searchField(width: 190)
                    if searchOpen || !nav.search.isEmpty {
                        searchField(width: 150)
                    } else {
                        BarIcon(symbol: "magnifyingglass", help: "Search") {
                            searchOpen = true
                            DispatchQueue.main.async { searchFocused = true }
                        }
                    }
                }

                Menu {
                    Button("New Reading") { nav.compose() }
                    Button("Add Books…") { BookImport.choose() }
                } label: {
                    Image(systemName: "plus").font(.system(size: 14, weight: .medium))
                        .frame(width: 32, height: 30)
                        .background(Circle().fill(Palette.wash))
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("New reading or add books")

                BarIcon(symbol: "gearshape", help: "Settings  ⌘,") { AppDelegate.openSettings() }

                Button { showProfile.toggle() } label: { Avatar(size: 30) }
                    .buttonStyle(.plain)
                    .help("Your profile")
                    .popover(isPresented: $showProfile, arrowEdge: .bottom) { ProfileCard() }
            }
            .padding(.trailing, 16)
        }
        .frame(height: Self.height)
        .background(Palette.sidebar.opacity(0.5))
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
        .onChange(of: searchFocused) { _, f in if !f && nav.search.isEmpty { searchOpen = false } }
    }

    private func searchField(width: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
            TextField("Search", text: $nav.search).textFieldStyle(.plain).font(.system(size: 13))
                .focused($searchFocused)
            if !nav.search.isEmpty {
                Button { nav.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 11).frame(width: width, height: 30)
        .background(Capsule().fill(Palette.wash))
        .overlay(Capsule().strokeBorder(searchFocused ? Color.accentColor.opacity(0.6) : Palette.hairline, lineWidth: 1))
    }
}

/// The three main sections as one sliding pill.
private struct TabSwitcher: View {
    @Binding var selection: MainTab
    @Namespace private var ns
    @State private var hovered: MainTab?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MainTab.allCases) { tab in
                let on = tab == selection
                Button {
                    withAnimation(.spring(duration: 0.3, bounce: 0.2)) { selection = tab }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.symbol).font(.system(size: 12, weight: .medium))
                        Text(tab.title).font(.system(size: 13, weight: on ? .semibold : .medium))
                    }
                    .padding(.horizontal, 15).frame(height: 30)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .background {
                        if on {
                            Capsule().fill(Color.primary.opacity(0.13))
                                .matchedGeometryEffect(id: "tab", in: ns)
                        } else if hovered == tab {
                            Capsule().fill(Palette.wash)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressScale())
                .onHover { h in hovered = h ? tab : (hovered == tab ? nil : hovered) }
            }
        }
        .padding(3)
        .background(Capsule().fill(Palette.wash))
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
        .fixedSize()
    }
}

private struct BarIcon: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(hover ? Color.primary : Color.secondary)
                .frame(width: 32, height: 30)
                .background(Circle().fill(hover ? Palette.wash : .clear))
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .onHover { hover = $0 }
        .help(help)
    }
}

/// Your initials, from your Mac account name.
struct Avatar: View {
    /// Your Mac account name (LARK_DISPLAY_NAME overrides it, e.g. for screenshots).
    static var name: String { ProcessInfo.processInfo.environment["LARK_DISPLAY_NAME"] ?? NSFullUserName() }
    var size: CGFloat = 30
    var body: some View {
        let initials = Avatar.name.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
        Text(initials.isEmpty ? "?" : initials.uppercased())
            .font(.system(size: size * 0.38, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.6)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing)))
    }
}

/// Your account: Sign in with Apple, sync status, and how your data is protected.
private struct ProfileCard: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var books: BookStore
    @ObservedObject private var account = Account.shared
    @ObservedObject private var sync = CloudSync.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Avatar(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(account.displayName ?? Avatar.name).font(.system(size: 14, weight: .semibold))
                    Text(account.isSignedIn ? "Signed in with Apple" : "This Mac only").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }

            switch account.status {
            case .notConfigured:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Sign in with Apple isn't set up yet", systemImage: "person.crop.circle.badge.exclamationmark")
                        .font(.system(size: 12, weight: .medium))
                    Text("It switches on once Canto is signed with an Apple Developer account (see Release.md).")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            case .signedOut, .failed, .signingIn:
                VStack(alignment: .leading, spacing: 8) {
                    SignInWithAppleButton(.signIn) { req in
                        req.requestedScopes = [.fullName]
                    } onCompletion: { result in
                        account.handle(result)
                    }
                    .signInWithAppleButtonStyle(.white)
                    .frame(height: 34)
                    Text("Sync your library between your Macs through your own iCloud, end-to-end encrypted.")
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if case .failed(let msg) = account.status {
                        Text(msg).font(.system(size: 11)).foregroundStyle(.red)
                    }
                }
            case .signedIn:
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        if sync.syncing { ProgressView().controlSize(.mini) } else { Image(systemName: "icloud").foregroundStyle(.secondary) }
                        Text(sync.syncing ? "Syncing…" : (sync.lastSync.map { "Synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet"))
                            .font(.system(size: 12))
                        Spacer()
                        Button("Sync Now") { Task { await sync.syncNow() } }.buttonStyle(QuietButtonStyle()).disabled(sync.syncing)
                    }
                    if let e = sync.lastError { Text(e).font(.system(size: 11)).foregroundStyle(.orange) }
                    Button("Sign Out") { account.signOut() }.buttonStyle(QuietButtonStyle()).padding(.leading, -8)
                }
            }

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Label("\(books.books.count) book\(books.books.count == 1 ? "" : "s") · \(library.items.count) reading\(library.items.count == 1 ? "" : "s")", systemImage: "books.vertical")
                Label(SecureStore.isAvailable ? "Library encrypted on this Mac" : "Secure storage locked",
                      systemImage: SecureStore.isAvailable ? "lock.fill" : "lock.slash")
                Label(account.isSignedIn ? "iCloud sync is end-to-end encrypted" : "Nothing leaves this Mac",
                      systemImage: account.isSignedIn ? "lock.icloud" : "desktopcomputer")
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            Button("Settings…") { AppDelegate.openSettings() }.buttonStyle(.lark)
        }
        .padding(18)
        .frame(width: 300)
    }
}

// MARK: - Detail

struct DetailPane: View {
    @EnvironmentObject var nav: Navigation
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: Library

    var body: some View {
        Group {
            switch nav.tab {
            case .reader:
                if !nav.composing, let item = state.current {
                    ReaderView(item: item).id(item.id)
                } else {
                    NewReadingView()
                }
            case .books:
                if let bid = nav.bookID { BookDetailView(bookID: bid).id(bid) } else { BookshelfView() }
            case .readings:
                if let item = library.item(nav.viewingID) {
                    ReaderView(item: item).id(item.id)
                } else {
                    ReadingsEmpty()
                }
            }
        }
    }
}

private struct ReadingsEmpty: View {
    @EnvironmentObject var nav: Navigation
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text").font(.system(size: 34, weight: .light)).foregroundStyle(.tertiary)
            Text("Pick a reading from the list").font(.system(size: 15, weight: .medium))
            Text("Web pages, selections and pasted text you've listened to are kept here.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Button("New Reading") { nav.compose() }.buttonStyle(.larkPrimary).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject var nav: Navigation
    @EnvironmentObject var state: AppState
    @EnvironmentObject var library: Library
    @EnvironmentObject var books: BookStore
    @EnvironmentObject var player: SpeechPlayer
    @State private var pendingBookRemoval: Set<UUID>?
    @State private var confirmClearAll = false

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    switch nav.tab {
                    case .reader: readerList
                    case .books: booksList
                    case .readings: readingsList
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
            footer
        }
        .onChange(of: nav.deleteRequest) { _, _ in deleteSelection() }
        .confirmationDialog("Remove these books?", isPresented: Binding(get: { pendingBookRemoval != nil },
                                                                         set: { if !$0 { pendingBookRemoval = nil } })) {
            Button("Remove", role: .destructive) {
                if let ids = pendingBookRemoval {
                    if let cur = state.current?.bookID, ids.contains(cur) { state.player.stop() }
                    books.remove(ids)
                    nav.showShelf()
                }
                pendingBookRemoval = nil
            }
        } message: { Text("The books and your place in them are removed from Canto. Your original EPUB files aren't touched.") }
        .confirmationDialog("Remove all readings?", isPresented: $confirmClearAll) {
            Button("Remove All", role: .destructive) { library.clearAll(); nav.selection = []; nav.viewingID = nil }
        } message: { Text("This removes every saved reading and your place in each. It can't be undone.") }
    }

    // MARK: Lists

    @ViewBuilder private var readerList: some View {
        if let cur = state.current {
            SectionHeader(title: "Now Reading")
            RowContent(title: cur.title, subtitle: cur.source, leading: AnyView(leadingArt(for: cur)),
                       playing: player.state == .playing || player.state == .loading)
                .padding(.horizontal, 10)
            if let bid = cur.bookID, let book = books.book(bid) {
                SectionHeader(title: "Chapters", trailing: "\(book.chapters.count)")
                ForEach(chapterWindow(book), id: \.self) { i in
                    SidebarRow(selected: i == cur.bookChapter, action: { state.playBook(bid, chapter: i, passage: 0) }) {
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
                                .frame(width: 34, alignment: .trailing)
                            Text(book.chapters[i].title).font(.system(size: 12.5)).lineLimit(1)
                            Spacer(minLength: 0)
                            if book.finishedChapters.contains(i) {
                                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                            }
                        }
                        .frame(height: 30)
                    }
                }
            } else if !player.chunks.isEmpty {
                SectionHeader(title: "Passages", trailing: "\(player.chunks.count)")
                ForEach(Array(player.chunks.enumerated()), id: \.offset) { i, chunk in
                    SidebarRow(selected: i == player.index, action: { state.play(cur, from: i) }) {
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(i + 1)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
                                .frame(width: 26, alignment: .trailing)
                            Text(chunk).font(.system(size: 12))
                                .foregroundStyle(i < player.index ? Color.secondary.opacity(0.6) : Color.secondary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        } else {
            EmptyHint(symbol: "text.book.closed", text: "Nothing playing yet. Start a new reading, or open a book.")
        }
    }

    /// Up to 200 chapters around where you are (long web novels have thousands).
    private func chapterWindow(_ book: Book) -> [Int] {
        let c = state.current?.bookChapter ?? book.chapterIndex
        let lo = max(0, c - 20), hi = min(book.chapters.count, lo + 200)
        return Array(lo..<hi)
    }

    @ViewBuilder private var booksList: some View {
        let shelf = books.books.filter { nav.search.isEmpty || $0.title.localizedCaseInsensitiveContains(nav.search) || $0.author.localizedCaseInsensitiveContains(nav.search) }
        SidebarRow(selected: nav.showingShelf, action: { nav.showShelf() }) {
            RowContent(title: "All Books", subtitle: "\(books.books.count) book\(books.books.count == 1 ? "" : "s")",
                       leading: AnyView(Image(systemName: "books.vertical.fill").font(.system(size: 15))
                        .foregroundStyle(Color.accentColor).frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Palette.wash))))
        }
        if !shelf.isEmpty { SectionHeader(title: "Your Books") }
        ForEach(shelf) { b in
            SidebarRow(selected: nav.selection.contains(b.id), action: { select(b.id) { nav.showBook(b.id) } }) {
                RowContent(title: b.title,
                           subtitle: b.started ? "Chapter \(b.chapterIndex + 1) of \(b.chapters.count)" : b.author,
                           leading: AnyView(BookCover(book: b, width: 28)),
                           playing: state.current?.bookID == b.id)
            }
            .contextMenu {
                Button(b.started ? "Continue Listening" : "Start Listening") { state.playBook(b.id, chapter: b.chapterIndex); nav.tab = .reader }
                Button("Look Up Book Info Again") { Task { await books.lookUp(b.id) } }
                Divider()
                Button("Remove Book…", role: .destructive) { pendingBookRemoval = nav.selection.contains(b.id) ? bookSelection : [b.id] }
            }
        }
        ForEach(books.importing, id: \.self) { name in
            HStack(spacing: 11) {
                ProgressView().controlSize(.small).frame(width: 30)
                Text("Adding \(name)…").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 10).frame(height: 46)
        }
    }

    @ViewBuilder private var readingsList: some View {
        let items = library.items.filter { nav.search.isEmpty || $0.title.localizedCaseInsensitiveContains(nav.search) || $0.source.localizedCaseInsensitiveContains(nav.search) }
        if items.isEmpty {
            EmptyHint(symbol: "doc.text", text: nav.search.isEmpty ? "Readings you listen to appear here." : "No matches.")
        }
        ForEach(items) { item in
            SidebarRow(selected: nav.selection.contains(item.id), action: {
                select(item.id) { nav.viewingID = item.id }
            }) {
                RowContent(title: item.title,
                           subtitle: "\(item.source) · \(item.isFinished ? "Finished" : (item.position == 0 ? "New" : "\(Int(item.progress * 100))%"))",
                           leading: AnyView(Image(systemName: item.url != nil ? "globe" : "doc.plaintext")
                            .font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Palette.wash))),
                           playing: state.current?.id == item.id)
                    .opacity(item.isFinished ? 0.6 : 1)
            }
            .contextMenu {
                Button("Play") { state.resume(item); nav.tab = .reader }
                Button("Play from the Start") { state.play(item, from: 0); nav.tab = .reader }
                if let u = item.url, let url = URL(string: u) { Button("Open Page in Browser") { NSWorkspace.shared.open(url) } }
                Divider()
                Button(item.isFinished ? "Mark as Unread" : "Mark as Finished") { library.markFinished([item.id], !item.isFinished) }
                Button("Remove", role: .destructive) { remove(nav.selection.contains(item.id) ? nav.selection : [item.id]) }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                if nav.tab == .books { BookImport.choose() } else { nav.compose() }
            } label: {
                Label(nav.tab == .books ? "Add Books" : "New Reading", systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.wash))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScale())

            Menu {
                Button("Remove Finished Readings") { library.clearFinished(); nav.selection = [] }
                    .disabled(!library.items.contains { $0.isFinished })
                Button("Remove All Readings…", role: .destructive) { confirmClearAll = true }
                    .disabled(library.items.isEmpty)
                Divider()
                Button("Library Settings…") { AppDelegate.openSettings(tab: 2) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Palette.wash))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Clean up and library settings")
        }
        .padding(12)
        .overlay(alignment: .top) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    // MARK: Selection & removal

    private var bookSelection: Set<UUID> { Set(nav.selection.filter { books.book($0) != nil }) }

    /// Click selects one; ⌘-click adds or removes from the selection.
    private func select(_ id: UUID, open: () -> Void) {
        if NSEvent.modifierFlags.contains(.command) {
            if nav.selection.contains(id) { nav.selection.remove(id) } else { nav.selection.insert(id) }
        } else {
            nav.selection = [id]
            open()
        }
    }

    private func deleteSelection() {
        let bookIDs = bookSelection
        if !bookIDs.isEmpty { pendingBookRemoval = bookIDs }
        remove(nav.selection.subtracting(bookIDs))
    }

    private func remove(_ ids: Set<UUID>) {
        let ids = Set(ids.filter { library.item($0) != nil })
        guard !ids.isEmpty else { return }
        if let cur = state.current?.id, ids.contains(cur) { state.player.stop() }
        library.remove(ids)
        nav.selection.subtract(ids)
        if let v = nav.viewingID, ids.contains(v) { nav.viewingID = nil }
    }

    @ViewBuilder private func leadingArt(for item: ReadingItem) -> some View {
        if let bid = item.bookID, let b = books.book(bid) { BookCover(book: b, width: 28) } else { LarkMark(size: 30) }
    }
}

private struct SectionHeader: View {
    let title: String
    var trailing: String? = nil
    var body: some View {
        HStack {
            Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.9)
            Spacer()
            if let trailing { Text(trailing).font(.system(size: 10.5).monospacedDigit()) }
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 10)
        .padding(.top, 16).padding(.bottom, 6)
    }
}

/// One sidebar row: consistent padding, rounded hover and selection.
private struct SidebarRow<Content: View>: View {
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            content
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.22) : (hover ? Palette.wash : .clear)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

private struct RowContent: View {
    let title: String
    let subtitle: String
    let leading: AnyView
    var playing = false

    var body: some View {
        HStack(spacing: 11) {
            leading.frame(width: 30, height: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if playing { PlayingBars() }
        }
        .frame(minHeight: 46)
    }
}

private struct EmptyHint: View {
    let symbol: String
    let text: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 22, weight: .light)).foregroundStyle(.tertiary)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40).padding(.horizontal, 16)
    }
}
