import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Importing

@MainActor
enum BookImport {
    static func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "epub") ?? .data]
        panel.allowsMultipleSelection = true
        panel.message = "Choose EPUB books to add to Canto"
        panel.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            BookStore.shared.importEPUBs(panel.urls)
            Navigation.shared.showShelf()
        }
    }

    static func load(_ providers: [NSItemProvider]) {
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension.lowercased() == "epub" else { return }
                Task { @MainActor in BookStore.shared.importEPUBs([url]) }
            }
        }
    }
}

// MARK: - Covers

/// The book's cover, or a quiet typographic one when the file has none.
struct BookCover: View {
    let book: Book
    var width: CGFloat = 120
    @EnvironmentObject var books: BookStore

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(3, width * 0.035), style: .continuous)
        Group {
            if let img = books.cover(book) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
            } else {
                generated
            }
        }
        .frame(width: width, height: width * 1.5)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.25), radius: width * 0.05, y: width * 0.03)
    }

    private var generated: some View {
        let palettes: [(Color, Color)] = [
            (Color(red: 0.20, green: 0.22, blue: 0.30), Color(red: 0.11, green: 0.12, blue: 0.17)),
            (Color(red: 0.28, green: 0.20, blue: 0.24), Color(red: 0.15, green: 0.10, blue: 0.13)),
            (Color(red: 0.18, green: 0.26, blue: 0.24), Color(red: 0.09, green: 0.14, blue: 0.13)),
            (Color(red: 0.29, green: 0.25, blue: 0.19), Color(red: 0.15, green: 0.13, blue: 0.10)),
        ]
        let p = palettes[book.title.unicodeScalars.reduce(0) { $0 + Int($1.value) } % palettes.count]
        return ZStack(alignment: .topLeading) {
            LinearGradient(colors: [p.0, p.1], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: width * 0.05) {
                Rectangle().fill(Color.white.opacity(0.35)).frame(width: width * 0.18, height: 1)
                Text(book.title)
                    .font(.reading(width * 0.12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(5)
                Spacer()
                Text(book.author)
                    .font(.system(size: width * 0.075, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2)
            }
            .padding(width * 0.1)
        }
    }
}

// MARK: - Bookshelf

struct BookshelfView: View {
    @EnvironmentObject var books: BookStore
    @EnvironmentObject var nav: Navigation
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: Settings
    @AppStorage("lark.bookSort") private var sort = "recent"

    private var sorted: [Book] {
        let list = books.books.filter { nav.search.isEmpty || $0.title.localizedCaseInsensitiveContains(nav.search) || $0.author.localizedCaseInsensitiveContains(nav.search) }
        switch sort {
        case "title": return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case "author": return list.sorted { $0.author.localizedCaseInsensitiveCompare($1.author) == .orderedAscending }
        default: return list.sorted { ($0.lastOpened ?? $0.addedAt) > ($1.lastOpened ?? $1.addedAt) }
        }
    }

    /// The book you were most recently listening to.
    private var continueBook: Book? {
        books.books.filter(\.started).max { ($0.lastOpened ?? .distantPast) < ($1.lastOpened ?? .distantPast) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.section + 6) {
                header

                if let e = books.lastError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
                        Text(e).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Dismiss") { books.lastError = nil }.buttonStyle(QuietButtonStyle())
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Palette.wash))
                }

                if books.books.isEmpty && books.importing.isEmpty {
                    emptyState
                } else {
                    if let b = continueBook, nav.search.isEmpty { ContinueCard(book: b) }

                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text("All Books").font(.system(size: 15, weight: .semibold))
                            Text("\(sorted.count)").font(.system(size: 13)).foregroundStyle(.tertiary)
                            Spacer()
                            PillPicker(selection: $sort, options: [("recent", "Recent"), ("title", "Title"), ("author", "Author")])
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 148, maximum: 176), spacing: 26, alignment: .top)],
                                  alignment: .leading, spacing: 30) {
                            ForEach(sorted) { b in ShelfItem(book: b) }
                            ForEach(books.importing, id: \.self) { name in
                                VStack(alignment: .leading, spacing: 8) {
                                    RoundedRectangle(cornerRadius: 6).fill(Palette.wash)
                                        .aspectRatio(2 / 3, contentMode: .fit)
                                        .overlay(ProgressView().controlSize(.small))
                                    Text(name).font(.system(size: 12, weight: .medium)).lineLimit(2).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.gutter).padding(.top, Spacing.top).padding(.bottom, Spacing.bottom)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Books").font(.reading(30, weight: .semibold)).tracking(-0.3)
                Text(summary).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            Spacer()
            Button { BookImport.choose() } label: { Label("Add Books", systemImage: "plus") }
                .buttonStyle(.larkPrimaryLarge)
        }
    }

    private var summary: String {
        let n = books.books.count
        guard n > 0 else { return "Add EPUB files and Canto reads them to you, chapter by chapter." }
        let hours = Double(books.books.reduce(0) { $0 + $1.wordCount }) / (165 * settings.speed * 60)
        let h = max(1, Int(hours.rounded()))
        return "\(n) book\(n == 1 ? "" : "s") · about \(h.formatted()) hour\(h == 1 ? "" : "s") of listening"
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical").font(.system(size: 36, weight: .light)).foregroundStyle(.tertiary)
            Text("Drop EPUB files here").font(.system(size: 16, weight: .semibold))
            Text("Canto finds out what each book is (author, first release, genres and length) and keeps your place.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
            Button { BookImport.choose() } label: { Label("Choose Files…", systemImage: "plus") }
                .buttonStyle(.larkPrimary).padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 90)
        .background(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [6, 6])))
    }
}

/// The book you were listening to, big and front-and-centre.
private struct ContinueCard: View {
    let book: Book
    @EnvironmentObject var state: AppState
    @EnvironmentObject var nav: Navigation

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            BookCover(book: book, width: 104)
            VStack(alignment: .leading, spacing: 8) {
                Text("CONTINUE LISTENING").font(.system(size: 10.5, weight: .semibold)).tracking(1.1).foregroundStyle(Color.accentColor)
                Text(book.title).font(.reading(22, weight: .semibold)).lineLimit(2)
                Text(book.author).font(.system(size: 13)).foregroundStyle(.secondary)
                let ch = min(book.chapterIndex, max(0, book.chapters.count - 1))
                Text("Chapter \(ch + 1) of \(book.chapters.count.formatted())\(book.chapters.indices.contains(ch) ? " · " + book.chapters[ch].title : "")")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 10) {
                    GeometryReader { g in
                        Capsule().fill(Palette.hairline.opacity(1.5)).overlay(alignment: .leading) {
                            Capsule().fill(Color.accentColor).frame(width: max(4, g.size.width * book.progress))
                        }
                    }
                    .frame(width: 220, height: 4)
                    Text("\(Int(book.progress * 100))%").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button {
                        state.playBook(book.id, chapter: book.chapterIndex)
                        nav.tab = .reader
                    } label: { Label("Continue", systemImage: "play.fill") }
                        .buttonStyle(.larkPrimary)
                    Button("Details") { nav.showBook(book.id) }.buttonStyle(QuietButtonStyle())
                }
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.wash))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
    }
}

private struct ShelfItem: View {
    let book: Book
    @EnvironmentObject var nav: Navigation
    @State private var hover = false

    var body: some View {
        Button { nav.showBook(book.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                BookCover(book: book, width: 150)
                    .scaleEffect(hover ? 1.03 : 1)
                    .animation(.spring(duration: 0.25), value: hover)
                VStack(alignment: .leading, spacing: 2) {
                    Text(book.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                    Text(book.author).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                if book.started {
                    GeometryReader { g in
                        Capsule().fill(Palette.hairline).overlay(alignment: .leading) {
                            Capsule().fill(Color.accentColor).frame(width: max(3, g.size.width * book.progress))
                        }
                    }
                    .frame(width: 150, height: 3)
                }
            }
            .frame(width: 150, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

// MARK: - Book page

struct BookDetailView: View {
    let bookID: UUID
    @EnvironmentObject var books: BookStore
    @EnvironmentObject var state: AppState
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var nav: Navigation
    @State private var expanded = false
    @State private var filter = ""
    @State private var refreshing = false

    var body: some View {
        if let book = books.book(bookID) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.section + 8) {
                        header(book)
                        chapters(book)
                    }
                    .padding(.horizontal, Spacing.gutter).padding(.top, Spacing.top).padding(.bottom, Spacing.bottom)
                    .frame(maxWidth: 860, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onAppear { if book.started { proxy.scrollTo(book.chapterIndex, anchor: .center) } }
            }
        } else {
            Text("This book was removed.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ book: Book) -> some View {
        HStack(alignment: .top, spacing: Spacing.section) {
            BookCover(book: book, width: 170)
            VStack(alignment: .leading, spacing: Spacing.group) {
                VStack(alignment: .leading, spacing: 5) {
                    if let series = book.info.series {
                        Text(series.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(1.2).foregroundStyle(.secondary)
                    }
                    Text(book.title).font(.reading(30, weight: .semibold)).tracking(-0.3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let orig = book.info.originalTitle, orig.caseInsensitiveCompare(book.title) != .orderedSame {
                        Text(orig).font(.reading(15)).foregroundStyle(.secondary)
                    }
                    Text(book.author).font(.system(size: 15)).foregroundStyle(.secondary)
                }

                // Facts in one quiet line.
                Text(facts(book)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if !book.info.genres.isEmpty {
                    FlowRow(items: book.info.genres)
                }

                HStack(spacing: 10) {
                    Button {
                        state.playBook(book.id, chapter: book.chapterIndex)
                        nav.show(state.current?.id)
                    } label: {
                        Label(book.started ? "Continue · Chapter \(book.chapterIndex + 1)" : "Start Listening", systemImage: "play.fill")
                    }
                    .buttonStyle(.larkPrimaryLarge)
                    if book.started {
                        Button("Start Over") { state.playBook(book.id, chapter: 0, passage: 0); nav.show(state.current?.id) }
                            .buttonStyle(QuietButtonStyle())
                    }
                    Button(refreshing ? "Looking up…" : "Look Up Again") {
                        refreshing = true
                        Task { await books.lookUp(book.id); refreshing = false }
                    }
                    .buttonStyle(QuietButtonStyle()).disabled(refreshing)
                }
                .padding(.top, 4)

                if let summary = book.info.summary, !summary.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(summary).font(.reading(14)).lineSpacing(4).foregroundStyle(.primary.opacity(0.85))
                            .lineLimit(expanded ? nil : 5)
                            .fixedSize(horizontal: false, vertical: true)
                        if summary.count > 320 {
                            Button(expanded ? "Less" : "More") { expanded.toggle() }.buttonStyle(QuietButtonStyle()).padding(.leading, -8)
                        }
                    }
                    .padding(.top, 6)
                }
                if !book.info.sources.isEmpty {
                    Text("Details from \(book.info.sources.joined(separator: ", ")).").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                } else if !book.info.lookedUp {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Finding out about this book…").font(.system(size: 11)).foregroundStyle(.tertiary) }
                }
            }
        }
    }

    private func facts(_ book: Book) -> String {
        var f: [String] = []
        if let p = book.info.published, !p.isEmpty { f.append("First released \(p.prefix(4))") }
        if let s = book.info.status { f.append(s) }
        if let l = book.info.originalLanguage { f.append("Originally in \(l)") }
        if let pub = book.info.publisher { f.append(pub) }
        if let r = book.info.rating {
            f.append(String(format: "★ %.1f", r) + (book.info.ratingsCount.map { " (\($0.formatted()))" } ?? ""))
        }
        let words = book.wordCount
        let hours = Double(words) / (165 * settings.speed * 60)
        f.append("\(book.chapters.count.formatted()) chapter\(book.chapters.count == 1 ? "" : "s")")
        f.append("\(words.formatted()) words")
        f.append(hours >= 1 ? String(format: "about %.0f h to listen", hours) : "about \(max(1, Int(hours * 60))) min to listen")
        return f.joined(separator: "  ·  ")
    }

    private func chapters(_ book: Book) -> some View {
        let list = book.chapters.enumerated().filter { filter.isEmpty || $0.element.title.localizedCaseInsensitiveContains(filter) || String($0.offset + 1) == filter }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Chapters").font(.system(size: 15, weight: .semibold))
                Spacer()
                if book.chapters.count > 12 {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
                        TextField("Find a chapter", text: $filter).textFieldStyle(.plain).font(.system(size: 12)).frame(width: 140)
                    }
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Capsule().fill(Palette.wash))
                }
            }
            Rectangle().fill(Palette.hairline).frame(height: 1)
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(list, id: \.offset) { i, ch in
                    ChapterRow(number: i + 1, chapter: ch, current: book.started && i == book.chapterIndex,
                               finished: book.finishedChapters.contains(i)) {
                        state.playBook(book.id, chapter: i, passage: i == book.chapterIndex ? nil : 0)
                        nav.show(state.current?.id)
                    }
                    .id(i)
                }
            }
        }
    }
}

private struct ChapterRow: View {
    let number: Int
    let chapter: BookChapter
    let current: Bool
    let finished: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Text("\(number)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary).frame(width: 40, alignment: .trailing)
                Text(chapter.title)
                    .font(.system(size: 13, weight: current ? .semibold : .regular))
                    .foregroundStyle(finished && !current ? Color.secondary : Color.primary)
                    .lineLimit(1)
                Spacer()
                if current { Text("Up next").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Color.accentColor) }
                else if finished { Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary) }
                Text("\(max(1, chapter.words / 165)) min").font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
                    .frame(width: 50, alignment: .trailing)
            }
            .padding(.vertical, 7).padding(.horizontal, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Palette.wash : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Genres as small quiet tags, wrapping onto new lines.
private struct FlowRow: View {
    let items: [String]
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { g in
                Text(g).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
            }
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += sz.width + spacing; row = max(row, sz.height)
        }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sz.width + spacing; row = max(row, sz.height)
        }
    }
}
