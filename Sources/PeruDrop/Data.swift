import Foundation
import AVFoundation

struct Track: Identifiable, Codable, Hashable {
  let id: String
  let title, artist, art, link: String; var genre: String; let date: String
  var preview: String?
  var sources: [String]? = nil
  var appleID: String? = nil
}

private struct Search: Decodable { let results: [Item] }
private struct Item: Decodable {
  let wrapperType: String?
  let artistId, trackId: Int?
  let trackName, artistName, artworkUrl100, trackViewUrl, primaryGenreName, releaseDate, previewUrl: String?
  var track: Track? {
    guard wrapperType == "track", let i = trackId, let t = trackName else { return nil }
    return Track(id: String(i), title: t, artist: artistName ?? "", art: artworkUrl100 ?? "",
                 link: trackViewUrl ?? "", genre: primaryGenreName ?? "",
                 date: String((releaseDate ?? "").prefix(10)), preview: previewUrl, appleID: String(i))
  }
}
private struct Feed: Decodable {
  struct Body: Decodable { let results: [Song] }
  struct Song: Decodable {
    struct Genre: Decodable { let name: String }
    let id, name, artistName: String
    let artworkUrl100, url, releaseDate: String?
    let genres: [Genre]?
  }
  let feed: Body
}
private struct YT: Decodable {
  struct Video: Decodable {
    struct Snippet: Decodable {
      struct Thumbs: Decodable { struct T: Decodable { let url: String }; let medium: T? }
      let title, channelTitle, publishedAt: String
      let thumbnails: Thumbs
    }
    let id: String
    let snippet: Snippet
  }
  let items: [Video]
}

private struct DZ: Decodable {
  struct Named: Decodable { let name: String }
  struct Album: Decodable { let cover_medium: String? }
  struct Item: Decodable { let id: Int; let title: String; let artist: Named; let album: Album?; let cover_medium, link, preview, release_date: String? }
  let data: [Item]
}
private struct Token: Decodable { let access_token: String }
private struct SP: Decodable {
  struct Named: Decodable { let name: String }
  struct Img: Decodable { let url: String }
  struct Album: Decodable { let id, name, release_date: String; let artists: [Named]; let images: [Img]; let external_urls: [String: String] }
  struct Page: Decodable { let items: [Album] }
  let albums: Page
}

@MainActor final class Store: ObservableObject {
  @Published var tracks: [Track] = []
  @Published var loading = false
  @Published var playing: String?
  @Published var crate: [Track] = [] { didSet {
    UserDefaults.standard.set(try? JSONEncoder().encode(crate), forKey: "crate") } }
  private var player: AVPlayer?
  private var request = 0

  init() {
    if let d = UserDefaults.standard.data(forKey: "crate"),
       let c = try? JSONDecoder().decode([Track].self, from: d) { crate = c }
  }

  private func get<T: Decodable>(_ base: String, _ query: [String: String] = [:]) async throws -> T {
    var c = URLComponents(string: base)!
    if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
    let (data, response) = try await URLSession.shared.data(from: c.url!)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
    return try JSONDecoder().decode(T.self, from: data)
  }

  @Published var status = ""

  private func apple() async throws -> [Track] {
    let f: Feed = try await get("https://rss.marketingtools.apple.com/api/v2/pe/music/most-played/100/songs.json")
    return f.feed.results.map {
      Track(id: "a" + $0.id, title: $0.name, artist: $0.artistName, art: $0.artworkUrl100 ?? "",
            link: $0.url ?? "", genre: $0.genres?.first?.name ?? "", date: $0.releaseDate ?? "", appleID: $0.id)
    }
  }
  private func appleArtists(_ artists: String) async throws -> [Track] {
    var out: [Track] = []
    for name in artists.split(separator: ",").prefix(9) {
      let a: Search = try await get("https://itunes.apple.com/search",
        ["term": name.trimmingCharacters(in: .whitespaces), "entity": "musicArtist", "country": "pe", "limit": "1"])
      guard let id = a.results.first?.artistId else { continue }
      let s: Search = try await get("https://itunes.apple.com/lookup",
        ["id": String(id), "entity": "song", "sort": "recent", "limit": "25", "country": "pe"])
      out += s.results.compactMap(\.track)
    }
    return out
  }
  private func deezer(_ path: String) async throws -> [Track] {
    let r: DZ = try await get("https://api.deezer.com/" + path, ["limit": "100"])
    return r.data.map {
      Track(id: "d\($0.id)", title: $0.title, artist: $0.artist.name, art: $0.cover_medium ?? $0.album?.cover_medium ?? "",
            link: $0.link ?? "", genre: "", date: $0.release_date ?? "", preview: $0.preview)
    }
  }
  private func youtube(_ key: String) async throws -> [Track] {
    let y: YT = try await get("https://www.googleapis.com/youtube/v3/videos",
      ["part": "snippet", "chart": "mostPopular", "regionCode": "PE", "videoCategoryId": "10", "maxResults": "50", "key": key])
    return y.items.map {
      let parts = $0.snippet.title.components(separatedBy: " - ")
      let split = parts.count > 1
      return Track(id: "y" + $0.id, title: split ? parts[1] : parts[0], artist: split ? parts[0] : $0.snippet.channelTitle,
        art: $0.snippet.thumbnails.medium?.url ?? "", link: "https://music.youtube.com/watch?v=\($0.id)",
        genre: "", date: String($0.snippet.publishedAt.prefix(10)))
    }
  }
  private func spotify(_ id: String, _ secret: String) async throws -> [Track] {
    var q = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
    q.httpMethod = "POST"
    q.setValue("Basic " + Data("\(id):\(secret)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
    q.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    q.httpBody = Data("grant_type=client_credentials".utf8)
    let (d, _) = try await URLSession.shared.data(for: q)
    let token = try JSONDecoder().decode(Token.self, from: d).access_token
    var s = URLRequest(url: URL(string: "https://api.spotify.com/v1/search?q=tag%3Anew&type=album&market=PE&limit=10")!)
    s.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    let (r, _) = try await URLSession.shared.data(for: s)
    return try JSONDecoder().decode(SP.self, from: r).albums.items.map {
      Track(id: "s" + $0.id, title: $0.name, artist: $0.artists.first?.name ?? "", art: $0.images.first?.url ?? "",
            link: $0.external_urls["spotify"] ?? "", genre: "", date: $0.release_date)
    }
  }

  private func match(_ t: Track) -> String {
    func clean(_ s: String) -> String {
      s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        .replacingOccurrences(of: #"\(.*?\)|\[.*?\]| - single| feat\..*| ft\..*"#, with: "", options: .regularExpression)
        .filter { $0.isLetter || $0.isNumber || $0 == "," || $0 == "&" }
    }
    let first = clean(t.artist).split(whereSeparator: { $0 == "," || $0 == "&" }).first.map(String.init) ?? ""
    return clean(t.title) + "|" + first
  }
  private func merge(_ lists: [(String, [Track])]) -> [Track] {
    var all: [String: Track] = [:]
    var score: [String: Int] = [:]
    for (source, list) in lists {
      for (rank, t) in list.enumerated() {
        let k = match(t)
        var m = all[k] ?? t
        if !(m.sources ?? []).contains(source) {
          m.sources = (m.sources ?? []) + [source]
          score[k, default: 0] += 1000 + max(0, 100 - rank)
        }
        if m.preview == nil { m.preview = t.preview }
        if m.appleID == nil { m.appleID = t.appleID }
        if m.genre.isEmpty { m.genre = t.genre }
        all[k] = m
      }
    }
    return all.keys.sorted { (score[$0]!, all[$0]!.date) > (score[$1]!, all[$1]!.date) }.map { all[$0]! }
  }

  func load(_ tab: String, artists: String, key: String, days: Int) async {
    request += 1
    let mine = request
    tracks = []; loading = true; status = ""
    var lists: [(String, [Track])] = []
    var notes: [String] = []
    func add(_ name: String, _ job: () async throws -> [Track]) async {
      do { let r = try await job(); lists.append((name, r)); notes.append("\(name) ✓") }
      catch { notes.append("\(name) ✗") }
    }
    let d = UserDefaults.standard
    let isNew = tab == "new"
    await add("Apple") { try await apple() }
    await add("Deezer") { try await deezer(isNew ? "editorial/0/releases" : "chart/0/tracks") }
    if !key.isEmpty { await add("YouTube") { try await youtube(key) } }
    if isNew {
      await add("Apple artistas") { try await appleArtists(artists) }
      let id = d.string(forKey: "spID") ?? "", secret = d.string(forKey: "spSecret") ?? ""
      if !id.isEmpty && !secret.isEmpty { await add("Spotify") { try await spotify(id, secret) } }
      let format = DateFormatter()
      format.locale = Locale(identifier: "en_US_POSIX")
      format.dateFormat = "yyyy-MM-dd"
      let since = format.string(from: Date().addingTimeInterval(-Double(days) * 86400))
      lists = lists.map { ($0.0 == "Apple artistas" ? "Apple" : $0.0, $0.1.filter { $0.date >= since }) }
    }
    guard mine == request else { return }
    tracks = merge(lists); status = notes.joined(separator: "   "); loading = false
  }

  func play(_ t: Track) async {
    if playing == t.id { player?.pause(); playing = nil; return }
    player?.pause()
    playing = t.id
    var url = t.preview
    if url == nil {
      let s: Search? = try? await get("https://itunes.apple.com/lookup", ["id": t.appleID ?? "", "country": "pe"])
      url = s?.results.first?.previewUrl
    }
    guard playing == t.id else { return }
    guard let u = url.flatMap(URL.init(string:)) else { playing = nil; return }
    player = AVPlayer(url: u)
    player?.play()
  }

  func toggle(_ t: Track) {
    if let i = crate.firstIndex(where: { $0.id == t.id }) { crate.remove(at: i) } else { crate.append(t) }
  }
}
