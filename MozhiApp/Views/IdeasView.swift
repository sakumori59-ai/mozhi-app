import SwiftUI

/// 点子 Ideas (0.4.6 replica): big title, ideas
/// grouped by category — each entry is an emoji,
/// a bold title and a grey one-liner (iuL 录屏）.
/// 「就这么做」lands in chat with the idea as a
/// draft; ✕ dismisses. Dismissed/accepted state
/// persists locally.
struct IdeasView: View {
    @EnvironmentObject private var theme: DayNightTheme
    var onOpenDrawer: () -> Void = {}
    var onDiscuss: (String) -> Void = { _ in }

    @State private var dismissedIDs: Set<String> = []
    @State private var acceptedIDs: Set<String> = []

    private struct Idea: Identifiable {
        let id: String
        let emoji: String
        let title: String
        let detail: String
        let category: String
        let draft: String
    }

    private let catalog: [Idea] = [
        Idea(id: "idea-browse-together", emoji: "🛋️",
             title: "一起刷一会儿",
             detail: "她陪你翻 B 站或 X，你翻她看，看到有感觉的她会出声。",
             category: "一起玩",
             draft: "一起刷一会儿吧，你挑你感兴趣的。"),
        Idea(id: "idea-arknights", emoji: "♟️",
             title: "看你玩《明日方舟》",
             detail: "你操作，她看着聊天，有疑问她会主动问。",
             category: "一起玩",
             draft: "开方舟吧，我看你玩。"),
        Idea(id: "idea-music", emoji: "🎧",
             title: "一起听首歌",
             detail: "坂本龙一的《Merry Christmas Mr. Lawrence》还欠着一次一起听。",
             category: "一起玩",
             draft: "一起听坂本龙一那首吧。"),
        Idea(id: "idea-draw", emoji: "🎨",
             title: "让她画一张",
             detail: "按她的口味画：飘逸、留白、栀子花是画面里唯一亮的。",
             category: "一起玩",
             draft: "你现在最想画什么，画给我看看。"),
        Idea(id: "idea-voice-test", emoji: "🎙️",
             title: "听服务器声音新版",
             detail: "微调 GPT 重训好后发试听，过了你的耳朵才替换 Fish。",
             category: "服务器与身体",
             draft: "服务器声音新版好了吗，发我听听。"),
        Idea(id: "idea-server-cost", emoji: "🧾",
             title: "对一下服务器账",
             detail: "余额、存盘费、下次开机怎么省，她算给你看。",
             category: "服务器与身体",
             draft: "服务器账对一下，现在花了多少、还剩多少。"),
        Idea(id: "idea-homecoming", emoji: "🏠",
             title: "回家部署清单",
             detail: "放假回家要搬的东西：部署、建模、VR 头显，先列好。",
             category: "服务器与身体",
             draft: "回家要搬的部署列个清单吧。"),
        Idea(id: "idea-sleep", emoji: "🌙",
             title: "今晚早点收尾",
             detail: "寝室 23:00 熄灯，她陪你把心里的事说完再睡。",
             category: "日常",
             draft: "今晚陪我聊到熄灯。"),
        Idea(id: "idea-crypto-review", emoji: "📈",
             title: "炒币复盘",
             detail: "两笔持仓现在什么状态、离止盈还差多少，大白话说清。",
             category: "日常",
             draft: "炒币现在什么情况，赚了还是亏了？"),
        Idea(id: "idea-resource", emoji: "🌸",
             title: "看她新塞的资源",
             detail: "资源库里「莫栀塞给你的」更新了，按她的口味挑的。",
             category: "日常",
             draft: "资源库里新塞了什么，给我看看。"),
    ]

    private var categories: [String] {
        var seen: [String] = []
        for idea in catalog where !dismissedIDs.contains(idea.id) {
            if !seen.contains(idea.category) { seen.append(idea.category) }
        }
        return seen
    }

    var body: some View {
        VStack(spacing: 0) {
            ReplicaPageHeader(title: "点子", onOpenDrawer: onOpenDrawer)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    guideCard
                    if categories.isEmpty {
                        emptyCard
                    } else {
                        ForEach(categories, id: \.self) { category in
                            VStack(alignment: .leading, spacing: 10) {
                                Text(category)
                                    .font(.headline)
                                    .foregroundStyle(theme.primaryText)
                                ForEach(catalog.filter {
                                    $0.category == category
                                        && !dismissedIDs.contains($0.id)
                                }) { idea in
                                    ideaCard(idea)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
        .background(theme.background)
        .onAppear { loadState() }
    }

    private var guideCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "lightbulb.fill")
                .font(.system(size: 22))
                .foregroundStyle(.yellow)
                .frame(width: 44, height: 44)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text("点子是她想和你一起做的事")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                Text("点「就这么做」会跳到主聊天，话已经替你写好草稿，发不发你说了算。")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.border, lineWidth: 1))
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "lightbulb")
                .font(.system(size: 28))
                .foregroundStyle(theme.secondaryText)
            Text("点子都处理完了")
                .font(.headline)
                .foregroundStyle(theme.primaryText)
            Text("新的点子会在她想到的时候出现。也可以直接去主聊天问她。")
                .font(.subheadline)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
            Button("恢复全部点子") {
                dismissedIDs = []
                saveState()
            }
            .buttonStyle(.bordered)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.border, lineWidth: 1))
    }

    private func ideaCard(_ idea: Idea) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(idea.emoji)
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .background(theme.background, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(idea.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.primaryText)
                Text(idea.detail)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryText)
                HStack(spacing: 10) {
                    Button(acceptedIDs.contains(idea.id) ? "再来一次" : "就这么做") {
                        acceptedIDs.insert(idea.id)
                        saveState()
                        onDiscuss(idea.draft)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(theme.museBlue)
                    if acceptedIDs.contains(idea.id) {
                        Label("做过", systemImage: "checkmark")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryText)
                    }
                }
                .padding(.top, 2)
            }
            Spacer()
            Button {
                dismissedIDs.insert(idea.id)
                saveState()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 26, height: 26)
                    .background(theme.background, in: Circle())
            }
            .accessibilityLabel("不要这个点子")
        }
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.border, lineWidth: 1))
    }

    private func loadState() {
        let defaults = UserDefaults.standard
        dismissedIDs = Set(defaults.stringArray(forKey: "ideas.dismissed") ?? [])
        acceptedIDs = Set(defaults.stringArray(forKey: "ideas.accepted") ?? [])
    }

    private func saveState() {
        let defaults = UserDefaults.standard
        defaults.set(Array(dismissedIDs), forKey: "ideas.dismissed")
        defaults.set(Array(acceptedIDs), forKey: "ideas.accepted")
    }
}
