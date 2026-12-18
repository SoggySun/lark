import SwiftUI
import UniformTypeIdentifiers

@main
struct LarkPhoneApp: App {
    @StateObject private var state = PhoneState.shared
    @Environment(\.scenePhase) private var phase

    init() {
        // Apple Books sets its titles in New York, the system serif.
        func serif(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
            let d = UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor.withDesign(.serif) ?? UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
            return UIFont(descriptor: d, size: size)
        }
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: serif(36, .bold)]
        UINavigationBar.appearance().titleTextAttributes = [.font: serif(17, .semibold)]
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(state.settings)
                .environmentObject(state.player)
                .environmentObject(state.library)
                .environmentObject(state.books)
                .tint(Pal.accent)
                .task { await openShared() }
                .onChange(of: phase) { _, p in if p == .active { Task { await openShared() } } }
                .onOpenURL { url in if url.pathExtension.lowercased() == "epub" { importCopies([url], into: state.books) } }
        }
    }

    /// A page shared from Safari starts reading right away.
    private func openShared() async {
        await state.importInbox()
        if state.player.state != .idle, state.current != nil, !state.playerPresented { state.playerPresented = true }
    }
}

enum AppTab: Hashable { case home, books, readings, settings, search }

private struct SelectTabKey: EnvironmentKey { static let defaultValue: (AppTab) -> Void = { _ in } }
extension EnvironmentValues { var selectTab: (AppTab) -> Void { get { self[SelectTabKey.self] } set { self[SelectTabKey.self] = newValue } } }

struct RootView: View {
    @EnvironmentObject private var state: PhoneState
    @State private var tab: AppTab = .home
    @State private var query = ""
    @Namespace private var zoom

    var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                NavigationStack { HomeView() }
            }
            Tab("Library", systemImage: "books.vertical.fill", value: AppTab.books) {
                NavigationStack { BooksView() }
            }
            Tab("Readings", systemImage: "text.book.closed.fill", value: AppTab.readings) {
                NavigationStack { ReadingsView() }
            }
            Tab("Settings", systemImage: "gear", value: AppTab.settings) { SettingsView() }
            Tab(value: AppTab.search, role: .search) {
                NavigationStack { SearchView(query: $query) }
            }
        }
        // Scrolling down tucks the tab bar away and the player slides into it, like Music.
        .environment(\.selectTab, { tab = $0 })
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: state.current != nil) {
            MiniPlayer(zoom: zoom)
        }
        .fullScreenCover(isPresented: $state.playerPresented) {
            NowReadingView()
                .navigationTransition(.zoom(sourceID: "player", in: zoom))
        }
    }
}

/// Picks an EPUB with the Files app and adds it to the bookshelf.
struct EPUBImporter: ViewModifier {
    @Binding var isPresented: Bool
    @EnvironmentObject private var books: BookStore

    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $isPresented, allowedContentTypes: [UTType(filenameExtension: "epub") ?? .data],
                             allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            importCopies(urls, into: books)
        }
    }
}
extension View { func epubImporter(_ on: Binding<Bool>) -> some View { modifier(EPUBImporter(isPresented: on)) } }

/// Files from outside the app need permission while we copy them in; the copy is what gets unpacked.
@MainActor func importCopies(_ urls: [URL], into books: BookStore) {
    let copies: [URL] = urls.compactMap { url in
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
        return (try? FileManager.default.copyItem(at: url, to: dest)) != nil ? dest : nil
    }
    books.importEPUBs(copies)
}

/// The round + above the tab bar: read a link, read copied text, or add an EPUB.
struct AddButton: ViewModifier {
    @EnvironmentObject private var state: PhoneState
    @State private var showImporter = false
    @State private var askLink = false
    @State private var link = ""

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, alignment: .trailing) {
                Menu {
                    Button { askLink = true } label: { Label("Read a link…", systemImage: "link") }
                    Button { Task { await state.readText(UIPasteboard.general.string ?? "", source: "Clipboard"); state.playerPresented = true } } label: {
                        Label("Read copied text", systemImage: "doc.on.clipboard")
                    }
                    Button { showImporter = true } label: { Label("Add an EPUB…", systemImage: "book.closed") }
                } label: {
                    Image(systemName: "plus").font(.title3.weight(.bold)).foregroundStyle(Pal.paper)
                        .frame(width: 48, height: 48).background(Circle().fill(Pal.ink)).shadow(color: Pal.glow.opacity(0.35), radius: 16)
                }
                .accessibilityLabel("Add")
                .padding(.trailing, 18).padding(.bottom, 6)
            }
            .epubImporter($showImporter)
            .alert("Read a link", isPresented: $askLink) {
                TextField("https://…", text: $link).textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
                Button("Read") { let l = link; link = ""; Task { await state.readURL(l); if state.current != nil { state.playerPresented = true } } }
                Button("Cancel", role: .cancel) { link = "" }
            } message: { Text("Paste the address of a chapter or an article.") }
    }
}
extension View { func addButton() -> some View { modifier(AddButton()) } }
