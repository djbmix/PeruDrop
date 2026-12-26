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
    case "top": return L("Lo más escuchado", "Most played")
    case "settings": return L("Configuración", "Settings")
    case "crate": return L("Mi crate", "My crate")
    default: return L("Estrenos", "New releases")
    }
  }

  var body: some View {
    NavigationSplitView {
      List(selection: $tab) {
        Label(L("Estrenos", "New releases"), systemImage: "sparkles").tag("new")
        Label(L("Lo más escuchado", "Most played"), systemImage: "chart.bar.fill").tag("top")
        Label(L("Mi crate", "My crate"), systemImage: "tray.full.fill").tag("crate")
        Label(L("Configuración", "Settings"), systemImage: "gearshape.fill").tag("settings")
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

        if current == "settings" {
          SettingsView().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if store.loading && current != "crate" {
          ProgressView(L("Comparando fuentes…", "Comparing sources…")).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if shown.isEmpty {
          note(L("No hay canciones aquí. Pulsa Actualizar.", "No songs here. Press Refresh."))
        } else {
          ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 18)], spacing: 22) {
              ForEach(Array(shown.enumerated()), id: \.element.id) { card($0.element, $0.offset + 1) }
            }.padding()
          }
        }
        if current == "new" || current == "top" {
          Text(store.status).font(.caption).foregroundStyle(.secondary).padding(8)
        }
      }
      .searchable(text: $text)
      .toolbar { Button { reload += 1 } label: { Label(L("Actualizar", "Refresh"), systemImage: "arrow.clockwise") } }
    }
    .tint(pink)
    .task(id: "\(current)|\(reload)") {
      genre = ""
      if current == "new" || current == "top" {
        await store.load(current, artists: artists, key: key, days: days)
      }
    }
  }

  func note(_ s: String) -> some View {
    Text(s).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  func card(_ t: Track, _ n: Int) -> some View {
    let saved = store.crate.contains { $0.id == t.id }
    return VStack(alignment: .leading, spacing: 6) {
      Color.clear.aspectRatio(1, contentMode: .fit)
        .overlay(AsyncImage(url: URL(string: t.art.replacingOccurrences(of: "100x100", with: "400x400"))) { $0.resizable().scaledToFill() }
          placeholder: { LinearGradient(colors: [pink, teal], startPoint: .top, endPoint: .bottom) })
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .topLeading) {
          if current == "top" { Text("\(n)").font(.title.weight(.black)).foregroundStyle(.white).padding(10).shadow(radius: 4) }
        }
      Text(t.title).font(.headline).lineLimit(1)
      Text(t.artist).foregroundStyle(.secondary).lineLimit(1)
      Text((t.sources ?? []).joined(separator: " + ")).font(.caption.bold()).foregroundStyle(teal)
      HStack(spacing: 14) {
        if t.preview != nil || t.appleID != nil {
          Button { Task { await store.play(t) } } label: { Image(systemName: store.playing == t.id ? "stop.circle.fill" : "play.circle.fill").font(.title) }
        }
        if let u = URL(string: t.link) { Link(destination: u) { Image(systemName: "arrow.up.right.square") } }
        Spacer()
        Button { store.toggle(t) } label: { Image(systemName: saved ? "star.fill" : "star").foregroundStyle(pink) }
      }.buttonStyle(.borderless)
    }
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
  @AppStorage("spID") private var spID = ""
  @AppStorage("spSecret") private var spSecret = ""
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
      TextField("Spotify Client ID", text: $spID)
      SecureField("Spotify Client Secret", text: $spSecret)
      Button(L("Buscar actualizaciones", "Check for updates")) { Task { await check() } }
      Text(status).foregroundStyle(.secondary)
    }
    .padding(24).frame(width: 480)
  }

  func check() async {
    struct Release: Decodable { let tag_name: String }
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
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
