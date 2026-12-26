import Foundation
import AVFoundation

struct Track: Identifiable, Codable, Hashable {
  let id: String
  let title, artist, art, link, genre, date: String
  var preview: String?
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
                 date: String((releaseDate ?? "").prefix(10)), preview: previewUrl)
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

@MainActor final class Store: ObservableObject {
  @Published var tracks: [Track] = []
  @Published var loading = false
  @Published var failed = false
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

  func load(_ tab: String, artists: String, key: String, days: Int) async {
    request += 1
    let mine = request
    tracks = []; failed = false; loading = true
    var found: [Track] = []
    do {
      if tab == "top" {
        let f: Feed = try await get("https://rss.marketingtools.apple.com/api/v2/pe/music/most-played/100/songs.json")
        found = f.feed.results.map {
          Track(id: $0.id, title: $0.name, artist: $0.artistName, art: $0.artworkUrl100 ?? "",
                link: $0.url ?? "", genre: $0.genres?.first?.name ?? "", date: $0.releaseDate ?? "")
        }
      } else if tab == "new" {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd"
        let since = format.string(from: Date().addingTimeInterval(-Double(days) * 86400))
        for name in artists.split(separator: ",").prefix(9) {
          let a: Search = try await get("https://itunes.apple.com/search",
            ["term": name.trimmingCharacters(in: .whitespaces), "entity": "musicArtist", "country": "pe", "limit": "1"])
          guard let id = a.results.first?.artistId else { continue }
          let s: Search = try await get("https://itunes.apple.com/lookup",
            ["id": String(id), "entity": "song", "sort": "recent", "limit": "25", "country": "pe"])
          found += s.results.compactMap(\.track).filter { $0.date >= since }
          if mine != request { return }
        }
        var seen = Set<String>()
        found = found.filter { seen.insert($0.id).inserted }.sorted { $0.date > $1.date }
      } else if tab == "youtube" {
        let y: YT = try await get("https://www.googleapis.com/youtube/v3/videos",
          ["part": "snippet", "chart": "mostPopular", "regionCode": "PE",
           "videoCategoryId": "10", "maxResults": "50", "key": key])
        found = y.items.map {
          Track(id: $0.id, title: $0.snippet.title, artist: $0.snippet.channelTitle,
                art: $0.snippet.thumbnails.medium?.url ?? "",
                link: "https://music.youtube.com/watch?v=\($0.id)", genre: "",
                date: String($0.snippet.publishedAt.prefix(10)))
        }
      }
    } catch { if mine == request { failed = true } }
    if mine == request { tracks = found; loading = false }
  }

  func play(_ t: Track) async {
    if playing == t.id { player?.pause(); playing = nil; return }
    player?.pause()
    playing = t.id
    var url = t.preview
    if url == nil {
      let s: Search? = try? await get("https://itunes.apple.com/lookup", ["id": t.id, "country": "pe"])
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
