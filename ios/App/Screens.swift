import SwiftUI

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var books: BookStore
    @Environment(\.selectTab) private var selectTab
    private var resumeItem: ReadingItem? { library.items.first { !$0.isFinished && $0.bookID == nil } }
    private var resumeBooks: [Book] { books.books.filter(\.started).sorted { ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                if !state.status.isEmpty || state.isWorking {
                    HStack(spacing: 10) {
                        if state.isWorking { ProgressView() }
                        Text(state.status).font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.horizontal, 20)
                }
                if resumeItem == nil && books.books.isEmpty { emptyState }

                if !resumeBooks.isEmpty || resumeItem != nil {
                    NavigationLink(value: HomeRoute.continueList) { SectionHeader("Continue") }.buttonStyle(.plain)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(resumeBooks) { b in ContinueCover(book: b) }
                            if let item = resumeItem { ContinueCover(item: item) }
                        }.padding(.horizontal, 20)
                    }.scrollClipDisabled()
                }
                if !books.books.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        Button { selectTab(.books) } label: { SectionHeader("Your Books", subtitle: "Books you've added to Canto.") }.buttonStyle(.plain)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 16) {
                                ForEach(books.books.prefix(12)) { b in
                                    NavigationLink(value: b.id) { CoverView(book: b).frame(width: 150) }.buttonStyle(.plain)
                                }
                            }.padding(.horizontal, 20)
                        }.scrollClipDisabled()
                    }
                    .padding(.vertical, 24).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Pal.raised)
                }
                if !library.items.isEmpty {
                    Button { selectTab(.readings) } label: { SectionHeader("Recent") }.buttonStyle(.plain)
                    VStack(spacing: 0) {
                        ForEach(library.items.prefix(8)) { item in
                            ReadingRow(item: item)
                            if item.id != library.items.prefix(8).last?.id { Divider().padding(.leading, 20) }
                        }
                    }
                }
            }
            .padding(.top, 4).padding(.bottom, 24)
        }
        .larkPage()
        .bookTitle("Home")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { LarkMark().frame(width: 20, height: 20).accessibilityLabel("Canto") } }
        .navigationDestination(for: UUID.self) { BookDetailView(bookID: $0) }
        .navigationDestination(for: HomeRoute.self) { _ in ContinueListView() }
        .addButton()
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            LarkMark().frame(width: 56)
            Text("Nothing to read yet").font(.title3.weight(.semibold)).foregroundStyle(Pal.ink)
            Text("Tap + to add a book or paste a link, or share a page from Safari with Read with Canto.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 36).padding(.top, 70)
    }
}

enum HomeRoute: Hashable { case continueList }

/// Everything in progress, as a grid.
struct ContinueListView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var books: BookStore
    var body: some View {
        let started = books.books.filter(\.started).sorted { ($0.lastOpened ?? .distantPast) > ($1.lastOpened ?? .distantPast) }
        let items = library.items.filter { !$0.isFinished && $0.bookID == nil }
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 20, alignment: .top)], spacing: 24) {
                ForEach(started) { ContinueCover(book: $0) }
                ForEach(items) { ContinueCover(item: $0) }
            }.padding(20)
        }
        .larkPage().navigationTitle("Continue").navigationBarTitleDisplayMode(.inline)
    }
}

/// Apple Books' section header: bold title and a small chevron.
struct SectionHeader: View {
    let title: String
    var subtitle: String? = nil
    init(_ t: String, subtitle: String? = nil) { title = t; self.subtitle = subtitle }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title).font(.system(.title2, design: .serif).weight(.bold)).foregroundStyle(Pal.ink)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
            }
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
        }.padding(.horizontal, 20)
    }
}

/// A cover with its progress underneath, like the Continue shelf in Books.
struct ContinueCover: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var books: BookStore
    @EnvironmentObject private var library: Library
    var book: Book? = nil
    var item: ReadingItem? = nil
    private var progress: Double { book?.progress ?? item?.progress ?? 0 }

    private func play() {
        if let book { state.playBook(book.id, chapter: book.chapterIndex) } else if let item { state.resume(item) }
        state.playerPresented = true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: play) {
                Group {
                    if let book { CoverView(book: book) } else if let item { TextCover(title: item.title) }
                }.frame(width: 150)
            }.buttonStyle(.plain)
            HStack {
                Text("\(Int(progress * 100))%").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if let book { BookMenu(book: book) } else if let item { ReadingMenu(item: item) }
            }.frame(width: 150)
        }
    }
}

struct TextCover: View {
    let title: String
    var body: some View {
        ZStack {
            Pal.raised
            VStack(spacing: 10) {
                LarkMark().frame(width: 30)
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(Pal.ink).multilineTextAlignment(.center).lineLimit(4).padding(.horizontal, 10)
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Pal.ink.opacity(0.12)))
    }
}

struct ReadingRow: View {
    @EnvironmentObject private var state: PhoneState
    let item: ReadingItem
    var body: some View {
        Button {
            state.resume(item); state.playerPresented = true
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Pal.accent.opacity(0.2), lineWidth: 3)
                    Circle().trim(from: 0, to: item.progress).stroke(Pal.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    Image(systemName: item.isFinished ? "checkmark" : "play.fill").font(.caption2).foregroundStyle(Pal.accent)
                }.frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title).font(.body).foregroundStyle(Pal.ink).lineLimit(2).multilineTextAlignment(.leading)
                    Text("\(item.source) · \(item.wordCount.formatted()) words").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Three-dots menus

private var dotsLabel: some View { Image(systemName: "ellipsis").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 40, height: 28) }

/// The ⋯ menu under a book, laid out like Apple Books: the book's name on top, then its actions.
struct BookMenu: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var books: BookStore
    let book: Book
    @State private var confirmRemove = false
    @State private var showBook = false

    var body: some View {
        Menu {
            Section(book.title) {
                Button { state.playBook(book.id, chapter: book.chapterIndex); state.playerPresented = true } label: {
                    Label(book.started ? "Continue Listening" : "Listen", systemImage: "play.fill")
                }
                Button { showBook = true } label: { Label("Show Book", systemImage: "book") }
            }
            Section {
                if book.progress < 1 {
                    Button { for i in book.chapters.indices { books.finishChapter(book.id, i) } } label: {
                        Label("Mark as Finished", systemImage: "checkmark.circle")
                    }
                }
                ShareLink(item: "\(book.title) by \(book.author)") { Label("Share Book…", systemImage: "square.and.arrow.up") }
            }
            Section {
                Button(role: .destructive) { confirmRemove = true } label: { Label("Remove…", systemImage: "trash") }
            }
        } label: { dotsLabel }
        .accessibilityLabel("More")
        .navigationDestination(isPresented: $showBook) { BookDetailView(bookID: book.id) }
        .confirmationDialog("Remove “\(book.title)”?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove Book", role: .destructive) { books.remove([book.id]) }
        } message: { Text("Your place in it is removed too. The original EPUB file isn't touched.") }
    }
}

/// The same menu for a page or pasted text.
struct ReadingMenu: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var library: Library
    let item: ReadingItem
    @State private var confirmRemove = false

    var body: some View {
        Menu {
            Section(item.title) {
                Button { state.resume(item); state.playerPresented = true } label: { Label("Listen", systemImage: "play.fill") }
            }
            Section {
                if !item.isFinished {
                    Button { library.markFinished([item.id]) } label: { Label("Mark as Finished", systemImage: "checkmark.circle") }
                }
                ShareLink(item: item.title) { Label("Share…", systemImage: "square.and.arrow.up") }
            }
            Section {
                Button(role: .destructive) { confirmRemove = true } label: { Label("Remove…", systemImage: "trash") }
            }
        } label: { dotsLabel }
        .accessibilityLabel("More")
        .confirmationDialog("Remove “\(item.title)”?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { library.remove([item.id]) }
        }
    }
}

// MARK: - Books

struct BooksView: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var books: BookStore
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 20, alignment: .top)]

    var body: some View {
        ScrollView {
            if books.books.isEmpty && books.importing.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "books.vertical").font(.system(size: 44)).foregroundStyle(.secondary)
                    Text("Your library is empty").font(.system(.title3, design: .serif).weight(.semibold)).foregroundStyle(Pal.ink)
                    Text("Tap + to add an EPUB from Files, or AirDrop one to your iPhone.").font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(.top, 100).padding(.horizontal, 36)
            } else {
                LazyVGrid(columns: columns, spacing: 24) {
                    ForEach(books.importing, id: \.self) { name in
                        VStack { ProgressView(); Text(name).font(.caption2).lineLimit(2) }
                            .frame(maxWidth: .infinity).aspectRatio(2.0 / 3.0, contentMode: .fit)
                            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    ForEach(books.books) { book in
                        VStack(alignment: .leading, spacing: 8) {
                            NavigationLink(value: book.id) { CoverView(book: book) }.buttonStyle(.plain)
                            HStack {
                                Text(book.started ? "\(Int(book.progress * 100))%" : "NEW")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Spacer()
                                BookMenu(book: book)
                            }
                        }
                    }
                }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
            }
        }
        .larkPage()
        .bookTitle("Library")
        .navigationDestination(for: UUID.self) { BookDetailView(bookID: $0) }
        .addButton()
        .alert("Couldn't add that book", isPresented: Binding(get: { books.lastError != nil }, set: { if !$0 { books.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(books.lastError ?? "") }
    }
}

/// Centered cover, title, author and a Listen button, like a book page in Books.
struct BookDetailView: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var books: BookStore
    let bookID: UUID

    var body: some View {
        if let book = books.book(bookID) {
            List {
                VStack(spacing: 8) {
                    CoverView(book: book).frame(width: 190).shadow(color: Pal.ink.opacity(0.12), radius: 24, y: 8).padding(.bottom, 14)
                    Text(book.title).font(.system(.title2, design: .serif).weight(.bold)).foregroundStyle(Pal.ink).multilineTextAlignment(.center)
                    Text(book.author).font(.body).foregroundStyle(Pal.accent)
                    Text("\(book.chapters.count) chapters · about \(max(1, book.wordCount / 11_000)) hr")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        state.playBook(book.id, chapter: book.chapterIndex); state.playerPresented = true
                    } label: { Label(book.started ? "Continue" : "Listen", systemImage: "play.fill") }
                        .buttonStyle(PlayPillStyle()).padding(.top, 10)
                }
                .frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)

                Section("Chapters") {
                    ForEach(Array(book.chapters.enumerated()), id: \.offset) { i, ch in
                        Button {
                            state.playBook(book.id, chapter: i, passage: 0); state.playerPresented = true
                        } label: {
                            HStack {
                                Text(ch.title).foregroundStyle(i == book.chapterIndex ? Pal.accent : Pal.ink).lineLimit(2)
                                Spacer()
                                if book.finishedChapters.contains(i) { Image(systemName: "checkmark").font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.plain)
            .larkPage()
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Readings

struct ReadingsView: View {
    @EnvironmentObject private var library: Library

    var body: some View {
        List {
            if library.items.contains(where: \.isFinished) {
                Button("Clear finished") { library.clearFinished() }.foregroundStyle(Pal.accent).listRowBackground(Color.clear)
            }
            ForEach(library.items) { item in
                ReadingRow(item: item).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    .swipeActions { Button("Delete", role: .destructive) { library.remove([item.id]) } }
            }
            if library.items.isEmpty {
                Text("What you listen to shows up here.").foregroundStyle(.secondary).listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .larkPage()
        .bookTitle("Readings")
        .addButton()
    }
}

// MARK: - Search

struct SearchView: View {
    @EnvironmentObject private var state: PhoneState
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var books: BookStore
    @Binding var query: String

    private var looksLikeLink: Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return !q.contains(" ") && (q.contains("://") || (q.contains(".") && q.count > 4))
    }

    var body: some View {
        List {
            if looksLikeLink {
                Button { let q = query; Task { await state.readURL(q); if state.current != nil { state.playerPresented = true } } } label: {
                    Label("Read \(query)", systemImage: "link")
                }
            }
            let q = query.lowercased()
            let foundBooks = books.books.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.author.lowercased().contains(q) }
            let foundReadings = library.items.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.source.lowercased().contains(q) }
            if !foundBooks.isEmpty {
                Section("Books") {
                    ForEach(foundBooks) { b in
                        NavigationLink(value: b.id) { Text(b.title).foregroundStyle(Pal.ink) }
                    }
                }
            }
            if !foundReadings.isEmpty {
                Section("Readings") { ForEach(foundReadings.prefix(30)) { ReadingRow(item: $0).listRowInsets(EdgeInsets()) } }
            }
        }
        .listStyle(.plain)
        .larkPage()
        .bookTitle("Search")
        .navigationDestination(for: UUID.self) { BookDetailView(bookID: $0) }
        .searchable(text: $query, prompt: "Books, readings, or paste a link")
        .onSubmit(of: .search) {
            if looksLikeLink { let q = query; Task { await state.readURL(q); if state.current != nil { state.playerPresented = true } } }
        }
    }
}
