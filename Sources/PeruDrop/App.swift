import SwiftUI
import AppKit
import UniformTypeIdentifiers

@main struct PeruDropApp: App {
  @StateObject private var store = Store()
  @AppStorage("theme") private var theme = "dark"
  var scheme: ColorScheme? { theme == "dark" ? .dark : theme == "light" ? .light : nil }
  var body: some Scene {
    WindowGroup { MainView().environmentObject(store).preferredColorScheme(scheme).frame(minWidth: 820, minHeight: 520) }
    Settings { SettingsView().preferredColorScheme(scheme) }
  }
}

func L(_ es: String, _ en: String) -> String {
  UserDefaults.standard.string(forKey: "lang") == "en" ? en : es
}
let pink = Color(red: 1, green: 0.18, blue: 0.55)
let teal = Color(red: 0, green: 0.72, blue: 0.70)
let defaultArtists = "Bad Bunny, Karol G, Feid, Grupo 5, Agua Marina, Daniela Darcourt, Fisher, John Summit"

struct MainView: View {
  @EnvironmentObject var store: Store
  @AppStorage("lang") private var lang = "es"
  @AppStorage("artists") private var artists = defaultArtists
  @AppStorage("ytKey") private var key = ""
  @AppStorage("days") private var days = 14
  @State private var tab: String? = "new"
  @State private var genre = ""
  @State private var text = ""
  @State private var reload = 0

  var current: String { tab ?? "new" }
  var source: [Track] { current == "crate" ? store.crate : store.tracks }
  var shown: [Track] {
    source.filter { (genre.isEmpty || $0.genre == genre) &&
      (text.isEmpty || "\($0.title) \($0.artist)".localizedCaseInsensitiveContains(text)) }
  }
  var title: String {
    switch current {
    case "top": return L("Top Perú", "Peru top")
    case "youtube": return "YouTube Perú"
    case "crate": return L("Mi crate", "My crate")
    default: return L("Estrenos", "New releases")
    }
  }

  var body: some View {
    NavigationSplitView {
      List(selection: $tab) {
        Label(L("Estrenos", "New releases"), systemImage: "sparkles").tag("new")
        Label(L("Top Perú", "Peru top"), systemImage: "chart.bar.fill").tag("top")
        Label("YouTube", systemImage: "play.rectangle.fill").tag("youtube")
        Label(L("Mi crate", "My crate"), systemImage: "tray.full.fill").tag("crate")
      }
      .navigationSplitViewColumnWidth(190)
    } detail: {
      VStack(alignment: .leading, spacing: 0) {
        HStack {
          Text(title).font(.system(size: 34, weight: .black, design: .rounded))
          Spacer()
          Picker(L("Género", "Genre"), selection: $genre) {
            Text(L("Todos", "All")).tag("")
            ForEach(Set(source.map(\.genre)).filter { !$0.isEmpty }.sorted(), id: \.self) { Text($0).tag($0) }
          }.frame(width: 220)
          if current == "crate" { Button(L("Exportar CSV", "Export CSV"), action: export).disabled(store.crate.isEmpty) }
        }
        .padding()
        .background(LinearGradient(colors: [pink.opacity(0.45), teal.opacity(0.35)], startPoint: .leading, endPoint: .trailing))

        if current == "youtube" && key.isEmpty {
          note(L("Pega tu clave de YouTube en Ajustes (⌘,).", "Paste your YouTube key in Settings (⌘,)."))
        } else if store.loading && current != "crate" {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.failed && current != "crate" {
          note(L("No se pudo cargar. Revisa tu conexión o clave y pulsa Actualizar.", "Couldn’t load. Check your connection or key, then press Refresh."))
        } else if shown.isEmpty {
          note(L("No hay canciones aquí todavía.", "No songs here yet."))
        } else {
          List(shown) { row($0) }
        }
      }
      .searchable(text: $text)
      .toolbar { Button { reload += 1 } label: { Label(L("Actualizar", "Refresh"), systemImage: "arrow.clockwise") } }
    }
    .tint(pink)
    .task(id: "\(current)|\(reload)") {
      genre = ""
      if current != "crate" && !(current == "youtube" && key.isEmpty) {
        await store.load(current, artists: artists, key: key, days: days)
      }
    }
  }

  func note(_ s: String) -> some View {
    Text(s).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  func row(_ t: Track) -> some View {
    let saved = store.crate.contains { $0.id == t.id }
    return HStack(spacing: 12) {
      AsyncImage(url: URL(string: t.art)) { $0.resizable().scaledToFill() } placeholder: { teal.opacity(0.3) }
        .frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
      VStack(alignment: .leading) {
        Text(t.title).font(.headline).lineLimit(1)
        Text(t.artist).foregroundStyle(.secondary).lineLimit(1)
      }
      Spacer()
      Text(t.genre).foregroundStyle(teal)
      Text(t.date).monospacedDigit().foregroundStyle(.secondary)
      if current != "youtube" && !t.link.contains("youtube.com") {
        Button { Task { await store.play(t) } } label: { Image(systemName: store.playing == t.id ? "stop.fill" : "play.fill") }
          .help(L("Escuchar muestra", "Play preview"))
      }
      if let u = URL(string: t.link) { Link(destination: u) { Image(systemName: "arrow.up.right.square") }.help(L("Abrir", "Open")) }
      Button { store.toggle(t) } label: { Image(systemName: saved ? "star.fill" : "star").foregroundStyle(pink) }
        .help(saved ? L("Quitar del crate", "Remove from crate") : L("Guardar en crate", "Save to crate"))
    }
    .buttonStyle(.borderless)
    .padding(.vertical, 4)
  }

  func export() {
    let panel = NSSavePanel()
    panel.nameFieldStringValue = "crate.csv"
    panel.allowedContentTypes = [.commaSeparatedText]
    guard panel.runModal() == .OK, let url = panel.url else { return }
    func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
    let lines = store.crate.map { [$0.title, $0.artist, $0.genre, $0.date, $0.link].map(q).joined(separator: ",") }
    do { try (["title,artist,genre,date,link"] + lines).joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) }
    catch { NSAlert(error: error).runModal() }
  }
}

struct SettingsView: View {
  @AppStorage("lang") private var lang = "es"
  @AppStorage("theme") private var theme = "dark"
  @AppStorage("artists") private var artists = defaultArtists
  @AppStorage("ytKey") private var key = ""
  @AppStorage("days") private var days = 14
  @State private var status = ""

  var body: some View {
    Form {
      Picker(L("Idioma", "Language"), selection: $lang) { Text("Español").tag("es"); Text("English").tag("en") }
      Picker(L("Tema", "Theme"), selection: $theme) {
        Text(L("Oscuro", "Dark")).tag("dark"); Text(L("Claro", "Light")).tag("light"); Text(L("Sistema", "System")).tag("system")
      }
      Stepper(L("Estrenos de los últimos \(days) días", "Releases from the last \(days) days"), value: $days, in: 7...60, step: 7)
      TextField(L("Artistas (máx. 9, con comas)", "Artists (max 9, comma separated)"), text: $artists, axis: .vertical)
      SecureField(L("Clave de YouTube", "YouTube key"), text: $key)
      Button(L("Buscar actualizaciones", "Check for updates")) { Task { await check() } }
      Text(status).foregroundStyle(.secondary)
    }
    .padding(24).frame(width: 480)
  }

  func check() async {
    struct Release: Decodable { let tag_name: String }
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    do {
      let url = URL(string: "https://api.github.com/repos/djbmix/PeruDrop/releases/latest")!
      let (d, _) = try await URLSession.shared.data(from: url)
      let r = try JSONDecoder().decode(Release.self, from: d)
      if r.tag_name == "v" + version { status = L("Tienes la última versión.", "You’re up to date.") }
      else {
        status = L("Hay otra versión: ", "Another version: ") + r.tag_name
        NSWorkspace.shared.open(URL(string: "https://github.com/djbmix/PeruDrop/releases/latest")!)
      }
    } catch { status = L("No encontré versiones publicadas.", "No published releases found.") }
  }
}
