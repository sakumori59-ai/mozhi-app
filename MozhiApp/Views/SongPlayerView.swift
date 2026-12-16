import SwiftUI

/// Her songs: list + player (play/pause/seek). Songs are made
/// on the PC and synced into Documents/Songs; the phone plays.
struct SongPlayerView: View {
    @EnvironmentObject private var songLibrary: SongLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var showCover = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                List {
                    if songLibrary.songs.isEmpty {
                        Text(songLibrary.statusLine)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(songLibrary.songs) { song in
                        Button {
                            songLibrary.play(song)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: songLibrary.currentSong == song && songLibrary.isPlaying
                                      ? "speaker.wave.2.fill" : "music.note")
                                    .foregroundStyle(Color.accentColor)
                                Text(song.title)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if songLibrary.currentSong == song {
                                    Text("在放").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .listStyle(.plain)

                if let current = songLibrary.currentSong {
                    Divider()
                    VStack(spacing: 8) {
                        Text(current.title)
                            .font(.subheadline.weight(.medium))
                        Slider(value: Binding(
                            get: { songLibrary.progress },
                            set: { songLibrary.seek(to: $0) }), in: 0...1)
                        HStack {
                            Text(songLibrary.currentTimeText)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                if songLibrary.isPlaying {
                                    songLibrary.pause()
                                } else {
                                    songLibrary.resume()
                                }
                            } label: {
                                Image(systemName: songLibrary.isPlaying
                                      ? "pause.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 36))
                            }
                            .accessibilityLabel(songLibrary.isPlaying ? "暂停" : "播放")
                            Spacer()
                            Text("新歌在电脑上生成")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("她唱的歌")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showCover = true
                    } label: {
                        Label("翻唱", systemImage: "mic.fill")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showCover) {
                CoverView()
            }
            .onAppear { songLibrary.refresh() }
        }
    }
}
