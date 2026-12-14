import SwiftUI
import AVKit
import WebKit
import UniformTypeIdentifiers

// MARK: - Datos

struct Channel: Codable, Identifiable, Hashable {
    var n: String
    var g: String
    var s: [[String]]
    var w: String?
    var l: String?
    var e: String?
    var k: String?
    var id: String { n + "|" + (s.first?.last ?? w ?? "") }
}

struct Catalog: Codable {
    var tdt: [Channel]
    var tdtr: [Channel]
    var ioes: [Channel]
    var updated: Double?
}

enum EV: Decodable {
    case num(Double), str(String)
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let x = try? c.decode(Double.self) { self = .num(x) } else { self = .str((try? c.decode(String.self)) ?? "") }
    }
    var d: Double { if case .num(let x) = self { return x }; return 0 }
    var s: String { if case .str(let x) = self { return x }; return "" }
}

struct Prog: Hashable { let a: Double; let b: Double; let t: String; let d: String }

enum SourceKind { case media, embed, link }

func rx(_ pattern: String, _ s: String) -> Bool {
    s.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
}

func capture(_ pattern: String, _ s: String) -> String? {
    guard let re = try? NSRegularExpression(pattern: pattern),
          let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
          m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
    return String(s[r])
}

func youtubeEmbed(_ u: String) -> String? {
    if let id = capture("youtube\\.com/channel/(UC[\\w-]+)", u) {
        return "https://www.youtube.com/embed/live_stream?channel=\(id)&autoplay=1"
    }
    if let id = capture("youtube\\.com/(?:live/|embed/|watch\\?v=)([\\w-]{11})", u) ?? capture("youtu\\.be/([\\w-]{11})", u) {
        return "https://www.youtube.com/embed/\(id)?autoplay=1"
    }
    return nil
}

func kind(_ x: [String]) -> SourceKind {
    guard x.count > 1 else { return .link }
    let t = x[0], u = x[1]
    if rx("youtube|youtu\\.be", u) { return youtubeEmbed(u) == nil ? .link : .embed }
    if rx("twitch\\.tv|dailymotion|watchity|viloud|\\.html?(\\?|$)|/embed/", u) { return .embed }
    if rx("^(m3u8|mp3|aac|stream)", t) || rx("m3u8|\\.(mp3|aac|ogg|mp4)", u) { return .media }
    return .link
}

func embedURL(_ u: String) -> URL? {
    if rx("youtube|youtu\\.be", u) { return youtubeEmbed(u).flatMap(URL.init(string:)) }
    if rx("twitch\\.tv", u) {
        return URL(string: u.replacingOccurrences(of: "parent=[^&]*", with: "parent=mixxl.github.io", options: .regularExpression))
    }
    return URL(string: u)
}

extension Channel {
    var playable: Bool { s.contains { kind($0) != .link } }
}

// MARK: - Catálogo, favoritos y programación

final class Store: ObservableObject {
    static let base = "https://mixxl.github.io/tv-libre/"
    @Published var catalog: Catalog?
    @Published var epg: [String: [Prog]] = [:]
    @Published var favs: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "favs") ?? [])
    @Published var favChannels: [Channel] = []
    @Published var recents: [String] = UserDefaults.standard.stringArray(forKey: "recents") ?? []
    @Published var now = Date()

    private let cacheDir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LibrePlayer", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    init() {
        if let d = UserDefaults.standard.data(forKey: "favChannels"),
           let f = try? JSONDecoder().decode([Channel].self, from: d) { favChannels = f }
        let cached = cacheDir.appendingPathComponent("data.json")
        if let d = try? Data(contentsOf: cached), let c = try? JSONDecoder().decode(Catalog.self, from: d) {
            catalog = c
        } else if let u = Bundle.main.url(forResource: "data", withExtension: "json"),
                  let d = try? Data(contentsOf: u), let c = try? JSONDecoder().decode(Catalog.self, from: d) {
            catalog = c
        }
        if let d = try? Data(contentsOf: cacheDir.appendingPathComponent("epg.json")) { epg = Store.parseEPG(d) }
        refresh()
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.now = Date() }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        fetch("data.json") { [weak self] d in
            guard let self = self, let c = try? JSONDecoder().decode(Catalog.self, from: d), c.tdt.count > 50 else { return }
            self.catalog = c
            try? d.write(to: self.cacheDir.appendingPathComponent("data.json"))
        }
        fetch("epg.json") { [weak self] d in
            guard let self = self else { return }
            let e = Store.parseEPG(d)
            if !e.isEmpty { self.epg = e; try? d.write(to: self.cacheDir.appendingPathComponent("epg.json")) }
        }
    }

    private func fetch(_ name: String, _ done: @escaping (Data) -> Void) {
        guard let u = URL(string: Store.base + name) else { return }
        var r = URLRequest(url: u); r.cachePolicy = .reloadIgnoringLocalCacheData; r.timeoutInterval = 30
        URLSession.shared.dataTask(with: r) { d, resp, _ in
            guard let d = d, (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
            DispatchQueue.main.async { done(d) }
        }.resume()
    }

    static func parseEPG(_ d: Data) -> [String: [Prog]] {
        guard let raw = try? JSONDecoder().decode([String: [[EV]]].self, from: d) else { return [:] }
        var out: [String: [Prog]] = [:]
        for (k, v) in raw {
            out[k] = v.filter { $0.count >= 3 }.map { Prog(a: $0[0].d, b: $0[1].d, t: $0[2].s, d: $0.count > 3 ? $0[3].s : "") }
        }
        return out
    }

    func onNow(_ c: Channel) -> (cur: Prog, next: [Prog])? {
        guard let e = c.e, let l = epg[e] else { return nil }
        let t = now.timeIntervalSince1970
        guard let i = l.firstIndex(where: { $0.a <= t && $0.b > t }) else { return nil }
        return (l[i], Array(l[(i + 1)...].prefix(12)))
    }

    func toggleFav(_ c: Channel) {
        if favs.contains(c.id) { favs.remove(c.id); favChannels.removeAll { $0.id == c.id } }
        else { favs.insert(c.id); favChannels.append(c) }
        UserDefaults.standard.set(Array(favs), forKey: "favs")
        if let d = try? JSONEncoder().encode(favChannels) { UserDefaults.standard.set(d, forKey: "favChannels") }
    }

    func addRecent(_ u: String) {
        recents.removeAll { $0 == u }; recents.insert(u, at: 0); recents = Array(recents.prefix(15))
        UserDefaults.standard.set(recents, forKey: "recents")
    }

    func channels(for list: String) -> [Channel] {
        guard let c = catalog else { return [] }
        switch list {
        case "tdtr": return c.tdtr
        case "ioes": return c.ioes
        case "fav": return favChannels
        case "ahora": return c.tdt.filter { $0.playable && onNow($0) != nil }
        default: return c.tdt
        }
    }
}

// MARK: - Reproductor

final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    @Published var current: Channel?
    @Published var sources: [[String]] = []
    @Published var index = 0
    @Published var embed: URL?
    @Published var title = "Elige un canal"
    @Published var message = "Elige un canal de la lista, arrastra un vídeo a la ventana o pulsa ⌘N para abrir un enlace."
    @Published var showNet = false
    private var statusObs: NSKeyValueObservation?
    private var tries = 0

    func play(_ c: Channel) {
        current = c; title = c.n; tries = 0
        let ps = c.s.filter { kind($0) != .link }
        sources = ps.filter { kind($0) == .media } + ps.filter { kind($0) == .embed }
        UserDefaults.standard.set(c.id, forKey: "last")
        if sources.isEmpty {
            stop()
            if let w = c.w, let u = URL(string: w) { NSWorkspace.shared.open(u) }
            message = "Esta cadena solo emite en su web oficial, con protección anticopia. Se ha abierto en tu navegador."
        } else { use(0) }
    }

    func use(_ i: Int) {
        guard i < sources.count else { return }
        index = i
        let x = sources[i]
        if kind(x) == .media, let u = URL(string: x[1]) {
            embed = nil; load(u)
        } else {
            stop(); embed = embedURL(x[1]); message = "En directo."
        }
    }

    func open(_ u: URL) {
        current = nil; sources = []; embed = nil; tries = 0
        title = u.isFileURL ? u.deletingPathExtension().lastPathComponent : (u.host ?? u.absoluteString)
        load(u)
    }

    func stop() {
        statusObs = nil
        player.pause(); player.replaceCurrentItem(with: nil)
    }

    private func load(_ u: URL) {
        let item = AVPlayerItem(url: u)
        statusObs = item.observe(\.status, options: [.new]) { [weak self] it, _ in
            DispatchQueue.main.async { self?.status(it) }
        }
        player.replaceCurrentItem(with: item)
        player.play()
        message = "Conectando…"
    }

    private func status(_ it: AVPlayerItem) {
        guard it == player.currentItem else { return }
        switch it.status {
        case .readyToPlay:
            message = current?.k == "radio" ? "Sonando en directo." : (it.duration.isIndefinite ? "En directo." : "Reproduciendo.")
        case .failed:
            if index + 1 < sources.count && tries < sources.count {
                tries += 1
                message = "Esa señal no responde, probando la siguiente…"
                use(index + 1)
            } else {
                message = "No se puede reproducir: " + (it.error?.localizedDescription ?? "señal no disponible") + ". Puede que el canal esté fuera de emisión o solo se vea desde España."
            }
        default: break
        }
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .floating
        v.showsFullScreenToggleButton = true
        v.allowsPictureInPicturePlayback = true
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) { if v.player !== player { v.player = player } }
}

struct EmbedView: NSViewRepresentable {
    let url: URL
    final class Coord { var loaded: URL? }
    func makeCoordinator() -> Coord { Coord() }
    func makeNSView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.mediaTypesRequiringUserActionForPlayback = []
        if #available(macOS 12.3, *) { c.preferences.isElementFullscreenEnabled = true }
        let w = WKWebView(frame: .zero, configuration: c)
        w.setValue(false, forKey: "drawsBackground")
        return w
    }
    func updateNSView(_ w: WKWebView, context: Context) {
        guard context.coordinator.loaded != url else { return }
        context.coordinator.loaded = url
        let html = """
        <html><body style="margin:0;background:#000;overflow:hidden">
        <iframe src="\(url.absoluteString)" style="border:0;width:100vw;height:100vh"
        allow="autoplay; encrypted-media; fullscreen; picture-in-picture" allowfullscreen></iframe></body></html>
        """
        w.loadHTMLString(html, baseURL: URL(string: "https://mixxl.github.io/"))
    }
}

// MARK: - Interfaz

let accent = Color(red: 1, green: 0.48, blue: 0.1)
let lists: [(String, String)] = [("tdt", "TV España"), ("ahora", "Ahora en TV"), ("tdtr", "Radio España"),
                                  ("ioes", "España (iptv-org)"), ("fav", "Favoritos")]

func hm(_ t: Double) -> String {
    let f = DateFormatter(); f.dateFormat = "HH:mm"; return f.string(from: Date(timeIntervalSince1970: t))
}

struct Row: View {
    @EnvironmentObject var store: Store
    let c: Channel
    let on: Bool
    var body: some View {
        HStack(spacing: 10) {
            AsyncImage(url: URL(string: c.l ?? "")) { img in img.resizable().scaledToFit() } placeholder: { Color.white.opacity(0.06) }
                .frame(width: 44, height: 30).cornerRadius(4)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.n).fontWeight(.medium).lineLimit(1)
                Group {
                    if let n = store.onNow(c) { Text("Ahora: " + n.cur.t) } else { Text(c.g + (c.playable ? "" : " · se abre en su web ↗")) }
                }.font(.caption).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { store.toggleFav(c) } label: {
                Image(systemName: store.favs.contains(c.id) ? "star.fill" : "star")
                    .foregroundColor(store.favs.contains(c.id) ? accent : .secondary)
            }.buttonStyle(.plain).help("Favorito")
        }
        .padding(.vertical, 3).padding(.horizontal, 6)
        .background(on ? accent.opacity(0.18) : Color.clear).cornerRadius(6)
        .contentShape(Rectangle())
    }
}

struct Sidebar: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var pm: PlayerModel
    @AppStorage("list") var list = "tdt"
    @State var query = ""
    @State var group = "Todos"

    var base: [Channel] { store.channels(for: list) }
    var groups: [String] {
        var seen = Set<String>(); var out = ["Todos"]
        for c in base where !seen.contains(c.g) { seen.insert(c.g); out.append(c.g) }
        return out
    }
    var items: [Channel] {
        base.filter { (group == "Todos" || $0.g == group) &&
            (query.isEmpty || $0.n.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil) }
    }

    var body: some View {
        VStack(spacing: 8) {
            Picker("", selection: $list) { ForEach(lists, id: \.0) { Text($0.1).tag($0.0) } }
                .labelsHidden().onChange(of: list) { _ in group = "Todos" }
            HStack {
                TextField("Buscar canal…", text: $query).textFieldStyle(.roundedBorder)
                Picker("", selection: $group) { ForEach(groups, id: \.self) { Text($0).tag($0) } }
                    .labelsHidden().frame(width: 130)
            }
            if store.catalog == nil {
                Spacer(); ProgressView("Cargando canales…"); Spacer()
            } else if items.isEmpty {
                Spacer()
                Text(list == "ahora" ? "Aún no hay programación descargada." : list == "fav" ? "Pulsa la estrella de un canal para añadirlo." : "Sin resultados.")
                    .foregroundColor(.secondary).multilineTextAlignment(.center)
                Spacer()
            } else {
                List(items) { c in
                    Row(c: c, on: pm.current?.id == c.id).onTapGesture { pm.play(c) }
                }.listStyle(.sidebar)
            }
            Text("\(items.count) canales").font(.caption).foregroundColor(.secondary)
        }
        .padding(10)
        .frame(minWidth: 300, idealWidth: 340)
    }
}

struct Detail: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var pm: PlayerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    Color.black
                    if let u = pm.embed { EmbedView(url: u) } else { PlayerView(player: pm.player) }
                }
                .aspectRatio(16 / 9, contentMode: .fit).cornerRadius(10)

                HStack(alignment: .firstTextBaseline) {
                    Text(pm.title).font(.title2.bold()).lineLimit(1)
                    Spacer()
                    if let w = pm.current?.w, let u = URL(string: w) { Link("Web oficial ↗", destination: u) }
                }
                if pm.sources.count > 1 {
                    HStack {
                        ForEach(pm.sources.indices, id: \.self) { i in
                            let x = pm.sources[i]
                            let label = kind(x) == .media ? "Fuente \(i + 1)" : (rx("youtu", x[1]) ? "YouTube" : rx("twitch", x[1]) ? "Twitch" : "Reproductor")
                            Button((i == pm.index ? "▶ " : "") + label + (x[0].contains("GEO") ? " (España)" : "")) { pm.use(i) }
                        }
                    }
                }
                Text(pm.message).foregroundColor(.secondary)

                if let c = pm.current, let n = store.onNow(c) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("AHORA · \(hm(n.cur.a))–\(hm(n.cur.b))").font(.caption.bold()).foregroundColor(accent)
                        Text(n.cur.t).font(.headline)
                        if !n.cur.d.isEmpty { Text(n.cur.d).font(.callout).foregroundColor(.secondary) }
                        ProgressView(value: min(1, max(0, (store.now.timeIntervalSince1970 - n.cur.a) / max(1, n.cur.b - n.cur.a)))).tint(accent)
                        ForEach(n.next, id: \.self) { p in
                            HStack(alignment: .top) { Text(hm(p.a)).foregroundColor(.blue).frame(width: 46, alignment: .leading); Text(p.t) }.font(.callout)
                        }
                    }
                    .padding(12).background(Color.primary.opacity(0.05)).cornerRadius(10)
                }
            }.padding(16)
        }
        .frame(minWidth: 520)
    }
}

struct NetSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var pm: PlayerModel
    @State var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Abrir ubicación de red").font(.headline)
            TextField("https://…/directo.m3u8", text: $text).textFieldStyle(.roundedBorder).frame(width: 460)
                .onSubmit(go)
            if !store.recents.isEmpty {
                Text("Recientes").font(.caption).foregroundColor(.secondary)
                ForEach(store.recents.prefix(6), id: \.self) { r in
                    Button(r) { text = r; go() }.buttonStyle(.link).lineLimit(1)
                }
            }
            HStack { Spacer(); Button("Cancelar") { pm.showNet = false }.keyboardShortcut(.cancelAction)
                Button("Abrir", action: go).keyboardShortcut(.defaultAction) }
        }
        .padding(20)
        .onAppear { if let s = NSPasteboard.general.string(forType: .string), s.hasPrefix("http") { text = s } }
    }
    func go() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t), u.scheme != nil else { return }
        store.addRecent(t); pm.showNet = false; pm.open(u)
    }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var pm: PlayerModel
    var body: some View {
        NavigationView { Sidebar(); Detail() }
            .frame(minWidth: 900, minHeight: 560)
            .sheet(isPresented: $pm.showNet) { NetSheet() }
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
                guard let p = providers.first else { return false }
                _ = p.loadObject(ofClass: URL.self) { u, _ in if let u = u { DispatchQueue.main.async { pm.open(u) } } }
                return true
            }
            .onAppear {
                AppDelegate.pm = pm
                if let u = AppDelegate.pending { AppDelegate.pending = nil; pm.open(u) }
                else if let last = UserDefaults.standard.string(forKey: "last"),
                        let c = (store.catalog?.tdt ?? []).first(where: { $0.id == last }), c.playable { pm.play(c) }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var pm: PlayerModel?
    static var pending: URL?
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let u = urls.first else { return }
        if let pm = AppDelegate.pm { pm.open(u) } else { AppDelegate.pending = u }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

func openFile(_ pm: PlayerModel) {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.movie, .audio, .audiovisualContent]
    p.allowsMultipleSelection = false
    if p.runModal() == .OK, let u = p.url { pm.open(u) }
}

@main
struct LibrePlayerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject var store = Store()
    @StateObject var pm = PlayerModel()

    var body: some Scene {
        WindowGroup("LibrePlayer") {
            ContentView().environmentObject(store).environmentObject(pm)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Abrir archivo…") { openFile(pm) }.keyboardShortcut("o")
                Button("Abrir ubicación de red…") { pm.showNet = true }.keyboardShortcut("n")
                Divider()
                Button("Actualizar canales") { store.refresh() }.keyboardShortcut("r")
            }
            CommandMenu("Reproducción") {
                Button("Reproducir / Pausa") {
                    if pm.player.timeControlStatus == .playing { pm.player.pause() } else { pm.player.play() }
                }.keyboardShortcut("p")
                Button("Detener") { pm.stop() }.keyboardShortcut(".")
                Button("Silenciar") { pm.player.isMuted.toggle() }.keyboardShortcut("m", modifiers: [.command, .option])
            }
        }
    }
}
