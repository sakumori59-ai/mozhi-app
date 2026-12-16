import Foundation
import AVFoundation

/// One song she can sing for iuL — generated on the PC
/// (ACE-Step + RVC) and synced into Documents/Songs. The phone
/// plays; new songs are still made on the PC (stated honestly
/// in the UI).
struct Song: Identifiable, Equatable {
    var id: String { name }
    let name: String
    let url: URL
    var title: String { (name as NSString).deletingPathExtension }
}

/// The singing boundary the engine calls: pick a song and play
/// it. Generation stays PC-side; this is playback only.
protocol SongTooling: AnyObject {
    func listSongs() -> [Song]
    func play(_ song: Song)
    func pause()
    func resume()
    func stop()
}

/// Song library + player. Songs arrive by file sync (Files app
/// drop into Documents/Songs, or PC transfer); the library
/// scans on appear. Chat trigger: she emits ```song:歌名```
/// and ChatStore routes it here + opens the player sheet.
@MainActor
final class SongLibrary: NSObject, ObservableObject, SongTooling, AVAudioPlayerDelegate {
    static let shared = SongLibrary()

    @Published private(set) var songs: [Song] = []
    @Published private(set) var currentSong: Song?
    @Published private(set) var isPlaying = false
    @Published private(set) var progress: Double = 0      // 0...1
    @Published private(set) var duration: TimeInterval = 0
    /// Set by ChatStore when she picks a song in chat; ChatView
    /// presents the player sheet and clears it.
    @Published var playerRequest: Song?

    private var player: AVAudioPlayer?
    private var progressTimer: Timer?

    private override init() {
        super.init()
        try? FileManager.default.createDirectory(at: songsDirectory,
                                                 withIntermediateDirectories: true)
        refresh()
    }

    var songsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Songs", isDirectory: true)
    }

    var statusLine: String {
        if songs.isEmpty {
            return "还没有歌。她在电脑上唱好的歌同步到手机的 Songs 文件夹后，会出现在这里。新歌在电脑上生成，手机只播放。"
        }
        return "有 \(songs.count) 首她唱的歌。新歌在电脑上生成好同步过来，手机负责播放。"
    }

    func refresh() {
        let fm = FileManager.default
        let extensions = ["mp3", "m4a", "wav", "flac", "aac"]
        let contents = (try? fm.contentsOfDirectory(
            at: songsDirectory, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
        songs = contents
            .filter { extensions.contains($0.pathExtension.lowercased()) }
            .map { Song(name: $0.lastPathComponent, url: $0) }
            .sorted { $0.name < $1.name }
    }

    func listSongs() -> [Song] {
        refresh()
        return songs
    }

    /// Finds a song by fuzzy title match (her ```song:``` pick).
    func findSong(named query: String) -> Song? {
        refresh()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return songs.first }
        return songs.first { $0.title == trimmed }
            ?? songs.first { $0.title.contains(trimmed) || trimmed.contains($0.title) }
            ?? songs.first
    }

    // MARK: - Playback

    func play(_ song: Song) {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            player = try AVAudioPlayer(contentsOf: song.url)
            player?.delegate = self
            player?.prepareToPlay()
            duration = player?.duration ?? 0
            progress = 0
            currentSong = song
            player?.play()
            isPlaying = true
            startProgressTimer()
        } catch {
            currentSong = nil
            isPlaying = false
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func resume() {
        player?.play()
        isPlaying = player?.isPlaying ?? false
        if isPlaying { startProgressTimer() }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
        progress = 0
        currentSong = nil
        progressTimer?.invalidate()
        progressTimer = nil
    }

    func seek(to fraction: Double) {
        guard let player, duration > 0 else { return }
        player.currentTime = duration * min(max(fraction, 0), 1)
        progress = fraction
    }

    var currentTimeText: String {
        let current = player?.currentTime ?? 0
        return "\(Self.timeText(current)) / \(Self.timeText(duration))"
    }

    private static func timeText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let player = self.player, self.duration > 0 else { return }
                self.progress = player.currentTime / self.duration
                self.isPlaying = player.isPlaying
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.isPlaying = false
            self?.progress = 1
        }
    }

    /// Parses ```song:歌名``` blocks from her reply.
    static func extractSongBlocks(from text: String)
        -> (cleaned: String, titles: [String]) {
        var titles: [String] = []
        var cleaned = text
        let pattern = #"```song:([^\n`]*)\n?```"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (text, []) }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        for match in matches.reversed() {
            let title = nsText.substring(with: match.range(at: 1))
                .trimmingCharacters(in: .whitespaces)
            titles.insert(title, at: 0)
            cleaned = (cleaned as NSString).replacingCharacters(in: match.range, with: "")
        }
        return (cleaned.trimmingCharacters(in: .whitespacesAndNewlines), titles)
    }
}
