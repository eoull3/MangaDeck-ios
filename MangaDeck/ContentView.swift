import SwiftUI
import WebKit
import Vision
#if canImport(Translation)
import Translation
#endif
import UniformTypeIdentifiers
import ImageIO

extension Color {
    /// Clean dark gray in dark mode (not pure black).
    static let appBackground = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.07, green: 0.075, blue: 0.09, alpha: 1) : .systemBackground })
}

extension View {
    func appBackground() -> some View {
        scrollContentBackground(.hidden).background(Color.appBackground.ignoresSafeArea())
    }
}

/// Covers: memory + disk cache, downsampled off the main thread.
final class CoverLoader {
    static let shared = CoverLoader()
    private let memory: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>(); c.totalCostLimit = 60_000_000; return c
    }()
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 10_000_000, diskCapacity: 200_000_000)
        config.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: config)
    }()
    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }
    func load(_ url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 600]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: cg)
        memory.setObject(image, forKey: url as NSURL, cost: cg.bytesPerRow * cg.height)
        return image
    }
}

struct CachedImage<Placeholder: View>: View {
    let url: URL
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var loaded: (url: URL, image: UIImage)? = nil
    var body: some View {
        Group {
            if let image = CoverLoader.shared.cached(url) ?? (loaded?.url == url ? loaded?.image : nil) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            if let image = await CoverLoader.shared.load(url) { loaded = (url, image) }
        }
    }
}

enum AppTab: String, CaseIterable {
    case library = "Library"
    case updates = "Updates"
    case browse = "Browse"
    case history = "History"
    case more = "More"
    var icon: String {
        switch self {
        case .library: return "books.vertical.fill"
        case .updates: return "bolt.fill"
        case .browse: return "safari.fill"
        case .history: return "clock.arrow.circlepath"
        case .more: return "gearshape.fill"
        }
    }
}

struct ContentView: View {
    @State private var tab: AppTab = .library
    @State private var visited: Set<AppTab> = [.library]
    @ViewBuilder func screen(_ t: AppTab) -> some View {
        switch t {
        case .library: LibraryView()
        case .updates: UpdatesView()
        case .browse: BrowseView()
        case .history: HistoryView()
        case .more: MoreView()
        }
    }
    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                ForEach(AppTab.allCases, id: \.self) { t in
                    if visited.contains(t) || t == tab {
                        screen(t)
                            .opacity(t == tab ? 1 : 0)
                            .allowsHitTesting(t == tab)
                            .accessibilityHidden(t != tab)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.18), value: tab)
            FloatingTabBar(tab: $tab)
                .padding(.horizontal, 18)
                .padding(.bottom, 10)
        }
        .background(Color.appBackground)
        .onChange(of: tab) { visited.insert($0) }
    }
}

struct FloatingTabBar: View {
    @Binding var tab: AppTab
    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: item.icon).font(.system(size: 19, weight: .semibold))
                        Text(item.rawValue).font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(tab == item ? Color.blue : Color.gray)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(tab == item ? Color.blue.opacity(0.14) : Color.clear)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(5)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
    }
}

// MARK: - Library

struct LibraryView: View {
    @EnvironmentObject var store: Store
    @State private var search = ""
    @State private var filter: MangaList? = nil
    @State private var showAdd = false
    @State private var editing: MangaItem? = nil
    @State private var reading: MangaItem? = nil

    var filtered: [MangaItem] {
        store.items.filter { item in
            (filter == nil || item.list == filter) &&
            (search.isEmpty || item.title.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip("الكل", selected: filter == nil) { filter = nil }
                            ForEach(MangaList.allCases) { list in
                                chip(list.rawValue, selected: filter == list) { filter = list }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    if filtered.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: store.items.isEmpty ? "books.vertical.fill" : "magnifyingglass")
                                .font(.system(size: 34)).foregroundStyle(.blue)
                                .frame(width: 88, height: 88)
                                .background(Color.blue.opacity(0.12), in: Circle())
                            Text(store.items.isEmpty ? "مكتبتك فاضية" : "ما فيه نتائج").font(.title3.weight(.semibold))
                            Text(store.items.isEmpty ? "أضف رابط أول عمل من عندك" : "جرّب بحثًا أو قائمة ثانية")
                                .font(.subheadline).foregroundStyle(.secondary)
                            if store.items.isEmpty {
                                Button { showAdd = true } label: { Label("أضف عملًا", systemImage: "plus") }
                                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(.blue)
                            }
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.top, 90)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                            ForEach(filtered) { item in
                                CoverCard(item: item)
                                    .onTapGesture { reading = item }
                                    .contextMenu {
                                        Button("تعديل") { editing = item }
                                        Menu("نقل إلى") {
                                            ForEach(MangaList.allCases) { list in
                                                Button(list.rawValue) { store.update(item.id) { $0.list = list } }
                                            }
                                        }
                                        Button("تعليم كمقروء") { store.update(item.id) { $0.unreadCount = 0; $0.hasUpdate = false } }
                                        Button("حذف", role: .destructive) { store.delete(item) }
                                    }
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 96)
            }
            .navigationTitle("Library")
            .appBackground()
            .searchable(text: $search, prompt: "ابحث في مكتبتك")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAdd) { ItemFormView(item: nil) }
            .sheet(item: $editing) { item in ItemFormView(item: item) }
            .fullScreenCover(item: $reading) { item in ReaderView(itemID: item.id) }
        }
    }

    func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(selected ? Color.blue : Color(.secondarySystemBackground))
                .foregroundStyle(selected ? .white : .primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct CoverCard: View {
    let item: MangaItem
    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .bottomLeading) {
                Color.clear
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                    .overlay {
                        if let cover = item.coverURL {
                            CachedImage(url: cover) { placeholder }
                        } else {
                            placeholder
                        }
                    }
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                    if !item.lastChapter.isEmpty {
                        Text("آخر فصل: \(item.lastChapter)").font(.caption2).lineLimit(1).foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(6)
            }
            if item.unreadCount > 0 || item.hasUpdate {
                Text(item.unreadCount > 0 ? "\(item.unreadCount)" : "جديد")
                    .font(.caption2.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.blue).clipShape(Capsule())
                    .padding(5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
    var placeholder: some View {
        ZStack {
            LinearGradient(colors: [Color.blue.opacity(0.75), Color.teal.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 8) {
                Image(systemName: "book.closed.fill").font(.system(size: 36)).foregroundStyle(.white.opacity(0.9))
                Text(item.host).font(.caption).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
            }
            .padding(10)
        }
    }
}

// MARK: - Add / Edit item

struct ItemFormView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    var item: MangaItem?
    var prefilledURL: String = ""
    var prefilledTitle: String = ""
    @State private var title = ""
    @State private var urlString = ""
    @State private var coverURLString = ""
    @State private var list: MangaList = .reading
    @State private var lastChapter = ""
    @State private var unread = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("العمل") {
                    TextField("اسم العمل", text: $title)
                    TextField("رابط العمل", text: $urlString)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("رابط الغلاف (اختياري)", text: $coverURLString)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("المتابعة") {
                    Picker("القائمة", selection: $list) {
                        ForEach(MangaList.allCases) { Text($0.rawValue).tag($0) }
                    }
                    TextField("آخر فصل وصلت له", text: $lastChapter)
                    Stepper("فصول غير مقروءة: \(unread)", value: $unread, in: 0...9999)
                }
            }
            .navigationTitle(item == nil ? "إضافة عمل" : "تعديل العمل")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") { save() }
                        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || urlString.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let item {
                    title = item.title; urlString = item.urlString; coverURLString = item.coverURLString
                    list = item.list; lastChapter = item.lastChapter; unread = item.unreadCount
                } else {
                    urlString = prefilledURL; title = prefilledTitle
                }
            }
        }
    }

    func save() {
        var entry = item ?? MangaItem(title: "", urlString: "")
        entry.title = title.trimmingCharacters(in: .whitespaces)
        entry.urlString = normalizedURLString(urlString)
        entry.coverURLString = normalizedURLString(coverURLString)
        entry.list = list
        entry.lastChapter = lastChapter
        entry.unreadCount = unread
        entry.updatedAt = Date()
        store.upsert(entry)
        dismiss()
    }
}

// MARK: - Updates

struct UpdatesView: View {
    @EnvironmentObject var store: Store
    @State private var checking = false
    @State private var reading: MangaItem? = nil

    var sorted: [MangaItem] { store.items.sorted { $0.updatedAt > $1.updatedAt } }

    var body: some View {
        NavigationStack {
            List {
                if sorted.isEmpty {
                    Text("لا أعمال بعد. أضف عملًا من Library.").foregroundStyle(.secondary)
                }
                ForEach(sorted) { item in
                    Button { reading = item } label: {
                        HStack(spacing: 12) {
                            thumb(item)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text(item.lastChapter.isEmpty ? item.host : "آخر فصل: \(item.lastChapter) • \(item.host)")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let checked = item.lastCheckedAt {
                                    Text("آخر فحص: \(checked.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if item.hasUpdate {
                                Text("جديد").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(Color.blue).clipShape(Capsule())
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 84) }
            .navigationTitle("Updates")
            .appBackground()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task {
                            checking = true
                            for item in store.items { await store.checkForUpdate(item) }
                            checking = false
                        }
                    } label: {
                        if checking { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .disabled(checking || store.items.isEmpty)
                }
            }
            .fullScreenCover(item: $reading) { item in ReaderView(itemID: item.id) }
        }
    }
}

func thumb(_ item: MangaItem) -> some View {
    Group {
        if let cover = item.coverURL {
            CachedImage(url: cover) { Color(.secondarySystemBackground) }
        } else {
            ZStack {
                Color.blue.opacity(0.16)
                Image(systemName: "book.closed.fill").foregroundStyle(.blue)
            }
        }
    }
    .frame(width: 46, height: 62)
    .clipShape(RoundedRectangle(cornerRadius: 8))
}

// MARK: - Browse (user sources)

struct BrowseView: View {
    @EnvironmentObject var store: Store
    @State private var showAdd = false
    @State private var browsing: SourceSite? = nil

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showAdd = true } label: {
                        Label("إضافة مصدر برابط", systemImage: "plus.circle.fill")
                    }
                }
                Section("مصادري") {
                    if store.sources.isEmpty {
                        Text("أضف روابط مواقعك هنا وافتحها من داخل التطبيق.").foregroundStyle(.secondary)
                    }
                    ForEach(store.sources) { source in
                        Button { browsing = source } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10).fill(Color.blue.opacity(0.14))
                                    Text(String(source.name.prefix(1)).uppercased())
                                        .font(.headline).foregroundStyle(.blue)
                                }
                                .frame(width: 42, height: 42)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.name).foregroundStyle(.primary)
                                    Text(source.host).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.left").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { store.sources[$0] }.forEach(store.deleteSource)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 84) }
            .navigationTitle("Browse")
            .appBackground()
            .sheet(isPresented: $showAdd) { SourceFormView() }
            .fullScreenCover(item: $browsing) { source in
                ReaderView(itemID: nil, startURL: source.url, sourceName: source.name)
            }
        }
    }
}

struct SourceFormView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var urlString = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("اسم الموقع", text: $name)
                TextField("رابط الموقع", text: $urlString)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            .navigationTitle("إضافة مصدر")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") {
                        let url = normalizedURLString(urlString)
                        let fallback = URL(string: url)?.host ?? "مصدر"
                        store.addSource(SourceSite(name: name.isEmpty ? fallback : name, urlString: url))
                        dismiss()
                    }
                    .disabled(urlString.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - History

struct HistoryView: View {
    @EnvironmentObject var store: Store
    @State private var reading: MangaItem? = nil
    var history: [MangaItem] {
        store.items.filter { $0.lastReadAt != nil }.sorted { ($0.lastReadAt ?? .distantPast) > ($1.lastReadAt ?? .distantPast) }
    }
    var body: some View {
        NavigationStack {
            List {
                if history.isEmpty {
                    Text("ما قرأت شيئًا بعد.").foregroundStyle(.secondary)
                }
                ForEach(history) { item in
                    Button { reading = item } label: {
                        HStack(spacing: 12) {
                            thumb(item)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                if !item.lastChapter.isEmpty {
                                    Text("آخر فصل: \(item.lastChapter)").font(.caption).foregroundStyle(.secondary)
                                }
                                ProgressView(value: min(max(item.scrollProgress, 0), 1)).tint(.blue)
                                if let date = item.lastReadAt {
                                    Text(date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Image(systemName: "play.circle.fill").foregroundStyle(.blue).font(.title3)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 84) }
            .navigationTitle("History")
            .appBackground()
            .fullScreenCover(item: $reading) { item in ReaderView(itemID: item.id) }
        }
    }
}

// MARK: - More

struct MoreView: View {
    @EnvironmentObject var store: Store
    @State private var exportFile: ExportFile? = nil
    @State private var showImporter = false
    @State private var message: String? = nil
    @AppStorage("translationEnabled") private var translationEnabled = true
    @AppStorage("translationTarget") private var translationTarget = "ar"
    @AppStorage("translationFontSize") private var translationFontSize = 14.0
    @AppStorage("translationAllowExternal") private var translationAllowExternal = true

    var body: some View {
        NavigationStack {
            List {
                Section("مكتبتي") {
                    LabeledContent("الأعمال", value: "\(store.items.count)")
                    LabeledContent("المصادر", value: "\(store.sources.count)")
                    LabeledContent("غير المقروء", value: "\(store.items.reduce(0) { $0 + $1.unreadCount })")
                }
                Section("الترجمة") {
                    Toggle("تفعيل زر الترجمة في القارئ", isOn: $translationEnabled)
                    Picker("لغة الترجمة", selection: $translationTarget) {
                        Text("العربية").tag("ar")
                        Text("English").tag("en")
                    }
                    VStack(alignment: .leading) {
                        Text("حجم خط الترجمة: \(Int(translationFontSize))")
                        Slider(value: $translationFontSize, in: 11...20, step: 1)
                    }
                    Toggle("بديل خارجي مجاني عند الحاجة", isOn: $translationAllowExternal)
                    Text("اضغط زر «ترجمة» في القارئ بنفسك، لا ترجمة تلقائية. استخراج النص (OCR) يتم على جهازك دائمًا ولا تُرسل الصورة لأي جهة. على iOS 18+ تُستخدم ترجمة Apple على الجهاز إن توفرت حزمة اللغة؛ وإن تعذرت وكان البديل الخارجي مفعّلًا، يُرسل النص المستخرج فقط (بدون صورة وبدون معرفات حساب) إلى خدمة MyMemory المجانية، ولها حد يومي مجاني. أوقف البديل الخارجي إن أردت ترجمة على الجهاز فقط.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("النسخ الاحتياطي") {
                    Button("تصدير JSON") { prepareExport() }
                    Button("استيراد JSON") { showImporter = true }
                }
                Section {
                    Button("مسح سجل القراءة", role: .destructive) {
                        for item in store.items {
                            store.update(item.id) { $0.lastReadAt = nil; $0.scrollProgress = 0 }
                        }
                        message = "تم مسح السجل"
                    }
                }
                Section("عن التطبيق") {
                    Text("MangaDeck ينظم روابطك وقوائمك فقط، ولا يوفر أي محتوى من عنده. أنت تضيف المواقع والأعمال بنفسك.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    LabeledContent("المطور", value: "Eclipsyn")
                    LabeledContent("الإصدار", value: "1.0")
                }
            }
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 84) }
            .navigationTitle("More")
            .appBackground()
            .sheet(item: $exportFile) { file in
                ShareSheet(items: [file.url])
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url), store.importData(data) {
                        message = "تم الاستيراد"
                    } else {
                        message = "تعذر قراءة الملف"
                    }
                case .failure:
                    message = "تعذر الاستيراد"
                }
            }
            .alert("MangaDeck", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("تمام") { message = nil }
            } message: {
                Text(message ?? "")
            }
        }
    }

    func prepareExport() {
        guard let data = store.exportData() else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mangadeck-backup.json")
        try? data.write(to: url, options: .atomic)
        exportFile = ExportFile(url: url)
    }
}

struct ExportFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Reader

struct ReaderView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    var itemID: UUID?
    var startURL: URL? = nil
    var sourceName: String = ""
    @StateObject private var web = WebState()
    @State private var showChapterEdit = false
    @State private var chapterText = ""
    @State private var showAddToLibrary = false
    @State private var savedFlash = false
    @AppStorage("translationEnabled") private var translationEnabled = true
    @AppStorage("translationTarget") private var translationTarget = "ar"
    @AppStorage("translationFontSize") private var translationFontSize = 14.0
    @AppStorage("translationAllowExternal") private var translationAllowExternal = true
    @AppStorage("translationConsentGiven") private var translationConsentGiven = false
    @State private var bubbles: [TranslatedBubble] = []
    @State private var showTranslation = true
    @State private var isTranslating = false
    @State private var translationError: String? = nil
    @State private var showTranslationConsent = false
    @State private var pendingBubbles: [OCRLine] = []
    @State private var appleJob: TranslationJob? = nil

    var item: MangaItem? { store.items.first { $0.id == itemID } }
    var initialURL: URL? { item?.resumeURL ?? startURL }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack {
                    WebView(state: web, initialURL: initialURL, restoreProgress: item?.scrollProgress ?? 0)
                    if showTranslation {
                        ForEach(bubbles) { bubble in
                            Text(bubble.translated)
                                .font(.system(size: translationFontSize, weight: .medium))
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.black)
                                .padding(.horizontal, 6).padding(.vertical, 4)
                                .frame(width: max(bubble.rect.width * geo.size.width, 92))
                                .background(Color.white.opacity(0.94))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                                .allowsHitTesting(false)
                                .position(x: bubble.rect.midX * geo.size.width,
                                          y: bubble.rect.midY * geo.size.height)
                        }
                    }
                    if isTranslating {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text("جاري استخراج النص وترجمته…").font(.subheadline.weight(.medium))
                        }
                        .padding(18)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                    if #available(iOS 18.0, *) {
                        AppleTranslationRunner(job: $appleJob) { results in
                            finishWithAppleResults(results)
                        }
                    }
                }
            }
            .ignoresSafeArea(edges: .bottom)
                .navigationTitle(item?.title ?? sourceName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button { web.webView?.goBack() } label: { Image(systemName: "chevron.backward") }
                            .disabled(!web.canGoBack)
                        Button { web.webView?.goForward() } label: { Image(systemName: "chevron.forward") }
                            .disabled(!web.canGoForward)
                        Button { web.webView?.reload() } label: { Image(systemName: "arrow.clockwise") }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Button {
                            startTranslation()
                        } label: {
                            Label("ترجمة", systemImage: "character.book.closed.fill")
                        }
                        .disabled(isTranslating)
                        if !bubbles.isEmpty {
                            Button {
                                showTranslation.toggle()
                            } label: {
                                Image(systemName: showTranslation ? "eye.slash.fill" : "eye.fill")
                            }
                        }
                        Spacer()
                        if itemID != nil {
                            Button {
                                savePlace()
                            } label: {
                                Label(savedFlash ? "تم الحفظ" : "حفظ مكان القراءة", systemImage: savedFlash ? "checkmark" : "bookmark.fill")
                            }
                            Button("آخر فصل") {
                                chapterText = item?.lastChapter ?? ""
                                showChapterEdit = true
                            }
                        } else {
                            Button {
                                showAddToLibrary = true
                            } label: {
                                Label("أضف الصفحة لمكتبتي", systemImage: "plus.circle.fill")
                            }
                            Spacer()
                        }
                    }
                }
                .alert("آخر فصل", isPresented: $showChapterEdit) {
                    TextField("رقم أو اسم الفصل", text: $chapterText)
                    Button("حفظ") {
                        if let id = itemID {
                            store.update(id) { $0.lastChapter = chapterText; $0.updatedAt = Date() }
                        }
                    }
                    Button("إلغاء", role: .cancel) {}
                }
                .sheet(isPresented: $showAddToLibrary) {
                    ItemFormView(item: nil, prefilledURL: web.currentURL?.absoluteString ?? "", prefilledTitle: web.pageTitle)
                }
                .alert("ترجمة الصفحة", isPresented: $showTranslationConsent) {
                    Button("موافق، ترجم") {
                        translationConsentGiven = true
                        Task { await runTranslation() }
                    }
                    Button("إلغاء", role: .cancel) {}
                } message: {
                    Text("يُستخرج النص من الصورة الظاهرة على جهازك، ولا تُرسل الصورة لأي جهة. إن تعذرت ترجمة Apple على الجهاز، يُرسل النص المستخرج فقط إلى خدمة MyMemory المجانية للترجمة إلى اللغة المختارة، دون معرفات حساب أو بيانات شخصية.")
                }
                .alert("الترجمة", isPresented: Binding(get: { translationError != nil }, set: { if !$0 { translationError = nil } })) {
                    Button("تمام") { translationError = nil }
                } message: {
                    Text(translationError ?? "")
                }
                .onChange(of: web.currentURL) { _ in
                    bubbles = []
                    pendingBubbles = []
                }
                .onAppear { web.onSettle = { savePlace(flash: false) } }
                .onDisappear { savePlace(flash: false); web.onSettle = nil }
        }
    }


    // MARK: Translation (manual, user-triggered)

    func startTranslation() {
        guard translationEnabled else {
            translationError = "الترجمة موقوفة من الإعدادات. فعّلها من More ← الترجمة."
            return
        }
        if translationAllowExternal && !translationConsentGiven {
            showTranslationConsent = true
        } else {
            Task { await runTranslation() }
        }
    }

    @MainActor
    func runTranslation() async {
        guard let webView = web.webView else {
            translationError = "الصفحة لم تُحمّل بعد."
            return
        }
        isTranslating = true
        bubbles = []
        defer { if appleJob == nil { isTranslating = false } }
        do {
            let image = try await snapshot(of: webView)
            let lines = try await MangaOCR.recognize(in: image)
            let grouped = MangaOCR.group(lines)
            guard !grouped.isEmpty else {
                translationError = "ما لقيت نصًا واضحًا في الجزء الظاهر. كبّر الصفحة أو قرّب الفقاعات ثم جرّب مرة ثانية."
                return
            }
            pendingBubbles = grouped
            // Prefer Apple on-device translation (iOS 18+); the runner reports back,
            // and any missing lines fall back below. Older iOS goes straight to fallback.
            if #available(iOS 18.0, *) {
                let source = grouped.first?.sourceLanguage ?? "en"
                appleJob = TranslationJob(source: source, target: translationTarget,
                                          items: grouped.filter { $0.sourceLanguage == source }.map { TranslationJobItem(id: $0.id, text: $0.text) })
                // isTranslating stays on until finishWithAppleResults.
            } else {
                await finishWithFallback(results: [:])
            }
        } catch {
            translationError = "تعذرت الترجمة: \(error.localizedDescription)"
        }
    }

    @MainActor
    func finishWithAppleResults(_ results: [UUID: String]) {
        appleJob = nil
        Task { await finishWithFallback(results: results) }
    }

    @MainActor
    func finishWithFallback(results: [UUID: String]) async {
        var final = results
        let missing = pendingBubbles.filter { final[$0.id] == nil }
        if !missing.isEmpty {
            if translationAllowExternal {
                for line in missing {
                    if let translated = await FreeTranslator.translate(line.text, from: line.sourceLanguage, to: translationTarget) {
                        final[line.id] = translated
                    }
                }
            }
        }
        isTranslating = false
        let done = pendingBubbles.compactMap { line -> TranslatedBubble? in
            guard let text = final[line.id], !text.isEmpty else { return nil }
            return TranslatedBubble(id: line.id, rect: line.rect, original: line.text, translated: text)
        }
        if done.isEmpty {
            translationError = translationAllowExternal
                ? "تعذرت ترجمة النص المستخرج. تأكد من الإنترنت أو جرّب صفحة ثانية؛ للخدمة المجانية حد يومي قد يكون انتهى."
                : "تعذرت الترجمة على الجهاز (قد تحتاج حزمة اللغة من إعدادات iOS ← الترجمة). فعّل البديل الخارجي من More ← الترجمة إن أردت."
        } else {
            bubbles = done
            showTranslation = true
            if done.count < pendingBubbles.count {
                translationError = "تُرجمت \(done.count) من \(pendingBubbles.count) فقاعات؛ الباقي تعذر (غالبًا حد الخدمة المجانية اليومي)."
            }
        }
        pendingBubbles = []
    }

    func snapshot(of webView: WKWebView) async throws -> UIImage {
        let config = WKSnapshotConfiguration()
        config.rect = webView.bounds
        config.afterScreenUpdates = true
        return try await withCheckedThrowingContinuation { continuation in
            webView.takeSnapshot(with: config) { image, error in
                if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "MangaDeck", code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "تعذر التقاط صورة الصفحة"]))
                }
            }
        }
    }

    func savePlace(flash: Bool = true) {
        guard let id = itemID, let webView = web.webView else { return }
        let urlString = webView.url?.absoluteString ?? ""
        let progress = web.canTrustPosition ? webView.scrollProgress : nil
        store.update(id) { entry in
                if let progress { entry.scrollProgress = progress }
                else if !urlString.isEmpty && urlString != entry.lastReadURLString && !entry.lastReadURLString.isEmpty { entry.scrollProgress = 0 }
                if !urlString.isEmpty { entry.lastReadURLString = urlString }
                entry.lastReadAt = Date()
                entry.hasUpdate = false
            }
            if flash {
                savedFlash = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { savedFlash = false }
            }
    }
}

final class WebState: ObservableObject {
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var currentURL: URL? = nil
    @Published var pageTitle: String = ""
    weak var webView: WKWebView?
    // Not @Published: changing these must not redraw the reader while scrolling.
    var canTrustPosition = false
    var onSettle: (() -> Void)? = nil
}

extension WKWebView {
    private var scrollRange: CGFloat {
        let inset = scrollView.adjustedContentInset
        return scrollView.contentSize.height + inset.top + inset.bottom - scrollView.bounds.height
    }
    var scrollProgress: Double {
        guard scrollRange > 0 else { return 0 }
        let y = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        return Double(min(max(y / scrollRange, 0), 1))
    }
    func scroll(toProgress p: Double) {
        guard scrollRange > 0 else { return }
        scrollView.contentOffset.y = scrollRange * CGFloat(p) - scrollView.adjustedContentInset.top
    }
}

struct WebView: UIViewRepresentable {
    @ObservedObject var state: WebState
    var initialURL: URL?
    var restoreProgress: Double

    func makeCoordinator() -> Coordinator { Coordinator(state: state, restoreProgress: restoreProgress) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        state.webView = webView
        context.coordinator.trackScrolling(of: webView)
        if let initialURL {
            webView.load(URLRequest(url: initialURL))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let state: WebState
        let restoreProgress: Double
        var restored = false
        private var observation: NSKeyValueObservation?
        private var pending: DispatchWorkItem?
        private var userScrolled = false

        /// Autosave once scrolling has been still for a moment.
        func trackScrolling(of webView: WKWebView) {
            observation = webView.scrollView.observe(\.contentOffset) { [weak self] scroll, _ in
                guard let self else { return }
                if scroll.isDragging {
                    self.userScrolled = true
                    self.state.canTrustPosition = true
                }
                guard self.userScrolled else { return }
                self.pending?.cancel()
                let work = DispatchWorkItem { [weak self] in self?.state.onSettle?() }
                self.pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
            }
        }
        init(state: WebState, restoreProgress: Double) {
            self.state = state
            self.restoreProgress = restoreProgress
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            state.canGoBack = webView.canGoBack
            state.canGoForward = webView.canGoForward
            state.currentURL = webView.url
            state.pageTitle = webView.title ?? ""
            if !restored && restoreProgress > 0.01 {
                restored = true
                // Pages grow as images load, so apply the position a few times.
                for delay in [0.2, 0.8, 1.8] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak webView] in
                        guard let self, let webView, !self.userScrolled else { return }
                        webView.scroll(toProgress: self.restoreProgress)
                        if delay > 1 { self.state.canTrustPosition = true }
                    }
                }
            } else {
                state.canTrustPosition = true
            }
        }
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            pending?.cancel()
            userScrolled = false
            state.canTrustPosition = false
            state.currentURL = webView.url
        }
    }
}

// MARK: - Manga translation (OCR on device + Apple Translation / free fallback)

struct OCRLine: Identifiable {
    let id = UUID()
    var text: String
    var rect: CGRect          // normalized, top-left origin
    var sourceLanguage: String
}

struct TranslatedBubble: Identifiable {
    let id: UUID
    var rect: CGRect          // normalized, top-left origin
    var original: String
    var translated: String
}

struct TranslationJobItem: Identifiable, Equatable {
    let id: UUID
    var text: String
}

struct TranslationJob: Equatable {
    let id = UUID()
    var source: String
    var target: String
    var items: [TranslationJobItem]
}


/// Prevents double-resuming a checked continuation from Vision callbacks.
final class ResumeOnce {
    private var continuation: CheckedContinuation<[OCRLine], Error>?
    private let lock = NSLock()
    init(_ continuation: CheckedContinuation<[OCRLine], Error>) { self.continuation = continuation }
    func resume(returning lines: [OCRLine]) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(returning: lines)
    }
    func resume(throwing error: Error) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(throwing: error)
    }
}

enum MangaOCR {
    /// On-device Vision OCR. The image never leaves the device.
    static func recognize(in image: UIImage) async throws -> [OCRLine] {
        guard let cgImage = image.cgImage else {
            throw NSError(domain: "MangaDeck", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "تعذر تجهيز صورة الصفحة"])
        }
        return try await withCheckedThrowingContinuation { continuation in
            let box = ResumeOnce(continuation)
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    box.resume(throwing: error)
                    return
                }
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                let lines: [OCRLine] = observations.compactMap { obs in
                    guard let candidate = obs.topCandidates(1).first else { return nil }
                    let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard text.count >= 2, text.rangeOfCharacter(from: .letters) != nil else { return nil }
                    let box = obs.boundingBox // normalized, bottom-left origin
                    let rect = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
                    return OCRLine(text: text, rect: rect, sourceLanguage: detectLanguage(text))
                }
                box.resume(returning: lines)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.minimumTextHeight = 0.008
            let desired = ["en-US", "ja-JP", "ko-KR", "zh-Hans", "zh-Hant"]
            if let supported = try? VNRecognizeTextRequest.supportedRecognitionLanguages(for: .accurate, revision: VNRecognizeTextRequestRevision3) {
                let usable = desired.filter { supported.contains($0) }
                if !usable.isEmpty { request.recognitionLanguages = usable }
            } else {
                request.recognitionLanguages = desired
            }
            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do { try handler.perform([request]) }
                catch { box.resume(throwing: error) }
            }
        }
    }

    /// Merge nearby OCR lines into speech-bubble-sized groups.
    static func group(_ lines: [OCRLine]) -> [OCRLine] {
        let sorted = lines.sorted {
            abs($0.rect.minY - $1.rect.minY) > 0.01 ? $0.rect.minY < $1.rect.minY : $0.rect.minX < $1.rect.minX
        }
        var groups: [OCRLine] = []
        for line in sorted {
            if var last = groups.last,
               line.rect.minY - last.rect.maxY < 0.025,
               horizontalOverlap(last.rect, line.rect) > 0.25 {
                let separator = isCJK(last.text) || isCJK(line.text) ? "" : " "
                last.text += separator + line.text
                last.rect = last.rect.union(line.rect)
                groups[groups.count - 1] = last
            } else {
                groups.append(line)
            }
        }
        return Array(groups.prefix(40))
    }

    private static func horizontalOverlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let overlap = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let base = min(a.width, b.width)
        return base > 0 ? max(overlap, 0) / base : 0
    }

    private static func isCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(scalar.value) ||   // kana
            (0x4E00...0x9FFF).contains(scalar.value) ||   // han
            (0xAC00...0xD7AF).contains(scalar.value)      // hangul
        }
    }

    static func detectLanguage(_ text: String) -> String {
        var kana = 0, hangul = 0, han = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF: kana += 1
            case 0xAC00...0xD7AF: hangul += 1
            case 0x4E00...0x9FFF: han += 1
            default: break
            }
        }
        if kana > 0 { return "ja" }
        if hangul > 0 { return "ko" }
        if han > 0 { return "zh" }
        return "en"
    }
}

/// Free fallback: sends only the extracted text (no image, no account identifiers)
/// to MyMemory's anonymous endpoint. It has a daily free limit.
enum FreeTranslator {
    private static var cache: [String: String] = [:]

    static func translate(_ text: String, from source: String, to target: String) async -> String? {
        if source == target { return text }
        let key = "\(source)|\(target)|\(text)"
        if let cached = cache[key] { return cached }
        var components = URLComponents(string: "https://api.mymemory.translated.net/get")
        components?.queryItems = [
            URLQueryItem(name: "q", value: String(text.prefix(480))),
            URLQueryItem(name: "langpair", value: "\(source)|\(target)")
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let responseData = json["responseData"] as? [String: Any],
              let translated = responseData["translatedText"] as? String,
              !translated.isEmpty,
              !translated.uppercased().contains("MYMEMORY WARNING"),
              !translated.uppercased().contains("QUERY LENGTH LIMIT")
        else { return nil }
        cache[key] = translated
        return translated
    }
}

#if canImport(Translation)
/// Apple on-device translation (iOS 18+). The system may ask to download a
/// language pack the first time; any failure reports empty results so the
/// reader can fall back.
@available(iOS 18.0, *)
struct AppleTranslationRunner: View {
    @Binding var job: TranslationJob?
    var onDone: ([UUID: String]) -> Void
    @State private var configuration: TranslationSession.Configuration? = nil
    @State private var lastPair: String = ""

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(configuration) { session in
                guard let current = job else { return }
                var results: [UUID: String] = [:]
                do {
                    try await session.prepareTranslation()
                    for item in current.items {
                        if let response = try? await session.translate(item.text) {
                            results[item.id] = response.targetText
                        }
                    }
                } catch {
                    results = [:]
                }
                let finished = results
                await MainActor.run { onDone(finished) }
            }
            .onChange(of: job) { newJob in
                guard let newJob else { return }
                let pair = "\(newJob.source)|\(newJob.target)"
                if configuration == nil || pair != lastPair {
                    lastPair = pair
                    configuration = TranslationSession.Configuration(
                        source: Locale.Language(identifier: newJob.source),
                        target: Locale.Language(identifier: newJob.target))
                } else {
                    configuration?.invalidate()
                }
            }
    }
}
#endif
