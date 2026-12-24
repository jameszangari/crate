import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Engine helper

extension Engine {
    /// Starts an operation in a fresh session folder, writing its request there first.
    static func start(_ operation: String, request: [String: Any]? = nil, onEvent: @escaping ([String: Any]) -> Void, onExit: @escaping (Int32, String) -> Void) throws -> Engine {
        let session = try newSession()
        var arguments: [String] = []
        if let request {
            let url = session.appendingPathComponent("request.json")
            try JSONSerialization.data(withJSONObject: request).write(to: url, options: .atomic)
            arguments = ["--request", url.path]
        }
        return try Engine(operation, arguments: arguments, session: session, onEvent: onEvent, onExit: onExit)
    }
}

// MARK: - AI connection

/// Who comes up with song ideas: Claude Code or Codex, signed in with the producer's own plan, or Crate alone.
final class AIConnection: ObservableObject {
    struct Tool: Identifiable {
        let id: String
        let name: String
        let installed: Bool
        let signedIn: Bool
        let installURL: URL?
    }

    /// One of a plan's limits, such as the five-hour one: how much is used and when it starts over.
    struct Limit: Identifiable {
        let label: String
        let used: Double
        let resets: String?
        var id: String { label }
        var color: Color { used >= 95 ? .red : used >= 80 ? .orange : accent }
        var help: String { "\(label): \(Int(used.rounded()))% used" + (resets.map { ", resets \($0)" } ?? "") }
    }

    static let shared = AIConnection()
    @Published private(set) var tools: [Tool] = []
    /// By tool; a tool that can't report its limits isn't here.
    @Published private(set) var usage: [String: [Limit]] = [:]
    @Published private(set) var checking = false
    @Published var showSheet = false
    /// "claude", "codex" or "crate"; empty until the first check picks one.
    @Published var choice = UserDefaults.standard.string(forKey: "ideasBy") ?? "" {
        didSet { UserDefaults.standard.set(choice, forKey: "ideasBy") }
    }
    private var engine: Engine?
    private var signer: Engine?
    private var meter: Engine?
    private var measured = Date.distantPast

    init() { refresh() }

    var current: Tool? { tools.first { $0.id == choice } }
    /// What runs: the chosen tool when it's installed and signed in, otherwise Crate alone.
    var engineID: String { current.map { $0.installed && $0.signedIn ? $0.id : "crate" } ?? "crate" }
    var usesAI: Bool { engineID != "crate" }
    var label: String { current?.name ?? "Crate only" }
    var needsSignIn: Bool { current.map { $0.installed && !$0.signedIn } ?? false }
    var dot: Color { usesAI ? .green : needsSignIn ? .orange : .secondary }

    /// Asks both tools what's used, at most once a minute unless something just used some.
    func refreshUsage(now: Bool = false) {
        guard meter == nil, now || Date().timeIntervalSince(measured) > 60 else { return }
        measured = Date()
        meter = try? Engine.start("ai-usage", onEvent: { [weak self] event in
            guard event["event"] as? String == "ai_usage" else { return }
            self?.usage = (event["usage"] as? [String: [[String: Any]]] ?? [:]).mapValues { limits in
                limits.map { Limit(label: $0["label"] as? String ?? "", used: $0["used"] as? Double ?? 0, resets: $0["resets"] as? String) }
            }
        }, onExit: { [weak self] _, _ in self?.meter = nil })
    }

    func refresh() {
        refreshUsage()
        guard engine == nil else { return }
        checking = true
        do {
            engine = try Engine.start("ai-status", onEvent: { [weak self] event in
                guard let self, event["event"] as? String == "ai" else { return }
                self.tools = (event["tools"] as? [[String: Any]] ?? []).map {
                    Tool(id: $0["id"] as? String ?? "", name: $0["name"] as? String ?? "", installed: $0["installed"] as? Bool ?? false,
                         signedIn: $0["signed_in"] as? Bool ?? false, installURL: ($0["install_url"] as? String).flatMap(URL.init(string:)))
                }
                // The first time, use what's already set up: a signed-in tool, then an installed one, then Crate alone.
                if self.choice.isEmpty {
                    self.choice = self.tools.first(where: \.signedIn)?.id ?? self.tools.first(where: \.installed)?.id ?? "crate"
                }
            }, onExit: { [weak self] _, _ in
                self?.engine = nil
                self?.checking = false
            })
        } catch {
            checking = false
        }
    }

    func signIn(_ id: String) {
        choice = id
        do {
            signer = try Engine.start("ai-sign-in", request: ["tool": id], onEvent: { event in
                if event["event"] as? String == "error" { toast(.error, "Couldn’t start signing in", event["message"] as? String ?? "") }
            }, onExit: { [weak self] _, _ in self?.signer = nil })
            toast(.info, "Finish signing in in your browser", "A Terminal window opened the sign-in. When it says Done, come back to Crate.")
        } catch {
            toast(.error, "Couldn’t start signing in", error.localizedDescription)
        }
    }
}

// MARK: - Recommend model

struct StudiedBeat {
    var id: String
    var path: String
    var title: String
    var key: String?
    var bpm: Double?
    var duration: Double
    var warnings: [String]
    var chips: [String]
    var report: String
    var images: [String]

    init(_ entry: [String: Any]) {
        id = entry["id"] as? String ?? UUID().uuidString
        path = entry["path"] as? String ?? ""
        title = entry["title"] as? String ?? "Beat"
        key = entry["key"] as? String
        bpm = entry["bpm"] as? Double
        duration = entry["duration"] as? Double ?? 0
        warnings = entry["warnings"] as? [String] ?? []
        chips = entry["chips"] as? [String] ?? []
        report = entry["report"] as? String ?? ""
        images = entry["images"] as? [String] ?? []
    }

    var dictionary: [String: Any] {
        var entry: [String: Any] = ["id": id, "path": path, "title": title, "duration": duration, "warnings": warnings, "chips": chips, "report": report, "images": images]
        if let key { entry["key"] = key }
        if let bpm { entry["bpm"] = bpm }
        return entry
    }

    var keyUnsure: Bool { warnings.contains { $0.lowercased().contains("key") } }
    var bpmUnsure: Bool { warnings.contains { $0.range(of: "tempo|bpm|beat", options: [.regularExpression, .caseInsensitive]) != nil } }
}

struct Pick: Identifiable {
    let id: Int
    let artist: String
    let song: String
    let year: String?
    let why: String?
    let cadence: String?
    let wholeVocal: String?
    let ableton: String?
    let originalBPM: Double?
    let gridBPM: Double?
    let tempoChange: Double?
    let key: String?
    let keyRelation: String?
    let semitones: Int?
    let sources: [(name: String, url: URL)]
    let catalog: [String: Any]?
    let youtube: URL?
    /// The YouTube search to download from when Crate couldn't find the video itself.
    let searchQuery: String?
    /// Whether the YouTube link is the explicit version: from YouTube Music, or nil when Crate couldn't check.
    let explicit: Bool?

    init(_ entry: [String: Any], index: Int) {
        id = index
        artist = entry["artist"] as? String ?? ""
        song = entry["song"] as? String ?? ""
        func text(_ name: String) -> String? { (entry[name] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }
        year = text("year")
        why = text("why")
        cadence = text("cadence")
        wholeVocal = text("whole_vocal")
        ableton = text("ableton")
        originalBPM = entry["original_bpm"] as? Double
        gridBPM = entry["grid_bpm"] as? Double
        tempoChange = entry["tempo_change"] as? Double
        key = text("key")
        keyRelation = text("key_relation")
        semitones = entry["semitones"] as? Int
        sources = (entry["sources"] as? [[String: Any]] ?? []).compactMap { source in
            guard let url = (source["url"] as? String).flatMap(URL.init(string:)) else { return nil }
            return (source["name"] as? String ?? url.host ?? "Source", url)
        }
        catalog = entry["catalog"] as? [String: Any]
        let video = entry["youtube"] as? [String: Any]
        youtube = (video?["url"] as? String).flatMap(URL.init(string:))
        searchQuery = video?["search"] as? Bool == true ? (video?["query"] as? String ?? "\(artist) \(song)") : nil
        explicit = video?["explicit"] as? Bool
    }

    var name: String { "\(artist) — \(song)" }
    /// Half or double time, not just a rounding difference.
    var onOtherGrid: Bool { if let gridBPM, let originalBPM { return abs(gridBPM - originalBPM) > 0.05 } else { return false } }
    var noTempoChange: Bool { tempoChange.map { abs($0) < 0.05 } ?? false }
    var noPitchChange: Bool { semitones == 0 }
    /// One note away from the beat’s key: the vocal stays at its own pitch, but the hook is worth a listen.
    var closeKey: Bool { keyRelation == "Close key" }

    var tempoText: String {
        guard let tempoChange else { return "Tempo unknown" }
        return noTempoChange ? "No tempo change" : String(format: "%+.1f%% tempo", tempoChange)
    }

    var pitchText: String? {
        guard let semitones else { return keyRelation == nil ? nil : closeKey ? "original pitch, one note apart from your beat’s key, so check the hook" : "check the hook against the beat" }
        return semitones == 0 ? "original pitch" : "\(semitones > 0 ? "+" : "−")\(abs(semitones)) semitone\(abs(semitones) == 1 ? "" : "s") would match the key"
    }

    /// What it takes to fit the beat, in a few words: “Fits as is”, or just the changes it needs.
    var fit: String {
        if noTempoChange && noPitchChange { return "Fits as is" }
        let tempo = tempoChange.flatMap { abs($0) < 0.05 ? nil : String(format: "%+.1f%% tempo", $0) }
        let pitch = semitones.flatMap { $0 == 0 ? nil : "\($0 > 0 ? "+" : "−")\(abs($0)) semitone\(abs($0) == 1 ? "" : "s")" }
        let parts = [tempo, pitch ?? (semitones == nil ? (key == nil ? "key unknown" : closeKey ? "close key" : "check the key") : nil)].compactMap { $0 }
        guard !parts.isEmpty else { return "Tempo unknown" }
        let text = parts.joined(separator: " · ").replacingOccurrences(of: "-", with: "−")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The same in full, for the details.
    var numbers: String {
        var parts: [String] = []
        if let originalBPM { parts.append("Originally \(formatBPM(originalBPM)) BPM" + (onOtherGrid ? ", which is \(formatBPM(gridBPM)) on your grid" : "")) }
        if let key { parts.append("\(key)" + (keyRelation.map { " (\($0.lowercased()))" } ?? "")) }
        parts.append(tempoText)
        if let pitchText { parts.append(pitchText.prefix(1).uppercased() + pitchText.dropFirst()) }
        return parts.joined(separator: ". ") + "." + (catalogText.map { " " + $0 } ?? "")
    }

    var catalogFilled: Bool { catalog?["filled"] as? Bool == true }
    var catalogAgrees: Bool { catalog?["agrees_tempo"] as? Bool == true && catalog?["agrees_key"] as? Bool == true }
    var catalogText: String? {
        guard let catalog else { return nil }
        let values = "\(catalog["key"] as? String ?? "unknown key"), \(formatBPM(catalog["bpm"] as? Double)) BPM"
        if catalogFilled { return "These come from Spotify’s catalog, because the search had no reliable ones." }
        return catalogAgrees ? "Spotify’s catalog agrees." : "Spotify’s catalog says \(values), so check by ear."
    }

    /// The link Download gets: the video, or a top-result YouTube search.
    var downloadLink: String? { searchQuery.map { "ytsearch1:" + $0 } ?? youtube?.absoluteString }
}

/// Saved Spotify playlists, albums and songs, for picking from “My playlists”. Kept in the file Match used.
final class PlaylistStore: ObservableObject {
    @Published private(set) var sources: [[String: Any]] = []
    @Published var link = ""
    @Published private(set) var adding = false
    private var engine: Engine?
    private static let url = support.appendingPathComponent("match-sources.json")

    init() {
        let saved = (try? Data(contentsOf: Self.url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        sources = (saved?["sources"] as? [[String: Any]] ?? []).filter { $0["kind"] as? String != "discover" }
    }

    static func enabled(_ source: [String: Any]) -> Bool { source["enabled"] as? Bool ?? true }

    /// Each song in the switched-on sources once, with the key and BPM already looked up where there is one.
    var songs: [[String: Any]] {
        var seen = Set<String>()
        var result: [[String: Any]] = []
        for source in sources where Self.enabled(source) {
            for track in source["tracks"] as? [[String: Any]] ?? [] {
                guard let id = track["id"] as? String, seen.insert(id).inserted else { continue }
                var song: [String: Any] = ["id": id, "name": track["name"] as? String ?? "", "artist": (track["artists"] as? [String] ?? []).joined(separator: ", ")]
                if let key = track["key"] { song["key"] = key }
                if let bpm = track["bpm"] { song["bpm"] = bpm }
                result.append(song)
            }
        }
        return result
    }

    private func save() {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? JSONSerialization.data(withJSONObject: ["sources": sources]).write(to: Self.url, options: .atomic)
    }

    func add() {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, engine == nil else { NSSound.beep(); return }
        adding = true
        do {
            engine = try Engine.start("spotify-lookup", request: ["text": text], onEvent: { [weak self] event in
                guard let self else { return }
                switch event["event"] as? String {
                case "lookup":
                    for source in (event["sources"] as? [[String: Any]] ?? []).reversed() {
                        self.sources.removeAll { $0["id"] as? String == source["id"] as? String }
                        self.sources.insert(source, at: 0)
                    }
                    self.save()
                    self.link = ""
                    let failed = event["failed"] as? [String] ?? []
                    if !failed.isEmpty { toast(.warning, "Some links couldn’t be read", failed.joined(separator: "\n\n")) }
                case "error": toast(.error, "Couldn’t add that link", event["message"] as? String ?? "")
                default: break
                }
            }, onExit: { [weak self] _, _ in
                self?.engine = nil
                self?.adding = false
            })
        } catch {
            adding = false
            toast(.error, "Couldn’t add that link", error.localizedDescription)
        }
    }

    func toggle(_ id: String) {
        guard let index = sources.firstIndex(where: { $0["id"] as? String == id }) else { return }
        sources[index]["enabled"] = !Self.enabled(sources[index])
        save()
    }

    func remove(_ id: String) {
        sources.removeAll { $0["id"] as? String == id }
        save()
    }
}

/// Artists the picks must come from, each with their ten most-played songs on Spotify.
final class ArtistStore: ObservableObject {
    static let limit = 5
    @Published var chosen: [[String: Any]] = []
    @Published var query = ""
    @Published private(set) var searching = false
    @Published var results: [[String: Any]] = []
    @Published var showResults = false
    /// Recently used artists, kept without their songs, which are read again when one is added back.
    @Published private(set) var recent: [[String: Any]] = (UserDefaults.standard.array(forKey: "recommendRecentArtists") as? [[String: Any]]) ?? []
    private var engine: Engine?

    var full: Bool { chosen.count >= Self.limit }
    var names: [String] { chosen.compactMap { $0["name"] as? String } }
    var suggestions: [[String: Any]] {
        let ids = Set(chosen.compactMap { $0["id"] as? String })
        return recent.filter { !ids.contains($0["id"] as? String ?? "") }
    }

    func search() { lookUp(query.trimmingCharacters(in: .whitespacesAndNewlines)) }

    func addRecent(_ artist: [String: Any]) {
        guard let id = artist["id"] as? String else { return }
        lookUp("spotify:artist:\(id)")
    }

    private func lookUp(_ text: String) {
        guard !text.isEmpty, !full else { NSSound.beep(); return }
        engine?.cancel()
        searching = true
        let linked = text.contains("spotify")
        do {
            engine = try Engine.start("artist-search", request: ["text": text], onEvent: { [weak self] event in
                guard let self else { return }
                switch event["event"] as? String {
                case "artists":
                    let found = event["artists"] as? [[String: Any]] ?? []
                    // A link names the artist exactly; a typed name with just one artist of exactly that name needs no choosing.
                    let exact = found.filter { ($0["name"] as? String)?.localizedCaseInsensitiveCompare(text) == .orderedSame }
                    if linked || found.count == 1 {
                        found.forEach(self.add)
                    } else if exact.count == 1 {
                        self.add(exact[0])
                    } else {
                        self.results = found
                        self.showResults = true
                    }
                case "error": toast(.warning, "Couldn’t find that artist", event["message"] as? String ?? "")
                default: break
                }
            }, onExit: { [weak self] _, _ in
                self?.engine = nil
                self?.searching = false
            })
        } catch {
            searching = false
            toast(.error, "Couldn’t search for artists", error.localizedDescription)
        }
    }

    func add(_ artist: [String: Any]) {
        guard let id = artist["id"] as? String else { return }
        showResults = false
        query = ""
        if !chosen.contains(where: { $0["id"] as? String == id }) && !full { chosen.append(artist) }
        recent.removeAll { $0["id"] as? String == id }
        recent.insert(["id": id, "name": artist["name"] ?? "", "image": artist["image"] ?? NSNull()].compactMapValues { $0 is NSNull ? nil : $0 }, at: 0)
        recent = Array(recent.prefix(8))
        UserDefaults.standard.set(recent, forKey: "recommendRecentArtists")
    }

    func remove(_ id: String) { chosen.removeAll { $0["id"] as? String == id } }

    func forgetRecent() {
        recent = []
        UserDefaults.standard.removeObject(forKey: "recommendRecentArtists")
    }
}

final class RecommendStore: ObservableObject {
    static let defaultSteps = ["Studying your beat", "Thinking about the pocket", "Searching songs, checking BPM and key", "Choosing the best three", "Finding them on YouTube"]
    static let suggestions = ["Female vocals", "Melodic", "Rap only", "Drill", "2000s R&B", "Underground", "Big hits"]
    /// Find Different Songs' reasons and what Crate remembers for each when “Remember this” is ticked.
    static let reasons: [(label: String, memory: String)] = [
        ("Too busy", "Prefers vocals that leave space for the beat"),
        ("Wrong mood", "Wants the vocal’s mood to match the beat closely"),
        ("Too well known", "Prefers less obvious songs over big hits"),
        ("Flow doesn’t sit", "Cares most about how the flow sits in the pocket"),
        ("Wrong era", "Wants the era of the vocal to suit the beat’s sound"),
    ]

    @Published var beat: StudiedBeat? {
        didSet { if beat?.path != oldValue?.path { player.stop() } }
    }
    let player = BeatPlayer()
    @Published private(set) var studyingName: String?
    @Published private(set) var studyStep = ""
    @Published var prompt = ""
    @Published var optionsOpen = UserDefaults.standard.bool(forKey: "recommendOptionsOpen") {
        didSet { UserDefaults.standard.set(optionsOpen, forKey: "recommendOptionsOpen") }
    }
    @Published var onlyPlaylists = UserDefaults.standard.bool(forKey: "recommendOnlyPlaylists") {
        didSet { UserDefaults.standard.set(onlyPlaylists, forKey: "recommendOnlyPlaylists") }
    }
    @Published var exactOnly = UserDefaults.standard.bool(forKey: "recommendExactOnly") {
        didSet { UserDefaults.standard.set(exactOnly, forKey: "recommendExactOnly") }
    }
    /// The most web searches and page reads the AI may make, or 0 for no limit.
    static let lookupLimits = [0, 30, 20, 10]
    @Published var lookupLimit = UserDefaults.standard.integer(forKey: "recommendLookupLimit") {
        didSet { UserDefaults.standard.set(lookupLimit, forKey: "recommendLookupLimit") }
    }
    @Published var letAIStudy = UserDefaults.standard.object(forKey: "recommendLetAIStudy") as? Bool ?? true {
        didSet { UserDefaults.standard.set(letAIStudy, forKey: "recommendLetAIStudy") }
    }
    @Published private(set) var working = false
    @Published private(set) var steps = defaultSteps
    @Published private(set) var step = 0
    /// What each step has reported, such as “32 look-ups”, kept once the step is done.
    @Published private(set) var details: [Int: String] = [:]
    /// What the AI is doing right now, newest last, and the last thing it said in its own words.
    @Published private(set) var activity: [Activity] = []
    @Published private(set) var note: String?
    /// How long this search should take, from recent ones with the same tool.
    @Published private(set) var expected: Double = 120
    @Published private(set) var startedAt = Date()
    @Published private(set) var answer: [String: Any]?
    @Published private(set) var answerEngine = "crate"
    @Published private(set) var answerPrompt = ""
    /// Every beat ever added, with its picks if it has any, last used first.
    @Published private(set) var history: [[String: Any]] = []
    /// Kept here so it is still set when coming back from a beat.
    @Published var beatFilter = BeatFilter()
    @Published var beatSort = BeatSort(rawValue: UserDefaults.standard.string(forKey: "recommendBeatSort") ?? "") ?? .opened {
        didSet { UserDefaults.standard.set(beatSort.rawValue, forKey: "recommendBeatSort") }
    }
    @Published private(set) var memory = UserDefaults.standard.stringArray(forKey: "recommendMemory") ?? [] {
        didSet { UserDefaults.standard.set(memory, forKey: "recommendMemory") }
    }
    /// Results arrived while another tab was showing.
    @Published var unseen = false
    @Published var showTryAgain = false
    @Published var showMemory = false
    let playlists = PlaylistStore()
    let artists = ArtistStore()
    @Published private(set) var answerArtists: [String] = []
    private var answerArtistData: [[String: Any]] = []
    weak var app: AppModel?
    private var engine: Engine?
    /// Looks up saved picks' links again; see `refreshLinks`.
    private var linker: Engine?
    private var stopping = false
    private static let historyWriter = DispatchQueue(label: "recommend-history")
    private static let historyURL = support.appendingPathComponent("recommend-history.json")
    private static let beatsFolder = support.appendingPathComponent("Recommend")

    init() {
        let saved = (try? Data(contentsOf: Self.historyURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }
        history = saved ?? []
    }

    var busy: Bool { engine != nil }
    var picks: [Pick] { (answer?["picks"] as? [[String: Any]] ?? []).enumerated().map { Pick($0.element, index: $0.offset) } }

    /// Songs the same search checked that just missed the picks, numbered on from them.
    var more: [Pick] { (answer?["more"] as? [[String: Any]] ?? []).enumerated().map { Pick($0.element, index: picks.count + $0.offset) } }

    static let moreStep = 5

    /// How many of those are open. Answers saved by the first version of this only kept an open or closed flag.
    var moreShown: Int { min(more.count, answer?["more_shown"] as? Int ?? (answer?["showing_more"] as? Bool == true ? more.count : 0)) }

    /// Opens the next few, or closes them all. Once seen they count as suggested, so Find Different Songs brings new songs.
    func showMore(_ count: Int) {
        guard let beat, answer != nil else { return }
        answer?["more_shown"] = max(0, min(more.count, count))
        guard let index = history.firstIndex(where: { ($0["beat"] as? [String: Any])?["id"] as? String == beat.id }) else { return }
        let previous = suggested(for: beat)
        history[index]["answer"] = answer
        history[index]["suggested"] = previous + more.prefix(moreShown).map(\.name).filter { !previous.contains($0) }
        saveHistory()
    }

    func text(_ name: String) -> String? { (answer?[name] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }

    func chooseBeat() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.message = "Choose a beat. Crate listens for its key, tempo and feel."
        if panel.runModal() == .OK, let url = panel.url { study(url) }
    }

    func study(_ url: URL) {
        guard engine == nil else { NSSound.beep(); return }
        let id = UUID().uuidString
        studyingName = url.deletingPathExtension().lastPathComponent
        player.pause()
        studyStep = "Measuring key and tempo"
        var failure: String?
        do {
            engine = try Engine.start("study-beat", request: ["path": url.path, "folder": Self.beatsFolder.appendingPathComponent(id).path, "tempo_minimum": tempoMinimum], onEvent: { [weak self] event in
                guard let self else { return }
                switch event["event"] as? String {
                case "progress": self.studyStep = event["message"] as? String ?? self.studyStep
                case "studied":
                    var entry = event
                    entry["id"] = id
                    let beat = StudiedBeat(entry)
                    self.beat = beat
                    self.answer = nil
                    self.prompt = ""
                    self.artists.chosen = []
                    self.add(beat)
                case "error": failure = event["message"] as? String
                default: break
                }
            }, onExit: { [weak self] status, log in
                guard let self else { return }
                self.engine = nil
                self.studyingName = nil
                if self.beat?.id != id && status != 2 {
                    toast(.error, "Couldn’t listen to that beat", failure ?? (log.isEmpty ? "Try exporting it as WAV or MP3." : log))
                }
            })
        } catch {
            studyingName = nil
            toast(.error, "Couldn’t listen to that beat", error.localizedDescription)
        }
    }

    /// Songs already suggested for this beat, which a retry must not repeat.
    private func suggested(for beat: StudiedBeat) -> [String] {
        history.first { ($0["beat"] as? [String: Any])?["id"] as? String == beat.id }?["suggested"] as? [String] ?? []
    }

    func getIdeas(feedback: String? = nil) {
        guard let beat, engine == nil else { NSSound.beep(); return }
        let ai = AIConnection.shared
        var request: [String: Any] = ["engine": ai.engineID, "study": letAIStudy, "prompt": prompt, "exact": exactOnly, "memory": memory, "beat": beat.dictionary]
        if let feedback { request["feedback"] = feedback; request["exclude"] = suggested(for: beat) }
        if !artists.chosen.isEmpty { request["artists"] = artists.chosen }
        if lookupLimit > 0 { request["lookups"] = lookupLimit }
        if onlyPlaylists {
            let songs = playlists.songs
            guard !songs.isEmpty else {
                toast(.warning, "No playlists to pick from", "Under Options, add a Spotify playlist or album, or set “Pick songs from” back to “\(artists.chosen.isEmpty ? "Anywhere" : "Their top 10")”.")
                return
            }
            request["library"] = songs
        }
        working = true
        stopping = false
        steps = Self.defaultSteps
        step = 0
        details = [:]
        activity = []
        note = nil
        // A limit on look-ups changes how long a search takes, so each limit keeps its own times.
        let timing = ai.usesAI && lookupLimit > 0 ? "\(ai.engineID)-\(lookupLimit)" : ai.engineID
        expected = Self.expectedSeconds(timing)
        startedAt = Date()
        let previous = answer
        answer = nil
        let asked = prompt
        let askedArtists = artists.chosen
        var failure: String?
        do {
            engine = try Engine.start("recommend", request: request, onEvent: { [weak self] event in
                guard let self else { return }
                switch event["event"] as? String {
                case "recommend_progress":
                    if let steps = event["steps"] as? [String] { self.steps = steps }
                    self.step = event["step"] as? Int ?? self.step
                    if let detail = event["detail"] as? String { self.details[self.step] = detail }
                case "recommend_activity":
                    guard let kind = event["activity"] as? String, let text = event["text"] as? String else { break }
                    if kind == "note" { self.note = text } else { self.activity = (self.activity + [Activity(kind: kind, text: text)]).suffix(60) }
                case "recommendations":
                    self.answer = event["answer"] as? [String: Any]
                    self.answerEngine = event["engine"] as? String ?? "crate"
                    if let seconds = event["seconds"] as? Double { Self.recordSeconds(seconds, engine: timing) }
                    self.answerPrompt = asked
                    self.answerArtists = askedArtists.compactMap { $0["name"] as? String }
                    self.answerArtistData = askedArtists
                    self.remember(beat)
                    self.announce(beat)
                case "error": failure = event["message"] as? String
                default: break
                }
            }, onExit: { [weak self] status, log in
                guard let self else { return }
                self.engine = nil
                self.working = false
                AIConnection.shared.refreshUsage(now: true)
                if self.answer == nil {
                    if !self.stopping && status != 2 { toast(.error, "Couldn’t get song ideas", failure ?? (log.isEmpty ? "Something stopped unexpectedly. Try again." : log)) }
                    // A failed retry keeps the last picks on screen.
                    if feedback != nil { self.answer = previous }
                }
            })
        } catch {
            working = false
            answer = previous
            toast(.error, "Couldn’t get song ideas", error.localizedDescription)
        }
    }

    struct Activity: Identifiable {
        let id = UUID()
        let kind: String
        let text: String

        var icon: String {
            switch kind {
            case "check": return "music.note"
            case "read": return "globe"
            case "look": return "waveform"
            case "think": return "brain"
            case "write": return "pencil"
            default: return "magnifyingglass"
            }
        }
    }

    /// The middle of the last five runs with this tool, or a typical time before there are any.
    private static func expectedSeconds(_ engine: String) -> Double {
        let past = ((UserDefaults.standard.dictionary(forKey: "recommendSeconds")?[engine]) as? [Double] ?? []).sorted()
        if past.isEmpty, let dash = engine.firstIndex(of: "-") {
            // No times yet with this limit: guess from the times with none, cut in proportion to the limit.
            return max(30, expectedSeconds(String(engine[..<dash])) * min(1, (Double(engine[engine.index(after: dash)...]) ?? 30) / 30))
        }
        return past.isEmpty ? ["claude": 190, "codex": 95][engine] ?? 30 : max(10, past[past.count / 2])
    }

    private static func recordSeconds(_ seconds: Double, engine: String) {
        var all = UserDefaults.standard.dictionary(forKey: "recommendSeconds") ?? [:]
        all[engine] = Array(((all[engine] as? [Double] ?? []) + [seconds]).suffix(5))
        UserDefaults.standard.set(all, forKey: "recommendSeconds")
    }

    /// How full the bar is. An estimate from time, held back until the matching step is reached and never quite full.
    func progress(at date: Date) -> Double {
        let time = date.timeIntervalSince(startedAt) / expected
        let estimate = time < 1 ? time * 0.85 : 0.85 + 0.1 * (1 - exp(1 - time))
        let floor = step >= steps.count - 1 ? 0.95 : step == steps.count - 2 ? 0.85 : 0
        return min(0.98, max(0.02, estimate, floor))
    }

    func timeLeft(at date: Date) -> String {
        if step >= steps.count - 2 { return "Almost done" }
        let left = expected - date.timeIntervalSince(startedAt)
        if left >= 90 { return "About \(Int((left / 60).rounded())) minutes left" }
        if left > 45 { return "About a minute left" }
        if left > 10 { return "Less than a minute left" }
        return left > -20 ? "Almost done" : "Taking a little longer than usual"
    }

    func stop() {
        stopping = true
        engine?.cancel()
    }

    func tryAgain(reasons: [String], note: String, remember: Bool) {
        let typed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = reasons.map { $0.lowercased() } + (typed.isEmpty ? [] : ["“\(typed)”"])
        if remember {
            let additions = reasons.compactMap { reason in Self.reasons.first { $0.label == reason }?.memory } + (typed.isEmpty ? [] : ["“\(typed)”"])
            memory += additions.filter { !memory.contains($0) }
        }
        getIdeas(feedback: parts.isEmpty ? "the producer wants different options" : parts.joined(separator: "; "))
    }

    private func announce(_ beat: StudiedBeat) {
        let count = picks.count
        if app?.tab != .recommend { unseen = true }
        Attention.notify("Song ideas are ready", "\(count) \(count == 1 ? "pick" : "picks") for “\(beat.title)”.")
    }

    // MARK: History

    /// Lists a beat as soon as it has been listened to. Adding the same file again replaces it if it never got picks.
    private func add(_ beat: StudiedBeat) {
        let unused = history.filter { $0["answer"] == nil && ($0["beat"] as? [String: Any])?["path"] as? String == beat.path }
        for entry in unused { forgetFolder(entry) }
        let ids = unused.compactMap { ($0["beat"] as? [String: Any])?["id"] as? String }
        history.removeAll { ids.contains(($0["beat"] as? [String: Any])?["id"] as? String ?? "") }
        let now = Date().timeIntervalSince1970
        history.insert(["beat": beat.dictionary, "added": now, "opened": now], at: 0)
        saveHistory()
    }

    private func remember(_ beat: StudiedBeat) {
        guard let answer else { return }
        let names = picks.map(\.name)
        let previous = suggested(for: beat)
        let now = Date().timeIntervalSince1970
        let added = history.first { ($0["beat"] as? [String: Any])?["id"] as? String == beat.id }.map(BeatSort.addedAt)
        history.removeAll { ($0["beat"] as? [String: Any])?["id"] as? String == beat.id }
        history.insert(["beat": beat.dictionary, "prompt": answerPrompt, "artists": answerArtistData, "answer": answer, "engine": answerEngine, "date": now, "added": added ?? now, "opened": now, "suggested": previous + names.filter { !previous.contains($0) }], at: 0)
        saveHistory()
    }

    /// Off the main thread, as the list has no limit. Writes stay in order, and quitting waits for the last one.
    private func saveHistory() {
        let history = history
        Self.historyWriter.async {
            try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
            try? JSONSerialization.data(withJSONObject: history).write(to: Self.historyURL, options: .atomic)
        }
    }

    private func forgetFolder(_ entry: [String: Any]) {
        guard let id = (entry["beat"] as? [String: Any])?["id"] as? String, id != beat?.id else { return }
        try? FileManager.default.removeItem(at: Self.beatsFolder.appendingPathComponent(id))
    }

    func open(_ entry: [String: Any]) {
        guard !working, let saved = entry["beat"] as? [String: Any] else { return }
        beat = StudiedBeat(saved)
        answer = entry["answer"] as? [String: Any]
        answerEngine = entry["engine"] as? String ?? "crate"
        answerPrompt = entry["prompt"] as? String ?? ""
        prompt = answerPrompt
        answerArtistData = entry["artists"] as? [[String: Any]] ?? []
        answerArtists = answerArtistData.compactMap { $0["name"] as? String }
        artists.chosen = answerArtistData
        if let index = history.firstIndex(where: { ($0["beat"] as? [String: Any])?["id"] as? String == saved["id"] as? String }) {
            var opened = history.remove(at: index)
            opened["opened"] = Date().timeIntervalSince1970
            history.insert(opened, at: 0)
            saveHistory()
        }
        refreshLinks()
    }

    /// Picks saved before Crate looked songs up on YouTube Music can link to a music video or a clean version. Their
    /// links are found again in the background and saved, so each old beat is only looked up once.
    private func refreshLinks() {
        guard linker == nil, let beat, let answer else { return }
        let lists = ["picks", "more"].map { (answer[$0] as? [[String: Any]]) ?? [] }
        let stale = lists.flatMap { $0 }.filter { pick in
            guard let video = pick["youtube"] as? [String: Any] else { return true }
            return video["explicit"] == nil
        }
        guard !stale.isEmpty else { return }
        let songs = lists.flatMap { $0 }.map { pick in ["artist": pick["artist"] ?? "", "song": pick["song"] ?? "", "youtube_search": pick["youtube_search"] ?? NSNull()] }
        linker = try? Engine.start("find-links", request: ["songs": songs], onEvent: { [weak self] event in
            guard let self, event["event"] as? String == "links", let links = event["links"] as? [[String: Any]], links.count == songs.count else { return }
            guard let index = self.history.firstIndex(where: { ($0["beat"] as? [String: Any])?["id"] as? String == beat.id }),
                  var saved = self.history[index]["answer"] as? [String: Any] else { return }
            var next = links.makeIterator()
            for name in ["picks", "more"] {
                saved[name] = ((saved[name] as? [[String: Any]]) ?? []).map { pick in
                    var pick = pick
                    if let link = next.next() { pick["youtube"] = link }
                    return pick
                }
            }
            self.history[index]["answer"] = saved
            self.saveHistory()
            // Only if the same beat and answer are still showing; more_shown and the like come from what's on screen.
            if self.beat?.id == beat.id, var showing = self.answer {
                showing["picks"] = saved["picks"]
                showing["more"] = saved["more"]
                self.answer = showing
            }
        }, onExit: { [weak self] _, _ in self?.linker = nil })
    }

    /// The last picks for this beat, if it has any.
    func savedPicks(for beat: StudiedBeat) -> [String: Any]? {
        history.first { $0["answer"] != nil && ($0["beat"] as? [String: Any])?["id"] as? String == beat.id }
    }

    /// The beats that match the filter, in the chosen order.
    var shownBeats: [[String: Any]] { beatSort.sorted(history.filter(beatFilter.matches)) }

    func removeHistory(_ entry: [String: Any]) {
        let id = (entry["beat"] as? [String: Any])?["id"] as? String
        history.removeAll { ($0["beat"] as? [String: Any])?["id"] as? String == id }
        forgetFolder(entry)
        saveHistory()
    }

    func clearHistory() {
        for entry in history { forgetFolder(entry) }
        history = []
        beatFilter = BeatFilter()
        saveHistory()
        artists.forgetRecent()
    }

    func newBeat() {
        guard !working else { return }
        beat = nil
        answer = nil
        prompt = ""
        artists.chosen = []
    }

    /// Back to the prompt for the same beat, keeping what was asked.
    func editRequest() {
        guard !working else { return }
        answer = nil
    }

    func forget(_ item: String) { memory.removeAll { $0 == item } }

    func forgetEverything() { memory = [] }

    func terminate() {
        engine?.cancel()
        Self.historyWriter.sync {}
    }
}

/// How the beats on the start screen are ordered.
enum BeatSort: String, CaseIterable {
    case opened, added, name, slowest, fastest, key

    var label: String {
        switch self {
        case .opened: return "Most Recent"
        case .added: return "Date Added"
        case .name: return "Name"
        case .slowest: return "BPM, Slowest First"
        case .fastest: return "BPM, Fastest First"
        case .key: return "Key"
        }
    }

    /// Beats saved before Crate kept these dates only have the date of their picks.
    static func openedAt(_ entry: [String: Any]) -> Double { entry["opened"] as? Double ?? entry["date"] as? Double ?? 0 }
    static func addedAt(_ entry: [String: Any]) -> Double { entry["added"] as? Double ?? entry["date"] as? Double ?? 0 }

    func sorted(_ entries: [[String: Any]]) -> [[String: Any]] {
        func beat(_ entry: [String: Any]) -> [String: Any] { entry["beat"] as? [String: Any] ?? [:] }
        let recent = entries.sorted { Self.openedAt($0) > Self.openedAt($1) }
        /// Lowest first, and the most recent first among equals.
        func by(_ value: ([String: Any]) -> Double) -> [[String: Any]] {
            recent.enumerated().map { (value($1), $0, $1) }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
        }
        switch self {
        case .opened: return recent
        case .added: return by { -Self.addedAt($0) }
        case .name: return recent.sorted { (beat($0)["title"] as? String ?? "").localizedStandardCompare(beat($1)["title"] as? String ?? "") == .orderedAscending }
        case .slowest: return by { beat($0)["bpm"] as? Double ?? .infinity }
        case .fastest: return by { -(beat($0)["bpm"] as? Double ?? 0) }
        case .key: return by { Double((minorKeys + majorKeys).firstIndex(of: beat($0)["key"] as? String ?? "") ?? 99) }
        }
    }
}

/// Which beats the start screen shows.
struct BeatFilter: Equatable {
    enum Picks: String, CaseIterable { case any = "With or Without Picks", with = "With Picks", without = "No Picks Yet" }
    enum Tempo: String, CaseIterable {
        case any = "Any BPM", under90 = "Under 90 BPM", to120 = "90–119 BPM", to150 = "120–149 BPM", over = "150 BPM and Up"

        func contains(_ bpm: Double) -> Bool {
            switch self {
            case .any: return true
            case .under90: return bpm < 90
            case .to120: return bpm >= 90 && bpm < 120
            case .to150: return bpm >= 120 && bpm < 150
            case .over: return bpm >= 150
            }
        }
    }

    var search = ""
    var picks = Picks.any
    var tempo = Tempo.any
    var key: String?

    var active: Bool { !words.isEmpty || picks != .any || tempo != .any || key != nil }
    private var words: [String] { search.split(whereSeparator: \.isWhitespace).map(String.init) }

    func matches(_ entry: [String: Any]) -> Bool {
        let beat = entry["beat"] as? [String: Any] ?? [:]
        let answer = entry["answer"] as? [String: Any]
        if picks != .any && (picks == .with) != (answer != nil) { return false }
        if let key, beat["key"] as? String != key { return false }
        if tempo != .any {
            guard let bpm = beat["bpm"] as? Double, tempo.contains(bpm) else { return false }
        }
        if words.isEmpty { return true }
        // Everything a beat might be remembered by: its name, what was asked for, and the songs it got.
        let songs = (answer?["picks"] as? [[String: Any]] ?? []).flatMap { [$0["artist"] as? String, $0["song"] as? String] }
        let artists = (entry["artists"] as? [[String: Any]] ?? []).map { $0["name"] as? String }
        let text = ([beat["title"] as? String, entry["prompt"] as? String] + artists + songs).compactMap { $0 }.joined(separator: "\n")
        return words.allSatisfy { text.localizedStandardContains($0) }
    }
}

// MARK: - Recommend view

struct RecommendView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var store: RecommendStore
    @ObservedObject private var ai = AIConnection.shared
    @State private var dropTargeted = false
    @State private var recentPages = 1
    @State private var peek: RecentPeek?
    /// The page grows with the window up to here; past it, lines get too long to read.
    private static let widest: CGFloat = 1400

    var body: some View {
        Group {
            if let name = store.studyingName {
                studying(name)
            } else if let beat = store.beat {
                GeometryReader { window in
                    let margin: CGFloat = window.size.width < 800 ? 16 : 24
                    let width = min(window.size.width - margin * 2, Self.widest)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            BeatNavigation(beat: beat, store: store)
                            BeatHeader(beat: beat, player: store.player)
                            if store.working {
                                WorkingCard(store: store, width: width)
                            } else if store.answer != nil {
                                ResultsView(store: store, beat: beat, width: width)
                            } else {
                                RequestCard(store: store, width: width)
                            }
                        }
                        .frame(maxWidth: Self.widest)
                        .padding(margin)
                        // At least the window's height, so a card can grow into the space below it.
                        .frame(maxWidth: .infinity, minHeight: window.size.height, alignment: .top)
                    }
                }
            } else {
                welcome
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay {
            if dropTargeted { RoundedRectangle(cornerRadius: 16).strokeBorder(accent, lineWidth: 2).padding(8).allowsHitTesting(false) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard !store.working else { return false }
            return loadFileURLs(providers) { urls in
                if let url = urls.first(where: { (UTType(filenameExtension: $0.pathExtension)?.conforms(to: .audio) ?? false) }) { store.study(url) } else { NSSound.beep() }
            }
        }
        .sheet(isPresented: $store.showTryAgain) { TryAgainSheet(store: store) }
        .onAppear { store.unseen = false }
        // Its controls are only on this tab, so it doesn't keep playing out of reach.
        .onDisappear { store.player.pause() }
    }

    private var welcome: some View {
        GeometryReader { window in
            ScrollView {
                VStack(spacing: 22) {
                    Image(systemName: "sparkles").font(.system(size: 26, weight: .medium)).foregroundStyle(accent)
                        .frame(width: 58, height: 58).background(accent.opacity(0.14), in: Circle())
                    VStack(spacing: 8) {
                        Text("Find vocals for your beat").font(.system(size: 26, weight: .bold))
                        Text("Add a beat. Crate listens for its key, tempo and feel, then suggests songs whose vocals would sit on it.")
                            .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                    }
                    VStack(spacing: 12) {
                        Image(systemName: "waveform").font(.system(size: 24)).foregroundStyle(.tertiary)
                        Text("Drop a beat here").font(.headline).foregroundStyle(.secondary)
                        Button { store.chooseBeat() } label: { Text("Choose a Beat…").padding(.horizontal, 6) }
                            .prominentButton().controlSize(.large)
                    }
                    .frame(maxWidth: 620)
                    .padding(.vertical, 30)
                    .background(Theme.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                    IdeasBy()
                    if !store.history.isEmpty { recent(width: window.size.width - 48) }
                }
                .padding(24)
                // From the top once there are beats, so the search field stays put while filtering.
                .frame(maxWidth: .infinity, minHeight: window.size.height, alignment: store.history.isEmpty ? .center : .top)
            }
            .coordinateSpace(name: RecentPeek.space)
            .overlay(alignment: .topLeading) { if let peek { RecentPeekView(peek: peek, window: window.size) } }
            .onDisappear { peek = nil }
        }
    }

    /// Two full rows to start with, and two more each time.
    private func recent(width: CGFloat) -> some View {
        let beats = store.shownBeats
        let total = beats.count
        // Only as wide as the cards need, so a few of them sit under the middle of the page. Filtering keeps the width.
        let width = min(width, 1100, max(620, CGFloat(store.history.count) * 270))
        let columns = max(1, Int((width + 10) / 210))
        let step = columns * 2
        let shown = min(total, step * recentPages)
        let left = total - shown
        return VStack(alignment: .leading, spacing: 10) {
            Text("Recent beats").sectionTitle()
            if store.history.count > 1 { BeatListControls(store: store) }
            if beats.isEmpty {
                VStack(spacing: 10) {
                    Text("No beats match.").foregroundStyle(.secondary)
                    Button("Show All Beats") { store.beatFilter = BeatFilter() }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columns), alignment: .leading, spacing: 10) {
                ForEach(0..<shown, id: \.self) { index in RecentBeatCard(entry: beats[index], store: store, peek: $peek) }
            }
            if left > 0 || recentPages > 1 && total > step {
                VStack(spacing: 7) {
                    HStack(spacing: 10) {
                        if left > 0 {
                            Button { withAnimation(.snappy) { recentPages += 1 } } label: { Label("Show \(min(left, step)) More", systemImage: "chevron.down").padding(.horizontal, 6) }
                        }
                        if left > step {
                            Button { withAnimation(.snappy) { recentPages = (total + step - 1) / step } } label: { Text("Show All \(total)").padding(.horizontal, 6) }
                        }
                        if recentPages > 1 {
                            Button { withAnimation(.snappy) { recentPages = 1 } } label: { Label("Show Fewer", systemImage: "chevron.up").padding(.horizontal, 6) }
                        }
                    }
                    .controlSize(.large)
                    Text("Showing \(shown) of \(total) beats").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
            }
        }
        .frame(width: max(0, width))
        .padding(.top, 14)
        .onChanged(store.beatFilter) { recentPages = 1; peek = nil }
        .onChanged(store.beatSort) { recentPages = 1; peek = nil }
    }

    private func studying(_ name: String) -> some View {
        VStack(spacing: 14) {
            ProgressView().controlSize(.large)
            Text("Listening to “\(name)”…").font(.title3.weight(.semibold))
            Text(store.studyStep).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// “Ideas by ● Claude Code · Change”.
struct IdeasBy: View {
    var alignment = HorizontalAlignment.center
    @ObservedObject private var ai = AIConnection.shared

    var body: some View {
        VStack(alignment: alignment, spacing: 7) {
            line
            if ai.usesAI, let limits = ai.usage[ai.choice] { UsageMeter(limits: limits) }
        }
    }

    private var line: some View {
        HStack(spacing: 6) {
            Text("Ideas by").foregroundStyle(.secondary)
            Circle().fill(ai.dot).frame(width: 7, height: 7)
            Text(ai.label).fontWeight(.medium)
            if ai.needsSignIn {
                Text("· not signed in").foregroundStyle(.orange)
                Button("Sign In…") { ai.signIn(ai.choice) }.buttonStyle(.link)
            }
            Text("·").foregroundStyle(.tertiary)
            Button("Change") { ai.showSheet = true }.buttonStyle(.link)
        }
        .font(.system(size: 13))
        .help(ai.usesAI ? "\(ai.label) on this Mac comes up with the ideas, using your own plan." : "Crate picks popular songs in your beat’s key and tempo, without AI.")
    }
}

/// How much of the AI tool's plan is used, one small bar for each limit.
struct UsageMeter: View {
    let limits: [AIConnection.Limit]
    /// Adds when each limit starts over, which is otherwise in the tooltip.
    var detailed = false

    var body: some View {
        Flow(spacing: 14, lineSpacing: 5) {
            ForEach(detailed ? limits : Array(limits.prefix(2))) { (limit: AIConnection.Limit) in
                HStack(spacing: 6) {
                    Text(limit.label).foregroundStyle(.secondary)
                    Capsule().fill(Color.primary.opacity(0.12)).frame(width: 48, height: 4)
                        .overlay(alignment: .leading) { Capsule().fill(limit.color).frame(width: limit.used > 0 ? max(4, 48 * min(1, limit.used / 100)) : 0) }
                    Text("\(Int(limit.used.rounded()))% used").monospacedDigit().foregroundStyle(limit.used >= 80 ? limit.color : .secondary)
                    if detailed, let resets = limit.resets { Text("· resets \(resets)").foregroundStyle(.tertiary) }
                }
                .help(limit.help)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(limit.help)
            }
        }
        .font(.system(size: 11))
    }
}

/// Search, filters and order for the beats on the start screen.
struct BeatListControls: View {
    @ObservedObject var store: RecommendStore

    var body: some View {
        let used = Set(store.history.compactMap { ($0["beat"] as? [String: Any])?["key"] as? String })
        Flow(spacing: 8, lineSpacing: 8) {
            TextField("Search beats, songs or artists", text: $store.beatFilter.search).textFieldStyle(.roundedBorder).frame(width: 220)
            menu(store.beatFilter.key ?? "Any Key", on: store.beatFilter.key != nil) {
                Picker("Key", selection: $store.beatFilter.key) {
                    Text("Any Key").tag(String?.none)
                    ForEach((minorKeys + majorKeys).filter { used.contains($0) || $0 == store.beatFilter.key }, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
            menu(store.beatFilter.tempo.rawValue, on: store.beatFilter.tempo != .any) {
                Picker("BPM", selection: $store.beatFilter.tempo) { ForEach(BeatFilter.Tempo.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            }
            menu(store.beatFilter.picks == .any ? "Picks" : store.beatFilter.picks.rawValue, on: store.beatFilter.picks != .any) {
                Picker("Picks", selection: $store.beatFilter.picks) { ForEach(BeatFilter.Picks.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            }
            menu("Sort: " + store.beatSort.label, on: false) {
                Picker("Sort", selection: $store.beatSort) { ForEach(BeatSort.allCases, id: \.self) { Text($0.label).tag($0) } }
            }
            if store.beatFilter.active { Button("Clear") { store.beatFilter = BeatFilter() }.buttonStyle(.link) }
        }
    }

    /// A filter that is on is tinted, so it's clear why some beats are missing.
    private func menu<Content: View>(_ title: String, on: Bool, @ViewBuilder content: () -> Content) -> some View {
        Menu { content().pickerStyle(.inline).labelsHidden() } label: { Text(title).foregroundStyle(on ? accent : .primary) }
            .buttonMenu()
            .fixedSize()
    }
}

struct RecentBeatCard: View {
    let entry: [String: Any]
    @ObservedObject var store: RecommendStore
    @Binding var peek: RecentPeek?
    @State private var hovered = false
    @State private var frame = CGRect.zero

    var body: some View {
        let beat = StudiedBeat(entry["beat"] as? [String: Any] ?? [:])
        let count = (((entry["answer"] as? [String: Any])?["picks"]) as? [Any])?.count
        let date = Date(timeIntervalSince1970: store.beatSort == .added ? BeatSort.addedAt(entry) : BeatSort.openedAt(entry))
        ZStack(alignment: .topTrailing) {
            Button { peek = nil; store.open(entry) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(beat.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.trailing, 16)
                    HStack(spacing: 5) {
                        BPMBadge(bpm: beat.bpm)
                        KeyBadge(key: beat.key)
                    }
                    Text("\(count.map { "\($0) \($0 == 1 ? "pick" : "picks")" } ?? "No picks yet") · \(Date().timeIntervalSince(date) < 60 ? "just now" : RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date()))").font(.caption).foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(hovered ? Theme.controlHover : Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(count == nil ? "Opens this beat" : "Opens this beat and its picks")
            Button { peek = nil; store.removeHistory(entry) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(6)
            .opacity(hovered ? 1 : 0)
            .help("Remove from Recent Beats")
        }
        .background {
            GeometryReader { space in
                let now = space.frame(in: .named(RecentPeek.space))
                Color.clear.onAppear { frame = now }.onChanged(now) {
                    frame = now
                    // Scrolling moves the card away from what describes it.
                    if peek?.id == beat.id { peek = nil }
                }
            }
        }
        .onHover { hovered = $0 }
        // A short wait, so crossing the cards doesn't flash details; none when moving on from one already open.
        .task(id: hovered) {
            if hovered {
                if peek == nil { try? await pause(milliseconds: 350) }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.12)) { peek = RecentPeek(id: beat.id, entry: entry, card: frame) }
            } else if peek?.id == beat.id {
                try? await pause(milliseconds: 80)
                if !Task.isCancelled, peek?.id == beat.id { withAnimation(.easeOut(duration: 0.12)) { peek = nil } }
            }
        }
        .contextMenu { Button("Remove from Recent Beats") { peek = nil; store.removeHistory(entry) } }
    }
}

/// The recent beat under the pointer, and where its card is.
struct RecentPeek {
    static let space = "recents"
    let id: String
    let entry: [String: Any]
    let card: CGRect
}

/// What's inside a recent beat, shown beside its card while the pointer is on it. Clicks go through to the cards.
struct RecentPeekView: View {
    let peek: RecentPeek
    let window: CGSize
    private static let width: CGFloat = 340

    var body: some View {
        // Opens toward whichever side of the card has more room.
        let below = window.height - peek.card.maxY >= peek.card.minY
        let room = max(0, below ? window.height - peek.card.maxY - 16 : peek.card.minY - 16)
        content
            .frame(width: Self.width, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.16)))
            .shadow(color: .black.opacity(0.5), radius: 18, y: 6)
            .frame(height: room, alignment: below ? .top : .bottom)
            .offset(x: min(max(8, peek.card.midX - Self.width / 2), max(8, window.width - Self.width - 8)), y: below ? peek.card.maxY + 8 : 8)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .id(peek.id)
            .transition(.opacity)
    }

    private var content: some View {
        let beat = StudiedBeat(peek.entry["beat"] as? [String: Any] ?? [:])
        let answer = peek.entry["answer"] as? [String: Any] ?? [:]
        let picks = (answer["picks"] as? [[String: Any]] ?? []).enumerated().map { Pick($1, index: $0) }
        let more = (answer["more"] as? [Any])?.count ?? 0
        let request = (peek.entry["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let artists = (peek.entry["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        let asked = ((request.isEmpty ? [] : ["“\(request)”"]) + (artists.isEmpty ? [] : ["from " + artists.joined(separator: ", ")])).joined(separator: " ")
        let engine = ["claude": "Claude Code", "codex": "Codex"][peek.entry["engine"] as? String ?? ""] ?? "Crate"
        let found = (peek.entry["date"] as? Double).map { Date(timeIntervalSince1970: $0).formatted(date: .abbreviated, time: .shortened) }
        let added = Date(timeIntervalSince1970: BeatSort.addedAt(peek.entry)).formatted(date: .abbreviated, time: .shortened)
        let length = beat.duration > 0 ? [String(format: "%d:%02d", Int(beat.duration) / 60, Int(beat.duration) % 60)] : []
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(beat.title).font(.system(size: 13, weight: .semibold)).lineLimit(3)
                Text((beat.chips + length).joined(separator: " · ")).foregroundStyle(.secondary)
                if !asked.isEmpty { Text("You asked for " + asked).foregroundStyle(.secondary).lineLimit(2) }
            }
            if !picks.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(picks) { pick in
                        HStack(spacing: 8) {
                            Text("\(pick.id + 1)").fontWeight(.semibold).monospacedDigit().foregroundStyle(.tertiary)
                            Text(pick.name).lineLimit(1)
                        }
                    }
                    if more > 0 { Text("and \(more) more \(more == 1 ? "song" : "songs")").foregroundStyle(.secondary) }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                if !FileManager.default.fileExists(atPath: beat.path) {
                    Label("The beat’s file was moved or deleted, so it won’t play.", systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                }
                Text(found.map { "Ideas by \(engine) · \($0)" } ?? "No picks yet · Added \(added)").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
    }
}

struct Chip: View {
    let text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 10)) }
            Text(text)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Color.secondary.opacity(0.16), in: Capsule())
    }
}

/// Plays the beat being worked on, from its own file.
final class BeatPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing = false
    /// The beat that has been started, which keeps its scrubber showing while paused.
    @Published private(set) var loadedPath: String?
    private var player: AVAudioPlayer?

    var duration: Double { player?.duration ?? 0 }
    var time: Double {
        get { player?.currentTime ?? 0 }
        set { objectWillChange.send(); player?.currentTime = min(max(0, newValue), max(0, duration - 0.05)) }
    }

    func toggle(_ beat: StudiedBeat) {
        if playing { return pause() }
        if loadedPath != beat.path {
            stop()
            guard FileManager.default.fileExists(atPath: beat.path) else {
                return toast(.warning, "Couldn’t find this beat", "It was moved, renamed or deleted since you added it. Choose New Beat and add it again to listen.")
            }
            do {
                let opened = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: beat.path))
                opened.delegate = self
                player = opened
                loadedPath = beat.path
            } catch {
                return toast(.warning, "Couldn’t play this beat", "macOS can’t play this kind of file. Try a WAV or MP3 version.")
            }
        }
        playing = player?.play() ?? false
    }

    func pause() {
        player?.pause()
        playing = false
    }

    func stop() {
        player?.stop()
        player = nil
        playing = false
        loadedPath = nil
    }

    func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            guard finished === self.player else { return }
            self.playing = false
            finished.currentTime = 0
        }
    }
}

/// The header's waveform tile: plays and pauses the beat.
struct BeatPlayButton: View {
    let beat: StudiedBeat
    @ObservedObject var player: BeatPlayer
    @State private var hovering = false

    var body: some View {
        Button { player.toggle(beat) } label: {
            Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 17, weight: .medium)).foregroundStyle(accent)
                .frame(width: 42, height: 42)
                .background(accent.opacity(hovering ? 0.26 : 0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .keyboardShortcut("p", modifiers: .command)
        .help(player.playing ? "Pause the beat (⌘P)" : "Play the beat (⌘P)")
        .accessibilityLabel(player.playing ? "Pause the beat" : "Play the beat")
    }
}

struct BeatScrubber: View {
    @ObservedObject var player: BeatPlayer

    private func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1, paused: !player.playing)) { _ in
            HStack(spacing: 10) {
                Text(clock(player.time)).frame(width: 34, alignment: .leading)
                Slider(value: Binding(get: { player.time }, set: { player.time = $0 }), in: 0...max(player.duration, 0.1))
                    .controlSize(.mini)
                    .accessibilityLabel("Position in the beat")
                Text(clock(player.duration)).frame(width: 34, alignment: .trailing)
            }
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

/// Where you can go from this beat, kept above it: to the start for another one, or forward to its saved picks.
struct BeatNavigation: View {
    let beat: StudiedBeat
    @ObservedObject var store: RecommendStore

    var body: some View {
        HStack {
            Button { store.newBeat() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
                    Text("New Beat").font(.system(size: 14, weight: .semibold))
                }
                .foregroundStyle(accent)
                .padding(.leading, 11).padding(.trailing, 14).padding(.vertical, 7)
                .background(accent.opacity(0.16), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(store.working)
            .help(store.working ? "Stop this search first, or let it finish." : "Back to the start, to add a beat or open a recent one. This one stays under Recent Beats.")
            Spacer()
            if store.answer == nil && !store.working, let saved = store.savedPicks(for: beat) {
                Button { store.open(saved) } label: {
                    HStack(spacing: 6) {
                        Text("Back to Your Picks")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                    }
                }
                .controlSize(.large)
                .help("The songs from your last search for this beat")
            }
        }
    }
}

/// The beat itself, and nothing else: play it, its name, and what Crate heard.
struct BeatHeader: View {
    let beat: StudiedBeat
    @ObservedObject var player: BeatPlayer

    var body: some View {
        Card {
            VStack(spacing: 12) {
                HStack(spacing: 14) {
                    BeatPlayButton(beat: beat, player: player)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(beat.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Flow(spacing: 6) {
                            BPMBadge(bpm: beat.bpm, unsure: beat.bpmUnsure)
                            KeyBadge(key: beat.key, unsure: beat.keyUnsure)
                            ForEach(beat.chips, id: \.self) { Chip(text: $0) }
                        }
                        .help(beat.warnings.isEmpty ? "Measured by Crate" : "Measured by Crate. " + beat.warnings.joined(separator: ". ") + ".")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if player.loadedPath == beat.path { BeatScrubber(player: player) }
            }
        }
    }
}

struct RequestCard: View {
    @ObservedObject var store: RecommendStore
    let width: CGFloat
    @ObservedObject private var ai = AIConnection.shared
    @FocusState private var focused: Bool

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                if wide {
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 14) { fields }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 18) {
                            Text("Options").font(.headline)
                            options
                        }
                        .padding(16)
                        .frame(width: min(460, width * 0.4), alignment: .leading)
                        .background(Theme.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                } else {
                    fields
                    DisclosureGroup(isExpanded: $store.optionsOpen) {
                        VStack(alignment: .leading, spacing: 16) { options }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 12)
                    } label: {
                        HStack(spacing: 8) {
                            Text("Options").font(.system(size: 13, weight: .medium))
                            // Closed, it still says what has been narrowed down.
                            if !store.optionsOpen && !changed.isEmpty { Text(changed.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
                Divider()
                HStack {
                    IdeasBy(alignment: .leading)
                    Spacer()
                    Button { store.getIdeas() } label: { Label("Get Song Ideas", systemImage: "sparkles").padding(.horizontal, 4) }
                        .prominentButton()
                        .controlSize(.large)
                        .keyboardShortcut(.return, modifiers: .command)
                }
                if !ai.usesAI {
                    Text("Without AI, Crate picks popular songs in this key and tempo. Connect Claude Code or Codex for smarter picks that fit the feel.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// Room for the options to sit beside the request, always open.
    private var wide: Bool { width >= 960 }

    @ViewBuilder private var fields: some View {
        Text("What are you looking for? (optional)").font(.headline)
        GrowingField(title: "Anything goes: “female vocals”, “like early Drake”, “laid-back flow”", text: $store.prompt, lines: 2...5)
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .focused($focused)
            .padding(10)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(focused ? accent.opacity(0.8) : Color.primary.opacity(0.12), lineWidth: focused ? 2 : 1))
        Flow(spacing: 7) {
            ForEach(RecommendStore.suggestions, id: \.self) { suggestion in
                let on = store.prompt.localizedCaseInsensitiveContains(suggestion)
                Button { toggle(suggestion) } label: {
                    Text(suggestion).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 4)
                        .background(on ? accent.opacity(0.2) : Color.secondary.opacity(0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? accent.opacity(0.6) : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        ArtistPicker(artists: store.artists)
    }

    private var named: Bool { !store.artists.chosen.isEmpty }

    @ViewBuilder private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            ChoiceRow(stacked: wide, title: "Pick songs from", off: named ? "Their top 10" : "Anywhere", on: named ? "Top 10 + my playlists" : "My playlists", isOn: $store.onlyPlaylists,
                      note: named ? (store.onlyPlaylists ? "Each artist’s 10 most-played songs, plus their songs in your Spotify playlists." : "Each artist’s 10 most-played songs on Spotify.")
                          : (store.onlyPlaylists ? "Only songs in the Spotify playlists you add here." : "Any released song."))
            if store.onlyPlaylists { PlaylistPicker(playlists: store.playlists).padding(.leading, wide ? 0 : ChoiceRow.indent) }
        }
        ChoiceRow(stacked: wide, title: "Key and tempo", off: "Can be adjusted", on: "Must already match", isOn: $store.exactOnly,
                  note: store.exactOnly ? "Only songs that fit your beat as they are, with no pitch or tempo change. You may get fewer picks." : "Looks for vocals that fit at their original pitch. The tempo may change; pitch only as a last resort, and the pick says how much.")
        if ai.usesAI {
            ChoiceRow(stacked: wide, title: "Look-ups", choices: RecommendStore.lookupLimits.map { ($0, $0 == 0 ? "No limit" : "Up to \($0)") }, selection: $store.lookupLimit,
                      note: store.lookupLimit == 0 ? "\(ai.label) searches until it’s happy with the picks. Most thorough, slowest."
                          : "\(ai.label) stops after \(store.lookupLimit) web searches and page reads and answers with what it found. Faster, with less checking." + (ai.engineID == "codex" ? " Codex is asked to keep to it, but Crate can’t stop it." : ""))
            ChoiceRow(stacked: wide, title: "\(ai.label) gets", off: "Just the basics", on: "Full beat details", isOn: $store.letAIStudy, onFirst: true,
                      note: store.letAIStudy ? "Recommended. Crate describes your drums, bass and melody, with two charts of the beat. The audio stays on your Mac." : "Only the name, key, BPM and feel. \(ai.label) has to guess at your drums and melody, so picks may fit less well.")
        }
    }

    /// The choices that differ from a fresh start, for the closed Options line.
    private var changed: [String] {
        [store.onlyPlaylists ? (named ? "Top 10 + my playlists" : "My playlists only") : nil,
         store.exactOnly ? "Key and tempo must match" : nil,
         ai.usesAI && store.lookupLimit > 0 ? "Up to \(store.lookupLimit) look-ups" : nil,
         ai.usesAI && !store.letAIStudy ? "\(ai.label) gets just the basics" : nil].compactMap { $0 }
    }

    private func toggle(_ suggestion: String) {
        if let range = store.prompt.range(of: suggestion, options: .caseInsensitive) {
            store.prompt.removeSubrange(range)
            store.prompt = store.prompt.replacingOccurrences(of: #"^[\s,]+|[\s,]+$"#, with: "", options: .regularExpression).replacingOccurrences(of: #",\s*,"#, with: ",", options: .regularExpression)
        } else {
            store.prompt = store.prompt.trimmingCharacters(in: .whitespaces).isEmpty ? suggestion : store.prompt.trimmingCharacters(in: .whitespaces) + ", " + suggestion
        }
    }
}

/// An either/or option with both sides in view and a line on what the current one does.
struct ChoiceRow: View {
    static let titleWidth: CGFloat = 126
    static let indent: CGFloat = titleWidth + 12
    /// The title above the choice instead of beside it, for a narrow column.
    var stacked = false
    let title: String
    let choices: [(tag: Int, label: String)]
    @Binding var selection: Int
    let note: String

    init(stacked: Bool = false, title: String, off: String, on: String, isOn: Binding<Bool>, onFirst: Bool = false, note: String) {
        self.init(stacked: stacked, title: title, choices: onFirst ? [(1, on), (0, off)] : [(0, off), (1, on)],
                  selection: Binding(get: { isOn.wrappedValue ? 1 : 0 }, set: { isOn.wrappedValue = $0 == 1 }), note: note)
    }

    init(stacked: Bool = false, title: String, choices: [(Int, String)], selection: Binding<Int>, note: String) {
        self.stacked = stacked
        self.title = title
        self.choices = choices.map { (tag: $0.0, label: $0.1) }
        self._selection = selection
        self.note = note
    }

    var body: some View {
        Stack(vertical: stacked, rowAlignment: .firstTextBaseline, spacing: stacked ? 6 : 12) {
            Text(title).font(.system(size: 13, weight: stacked ? .medium : .regular)).frame(width: stacked ? nil : Self.titleWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 5) {
                Picker(title, selection: $selection) {
                    ForEach(choices, id: \.tag) { choice in Text(choice.label).tag(choice.tag) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Text(note).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ArtistPicker: View {
    @ObservedObject var artists: ArtistStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Artists").font(.system(size: 13, weight: .medium))
                Text(artists.chosen.isEmpty ? "Optional. Pick up to \(ArtistStore.limit) and the songs come from their 10 most-played." : "Picks come from these artists’ 10 most-played songs.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Flow(spacing: 7) {
                ForEach(artists.chosen.indices, id: \.self) { index in
                    let artist = artists.chosen[index]
                    HStack(spacing: 6) {
                        ArtistPhoto(url: artist["image"] as? String, size: 20)
                        Text(artist["name"] as? String ?? "").lineLimit(1)
                        Button { artists.remove(artist["id"] as? String ?? "") } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain).help("Remove")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .padding(.leading, 3).padding(.trailing, 8).padding(.vertical, 3)
                    .background(accent.opacity(0.14), in: Capsule())
                    .help(songs(artist))
                }
                if !artists.full {
                    HStack(spacing: 6) {
                        TextField(artists.chosen.isEmpty ? "Add an artist, e.g. Brent Faiyaz" : "Add another artist", text: $artists.query)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 230)
                            .onSubmit { artists.search() }
                            .popover(isPresented: $artists.showResults, arrowEdge: .bottom) { results }
                        if artists.searching { ProgressView().controlSize(.small) }
                        else if !artists.query.isEmpty { Button("Find") { artists.search() } }
                    }
                    .font(.system(size: 12))
                }
            }
            if !artists.full && !artists.suggestions.isEmpty {
                Flow(spacing: 6) {
                    Text("Recent:").font(.caption).foregroundStyle(.secondary)
                    ForEach(artists.suggestions.prefix(6).indices, id: \.self) { index in
                        let artist = artists.suggestions[index]
                        Button { artists.addRecent(artist) } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                                Text(artist["name"] as? String ?? "")
                            }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(artists.searching)
                    }
                }
            }
        }
    }

    private func songs(_ artist: [String: Any]) -> String {
        let names = (artist["tracks"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return names.isEmpty ? "" : "Most-played: " + names.joined(separator: ", ")
    }

    private var results: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Which one?").font(.headline).padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
            ForEach(artists.results.indices, id: \.self) { index in
                let artist = artists.results[index]
                Button { artists.add(artist) } label: {
                    HStack(spacing: 10) {
                        ArtistPhoto(url: artist["image"] as? String, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(artist["name"] as? String ?? "").font(.system(size: 13, weight: .semibold))
                            Text((artist["tracks"] as? [[String: Any]] ?? []).prefix(3).compactMap { $0["name"] as? String }.joined(separator: " · "))
                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 8)
        .frame(width: 360)
    }
}

struct ArtistPhoto: View {
    let url: String?
    let size: CGFloat

    var body: some View {
        AsyncImage(url: url.flatMap(URL.init(string:))) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.secondary.opacity(0.15))
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

struct PlaylistPicker: View {
    @ObservedObject var playlists: PlaylistStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !playlists.sources.isEmpty {
                Flow(spacing: 7) {
                    ForEach(playlists.sources.indices, id: \.self) { index in
                        let source = playlists.sources[index]
                        let id = source["id"] as? String ?? ""
                        let on = PlaylistStore.enabled(source)
                        let count = (source["tracks"] as? [Any])?.count ?? 0
                        HStack(spacing: 6) {
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? accent : .secondary)
                            Text("\(source["name"] as? String ?? "Untitled") · \(count) \(count == 1 ? "song" : "songs")").lineLimit(1)
                            Button { playlists.remove(id) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain).help("Remove")
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(on ? accent.opacity(0.14) : Color.secondary.opacity(0.08), in: Capsule())
                        .contentShape(Capsule())
                        .onTapGesture { playlists.toggle(id) }
                        .help(on ? "Included. Click to leave it out." : "Left out. Click to include it.")
                    }
                }
            }
            HStack(spacing: 6) {
                TextField("Paste a Spotify playlist or album link", text: $playlists.link).textFieldStyle(.roundedBorder).frame(maxWidth: 340).onSubmit { playlists.add() }
                Button(playlists.adding ? "Adding…" : "Add") { playlists.add() }.disabled(playlists.adding || playlists.link.isEmpty)
            }
            .font(.system(size: 12))
        }
    }
}

struct WorkingCard: View {
    @ObservedObject var store: RecommendStore
    let width: CGFloat
    @ObservedObject private var ai = AIConnection.shared

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                // Small steps instead of an animation, which would leave the bar trailing behind the window as it is resized.
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    let seconds = max(0, Int(context.date.timeIntervalSince(store.startedAt)))
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(ai.usesAI ? "\(ai.label) is finding songs" : "Crate is finding songs").font(.headline)
                            Spacer()
                            Text(store.timeLeft(at: context.date)).foregroundStyle(.secondary)
                            Text(String(format: "%d:%02d", seconds / 60, seconds % 60)).monospacedDigit().foregroundStyle(.tertiary)
                        }
                        ProgressView(value: store.progress(at: context.date))
                            .accessibilityLabel("Finding songs")
                    }
                }
                if ai.usesAI {
                    // Beside the steps when there's room, under them when there isn't; either way it takes the height that's left.
                    Stack(vertical: width < 880, rowAlignment: .top, spacing: width >= 880 ? 24 : 16) {
                        // A set width with room for “100 look-ups” or “30/30 look-ups”, so the panel beside it stays put as the count grows.
                        steps.frame(width: width >= 880 ? 390 : nil, alignment: .leading)
                        live
                    }
                } else {
                    steps
                }
                Divider()
                HStack {
                    Text("You can switch tabs; Crate lets you know when they’re ready.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Stop") { store.stop() }
                }
            }
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(store.steps.indices, id: \.self) { index in
                HStack(spacing: 10) {
                    Group {
                        if index < store.step { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        else if index == store.step { ProgressView().controlSize(.small) }
                        else { Image(systemName: "circle.dashed").foregroundStyle(.tertiary) }
                    }
                    .frame(width: 18, height: 18)
                    Text(store.steps[index]).foregroundStyle(index <= store.step ? .primary : .secondary)
                    if let detail = store.details[index] { Text(detail).monospacedDigit().foregroundStyle(.secondary) }
                }
                .font(.system(size: 14))
                .lineLimit(1)
            }
        }
    }

    private static let line: CGFloat = 22

    /// What the AI is doing: as many of the latest lines as fit, so the card fills the window and doesn't jump as lines come and go.
    private var live: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.note ?? "Getting to know the beat…")
                .font(.system(size: 13, weight: .medium))
                .reservingLines(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            GeometryReader { space in
                let shown = store.activity.suffix(max(1, Int(space.size.height / Self.line)))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { item in
                        let current = item.id == shown.last?.id
                        HStack(spacing: 8) {
                            Image(systemName: item.icon).frame(width: 16)
                            Text(item.text).lineLimit(1).truncationMode(.tail)
                        }
                        .font(.system(size: 12))
                        .frame(height: Self.line)
                        .foregroundStyle(current ? .primary : .secondary)
                        .opacity(current ? 1 : 0.7)
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: store.activity.last?.id)
            }
            .frame(minHeight: Self.line * 4)
        }
        .padding(12)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct ResultsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var store: RecommendStore
    @ObservedObject private var ai = AIConnection.shared
    let beat: StudiedBeat
    let width: CGFloat
    @State private var aboutOpen = false

    /// Room for two picks side by side; the first pick keeps the full width.
    private var wide: Bool { width >= 1100 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let summary = store.text("beat_summary") { about(summary) }
            heading
            if store.picks.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No songs fit this time").font(.headline)
                        Text(store.text("shortfall") ?? "Try a different request, or loosen the choices under Options.").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(store.picks.prefix(1)) { pick in PickCard(pick: pick, beat: beat, test: store.text("test_first"), stacked: width < 800) }
            if store.picks.count > 1 { cards(store.picks.dropFirst()) }
            if !store.picks.isEmpty, let shortfall = store.text("shortfall") {
                Label(shortfall, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
            }
            if !store.more.isEmpty { more }
            if store.answerEngine == "crate" {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").foregroundStyle(accent)
                    Text("Picked by key and tempo only. Connect Claude Code or Codex for smarter picks that fit the feel.").foregroundStyle(.secondary)
                    Button("Connect…") { ai.showSheet = true }.buttonStyle(.link)
                }
                .font(.caption)
            }
        }
    }

    /// What was asked for: the request and the artists, if any.
    private var asked: String? {
        let request = store.answerPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = (request.isEmpty ? [] : ["“\(request)”"]) + (store.answerArtists.isEmpty ? [] : ["from " + store.answerArtists.joined(separator: ", ")])
        return parts.isEmpty ? nil : "You asked for " + parts.joined(separator: " ")
    }

    /// Names the songs below and holds the two ways to get other ones, so they read as acting on this list.
    private var heading: some View {
        return Stack(vertical: width < 620, spacing: width < 620 ? 10 : 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Songs for this beat").font(.system(size: 18, weight: .bold))
                if let asked { Text(asked).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).help(asked) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Button { store.editRequest() } label: { Label("Change Request", systemImage: "slider.horizontal.3") }
                    .help("Edit what you asked for, the artists or the options, then search this beat again.")
                Button { store.showTryAgain = true } label: { Label("Find Different Songs", systemImage: "arrow.clockwise") }
                    .help("Say what missed, and \(ai.usesAI ? ai.label : "Crate") looks for other songs with the same request.")
            }
            .fixedSize()
        }
        .padding(.horizontal, 4)
        .padding(.top, 8)
    }

    /// One sentence on the beat; everything else the AI noted about it is a click away.
    private func about(_ summary: String) -> some View {
        let (opening, rest) = firstSentence(summary)
        let note = store.text("measurement_note")
        let rows = [("Also", rest), ("Pulse", store.text("felt_pulse")), ("Key and BPM", note), ("How sure", store.text("verification"))].compactMap { label, text in text.map { (label, $0) } }
        return VStack(alignment: .leading, spacing: 8) {
            Text(opening).font(.system(size: 14)).fixedSize(horizontal: false, vertical: true)
            if aboutOpen { DetailRows(rows: rows).padding(.vertical, 4) }
            if !rows.isEmpty {
                HStack(spacing: 5) {
                    if note != nil && !aboutOpen {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).help("The AI has a note about this beat’s key or BPM. Crate’s own measurements are kept.")
                    }
                    DisclosureLink(title: "About this beat", open: $aboutOpen)
                }
                .font(.system(size: 12))
            }
        }
        .frame(maxWidth: 820, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }

    private func cards(_ picks: ArraySlice<Pick>) -> some View {
        let columns = wide ? 2 : 1
        return Group {
            if #available(macOS 13, *) {
                ColumnsLayout(columns: columns, spacing: 14) {
                    ForEach(picks) { pick in PickCard(pick: pick, beat: beat, stacked: wide || width < 800) }
                }
            } else {
                // The same dealing into columns, with stacks.
                HStack(alignment: .top, spacing: 14) {
                    ForEach(0..<columns, id: \.self) { column in
                        VStack(spacing: 14) {
                            ForEach(Array(picks.enumerated()).filter { $0.offset % columns == column }.map(\.element)) { pick in PickCard(pick: pick, beat: beat, stacked: wide || width < 800) }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            }
        }
    }

    @ViewBuilder private var more: some View {
        let shown = store.moreShown
        let left = store.more.count - shown
        if shown > 0 {
            Text("More songs").font(.system(size: 14, weight: .semibold))
                .help(store.answerEngine == "crate" ? "The next closest in key and tempo, best first." : "From the same search, strongest first.")
                .padding(.horizontal, 4)
                .padding(.top, 6)
            VStack(spacing: 0) {
                ForEach(store.more.prefix(shown)) { pick in
                    if pick.id != store.more.first?.id { Divider().padding(.leading, 48) }
                    PickRow(pick: pick, roomy: width >= 900)
                }
            }
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        }
        VStack(spacing: 7) {
            HStack(spacing: 10) {
                if left > 0 {
                    Button { withAnimation(.snappy) { store.showMore(shown + RecommendStore.moreStep) } } label: {
                        Label("Show \(min(left, RecommendStore.moreStep)) More", systemImage: "chevron.down").padding(.horizontal, 6)
                    }
                    .help("More songs this search already found. No new search needed.")
                }
                if shown > 0 {
                    Button { withAnimation(.snappy) { store.showMore(0) } } label: { Label("Show Fewer", systemImage: "chevron.up").padding(.horizontal, 6) }
                        .help("Back to the top picks")
                }
            }
            .controlSize(.large)
            Text(left > 0 ? "\(left) more from this search" : "That’s every song this search found. Find Different Songs looks for new ones.").font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// The text up to its first full stop, and whatever follows.
func firstSentence(_ text: String) -> (String, String?) {
    var end = text.endIndex
    text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { _, range, _, stop in
        end = range.upperBound
        stop = true
    }
    let rest = text[end...].trimmingCharacters(in: .whitespacesAndNewlines)
    return (text[..<end].trimmingCharacters(in: .whitespacesAndNewlines), rest.isEmpty ? nil : rest)
}

/// “Details” with a chevron that turns over when open.
struct DisclosureLink: View {
    var title = "Details"
    @Binding var open: Bool

    var body: some View {
        Button { withAnimation(.snappy) { open.toggle() } } label: {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).rotationEffect(.degrees(open ? 180 : 0))
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "Open" : "Closed")
    }
}

/// Short labels down the left, what they say on the right.
struct DetailRows: View {
    let rows: [(String, String)]
    var sources: [(name: String, url: URL)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(rows, id: \.0) { label, text in
                row(label) { Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            }
            if !sources.isEmpty {
                row("Sources") {
                    Flow(spacing: 10, lineSpacing: 4) {
                        ForEach(sources.indices, id: \.self) { index in
                            Link(site(sources[index].url), destination: sources[index].url).buttonStyle(.link).help(sources[index].name)
                        }
                    }
                }
            }
        }
        .font(.system(size: 12.5))
        .lineSpacing(2)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(.secondary).lineLimit(1).frame(width: 80, alignment: .leading)
            content().frame(maxWidth: 700, alignment: .leading)
        }
    }

    private func site(_ url: URL) -> String {
        let host = url.host ?? url.absoluteString
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

extension Pick {
    /// Everything the closed card leaves out.
    func rows(test: String? = nil, why: Bool = false) -> [(String, String)] {
        [("Why", why ? self.why : nil), ("Flow", cadence), ("Vocal", wholeVocal), ("In Ableton", ableton), ("Try first", test), ("Numbers", numbers)].compactMap { label, text in text.map { (label, $0) } }
    }

    func listen() { if let youtube { NSWorkspace.shared.open(youtube) } }

    /// Fills in Download and switches to it; the producer presses Download.
    func send(to model: AppModel) {
        guard let downloadLink else { return }
        model.downloads.prefill(downloadLink, title: name)
        model.tab = .download
    }

    static let sendHelp = "Opens Download with this song filled in and the acapella and song folder ticked. Then press Download."
    var listenHelp: String { searchQuery == nil ? (explicit == nil ? "Open the video on YouTube" : "Open the song on YouTube") : "Search YouTube for it" }

    @ViewBuilder var menu: some View {
        Button("Copy Song Name") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(name, forType: .string)
        }
        if let youtube { Button("Copy YouTube Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(youtube.absoluteString, forType: .string) } }
    }
}

/// Says so when the link isn't the explicit version, or when Crate couldn't check. Nothing for an explicit one.
struct ExplicitNote: View {
    let pick: Pick

    var body: some View {
        if pick.youtube != nil && pick.explicit != true {
            Label(pick.explicit == false ? "Not explicit" : "Explicit unknown", systemImage: pick.explicit == false ? "e.square" : "questionmark.square")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .help(pick.explicit == false
                      ? "YouTube Music has no explicit version of this song, so this is the one it has. If the lyrics are explicit, it may be a clean edit."
                      : "Crate couldn’t find this song on YouTube Music, so it picked a YouTube upload and couldn’t check whether it’s explicit.")
        }
    }
}

/// “Fits as is” in green, or the changes a song needs; orange when the catalog has other numbers.
struct FitLabel: View {
    let pick: Pick

    var body: some View {
        let clean = pick.noTempoChange && pick.noPitchChange
        let disputed = pick.catalog != nil && !pick.catalogFilled && !pick.catalogAgrees
        HStack(spacing: 4) {
            if clean { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
            Text(pick.fit).lineLimit(1)
            if disputed { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).padding(.leading, 2) }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(clean ? Color.green : Color.secondary)
        .fixedSize()
        .help(pick.numbers)
    }
}

/// One of the top three: the song, whether it fits, and one line on why. The rest is under Details.
struct PickCard: View {
    @EnvironmentObject var model: AppModel
    let pick: Pick
    let beat: StudiedBeat
    /// What to try before anything else; only the first pick has one.
    var test: String?
    /// Puts the buttons under the name, so every card in a narrow column matches.
    var stacked = false
    @State private var expanded = false

    var body: some View {
        let first = pick.id == 0
        HStack(alignment: .top, spacing: 14) {
            Text("\(pick.id + 1)").font(.system(size: 14, weight: .bold, design: .rounded))
                .frame(width: 28, height: 28)
                .foregroundStyle(first ? Color.white : Color.primary)
                .background(first ? accent : Theme.control, in: Circle())
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(pick.name).font(.system(size: 16, weight: .semibold)).lineLimit(2)
                            if let year = pick.year { Text(year).font(.system(size: 13)).foregroundStyle(.tertiary) }
                        }
                        Flow(spacing: 8, lineSpacing: 6) {
                            BPMBadge(bpm: pick.originalBPM).fixedSize()
                            KeyBadge(key: pick.key.map { normalizeKey($0) ?? $0 }).fixedSize()
                            FitLabel(pick: pick).padding(.leading, 2)
                            ExplicitNote(pick: pick)
                        }
                    }
                    if !stacked {
                        Spacer(minLength: 10)
                        buttons
                    }
                }
                if let why = pick.why {
                    Text(why).font(.system(size: 13)).lineSpacing(2).foregroundStyle(.secondary).lineLimit(expanded ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 760, alignment: .leading)
                }
                if stacked { buttons }
                if expanded {
                    Divider().padding(.vertical, 2)
                    DetailRows(rows: pick.rows(test: test), sources: pick.sources)
                }
                DisclosureLink(open: $expanded).font(.system(size: 12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(first ? accent.opacity(0.45) : Color.primary.opacity(0.07), lineWidth: first ? 1.5 : 1))
        .contextMenu { pick.menu }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            let get = Button { pick.send(to: model) } label: { Label("Get Acapella", systemImage: "arrow.down.circle") }
                .disabled(pick.downloadLink == nil)
                .help(Pick.sendHelp)
            // One blue button on the page, on the song to try first.
            if pick.id == 0 { get.prominentButton() } else { get }
            Button { pick.listen() } label: { Label("Listen", systemImage: "play.fill") }
                .disabled(pick.youtube == nil)
                .help(pick.listenHelp)
        }
        .fixedSize()
    }
}

/// A runner-up as one line in a list, opening to the same details.
struct PickRow: View {
    @EnvironmentObject var model: AppModel
    let pick: Pick
    /// Room for the fit beside the key instead of in front of the reason.
    let roomy: Bool
    @State private var expanded = false
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("\(pick.id + 1)").font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit().foregroundStyle(.tertiary).frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(pick.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if let year = pick.year { Text(year).font(.system(size: 12)).foregroundStyle(.tertiary) }
                        ExplicitNote(pick: pick)
                    }
                    if !expanded {
                        HStack(spacing: 6) {
                            if !roomy { FitLabel(pick: pick) }
                            if let why = pick.why { Text(why).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if roomy { FitLabel(pick: pick) }
                BPMBadge(bpm: pick.originalBPM).fixedSize().frame(width: 76, alignment: .trailing)
                KeyBadge(key: pick.key.map { normalizeKey($0) ?? $0 }).fixedSize().frame(width: 72, alignment: .leading)
                HStack(spacing: 2) {
                    icon("play.fill", "Listen", pick.listenHelp, pick.youtube == nil) { pick.listen() }
                    icon("arrow.down.circle", "Get Acapella", "Get Acapella. " + Pick.sendHelp, pick.downloadLink == nil) { pick.send(to: model) }
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).rotationEffect(.degrees(expanded ? 180 : 0)).frame(width: 24, height: 28)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.snappy) { expanded.toggle() } }
            .accessibilityAction(named: "Details") { expanded.toggle() }
            if expanded {
                DetailRows(rows: pick.rows(why: true), sources: pick.sources)
                    .padding(.leading, 46).padding(.trailing, 14).padding(.top, 2).padding(.bottom, 14)
            }
        }
        .background(Color.primary.opacity(hovered && !expanded ? 0.04 : 0))
        .onHover { hovered = $0 }
        .contextMenu { pick.menu }
    }

    private func icon(_ symbol: String, _ label: String, _ help: String, _ disabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 13)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.primary.opacity(0.85))
            .disabled(disabled)
            .help(help)
            .accessibilityLabel(label)
    }
}

// MARK: - Sheets

struct ConnectSheet: View {
    @ObservedObject private var ai = AIConnection.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Who comes up with ideas?").font(.title2.bold())
                Text("Crate uses an AI tool already on your Mac, with your own plan. No API keys.").foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                ForEach(ai.tools) { tool in row(tool) }
                crateRow
            }
            HStack {
                if ai.checking { ProgressView().controlSize(.small); Text("Checking…").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 500)
        .onAppear { ai.refresh() }
    }

    private func row(_ tool: AIConnection.Tool) -> some View {
        let chosen = ai.choice == tool.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: tool.id == "claude" ? "sparkle" : "chevron.left.forwardslash.chevron.right")
                    .font(.system(size: 16, weight: .semibold)).frame(width: 36, height: 36)
                    .background(Theme.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.name).fontWeight(.semibold)
                    Text(!tool.installed ? "Not on this Mac" : tool.signedIn ? "Signed in" : "Installed, not signed in")
                        .font(.caption).foregroundStyle(!tool.installed ? Color.secondary : tool.signedIn ? Color.green : Color.orange)
                }
                Spacer()
                if !tool.installed {
                    Button("Get It") { if let url = tool.installURL { NSWorkspace.shared.open(url) } }
                } else if !tool.signedIn {
                    Button("Sign In…") { ai.signIn(tool.id) }.prominentButton()
                } else if chosen {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Button("Connect") { ai.choice = tool.id }.prominentButton()
                }
            }
            if tool.signedIn, let limits = ai.usage[tool.id] { UsageMeter(limits: limits, detailed: true).padding(.leading, 48) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(chosen ? accent.opacity(0.1) : Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(chosen ? accent.opacity(0.5) : Color.primary.opacity(0.07)))
    }

    private var crateRow: some View {
        let chosen = ai.choice == "crate"
        return HStack(spacing: 12) {
            Image(systemName: "shippingbox").font(.system(size: 16, weight: .semibold)).frame(width: 36, height: 36)
                .background(Theme.control, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Crate only").fontWeight(.semibold)
                Text("Popular songs in your beat’s key and tempo. No AI.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if chosen { Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button("Use") { ai.choice = "crate" } }
        }
        .padding(12)
        .background(chosen ? accent.opacity(0.1) : Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(chosen ? accent.opacity(0.5) : Color.primary.opacity(0.07)))
    }
}

struct TryAgainSheet: View {
    @ObservedObject var store: RecommendStore
    @Environment(\.dismiss) private var dismiss
    @State private var reasons: Set<String> = []
    @State private var note = ""
    @State private var remember = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What was wrong with these?").font(.title2.bold())
                Text("Crate runs a new search with the same request and skips the songs you’ve seen.").foregroundStyle(.secondary)
            }
            Flow(spacing: 8) {
                ForEach(RecommendStore.reasons, id: \.label) { reason in
                    let on = reasons.contains(reason.label)
                    Button {
                        if on { reasons.remove(reason.label) } else { reasons.insert(reason.label) }
                    } label: {
                        Text(reason.label).font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 6)
                            .background(on ? accent.opacity(0.22) : Color.secondary.opacity(0.12), in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? accent.opacity(0.7) : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            GrowingField(title: "Anything else? (optional)", text: $note, lines: 2...4).textFieldStyle(.roundedBorder)
            Toggle("Remember this for future beats", isOn: $remember).toggleStyle(.checkbox)
                .help("Saved under Settings ▸ What Crate Remembers, where you can remove it.")
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Find Different Songs") {
                    let order = RecommendStore.reasons.map(\.label).filter(reasons.contains)
                    dismiss()
                    store.tryAgain(reasons: order, note: note, remember: remember)
                }
                .prominentButton()
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

struct MemorySheet: View {
    @ObservedObject var store: RecommendStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("What Crate remembers").font(.title2.bold())
                Text("Used for every beat, on top of the built-in rules. Crate remembers what you like, never which songs won.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if store.memory.isEmpty {
                Text("Nothing yet. When you tell Crate what missed and keep “Remember this” ticked, it shows up here.")
                    .foregroundStyle(.secondary).padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(store.memory, id: \.self) { item in
                        HStack {
                            Text(item)
                            Spacer()
                            Button { store.forget(item) } label: { Image(systemName: "xmark").foregroundStyle(.secondary) }.buttonStyle(.plain).help("Forget this")
                        }
                        .padding(.vertical, 9).padding(.horizontal, 12)
                        Divider()
                    }
                }
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack {
                Button("Forget Everything", role: .destructive) { store.forgetEverything() }.disabled(store.memory.isEmpty)
                Button("Clear Recent Beats & Artists") { store.clearHistory() }.disabled(store.history.isEmpty && store.artists.recent.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 500)
    }
}
