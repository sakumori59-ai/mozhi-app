import SwiftUI

/// 目标 Goals (0.4.6 replica, iuL 录屏）: 「追踪」
/// green-dot section with checkbox items and ⋮
/// menus, 「显示另外 N 项」to expand; 「目标」
/// blue-dot section; brief grey skeleton bars on
/// load. Create-goal sheet lists Muse's seven
/// categories. Options: 显示/隐藏副标题、
/// 跟踪优先/目标优先、已完成. Data: GoalStore
/// (phone-local mirror of the cloud tracking).
struct GoalsView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @ObservedObject private var store = GoalStore.shared
    var onOpenDrawer: () -> Void = {}

    @State private var loading = true
    @State private var showAllTracked = false
    @State private var showCompleted = false
    @State private var showCreateGoal = false
    @State private var showAddTracked = false
    @State private var newTrackedTitle = ""
    @State private var newTrackedSubtitle = ""

    var body: some View {
        VStack(spacing: 0) {
            ReplicaPageHeader(
                title: "目标",
                onOpenDrawer: onOpenDrawer,
                trailing: AnyView(optionsMenu))
            if loading {
                skeleton
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if store.trackingFirst {
                            trackedSection
                            goalsSection
                        } else {
                            goalsSection
                            trackedSection
                        }
                        if showCompleted {
                            completedSection
                        }
                        createGoalSection
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
            }
        }
        .background(theme.background)
        .task {
            // Grey skeleton bars while the page
            // settles (iuL 录屏目标页加载态）.
            try? await Task.sleep(nanoseconds: 600_000_000)
            withAnimation(.easeOut(duration: 0.2)) { loading = false }
        }
        .sheet(isPresented: $showCreateGoal) {
            CreateGoalView()
        }
        .alert("新建追踪", isPresented: $showAddTracked) {
            TextField("要盯着的事", text: $newTrackedTitle)
            TextField("一句话说明（可空）", text: $newTrackedSubtitle)
            Button("取消", role: .cancel) {}
            Button("加上") {
                store.addTracked(title: newTrackedTitle,
                                 subtitle: newTrackedSubtitle)
                newTrackedTitle = ""
                newTrackedSubtitle = ""
            }
        }
    }

    private var optionsMenu: some View {
        Menu {
            Button {
                store.showSubtitles.toggle()
            } label: {
                Label(store.showSubtitles ? "隐藏副标题" : "显示副标题",
                      systemImage: store.showSubtitles ? "eye.slash" : "eye")
            }
            Button {
                store.trackingFirst.toggle()
            } label: {
                Label(store.trackingFirst ? "目标优先" : "跟踪优先",
                      systemImage: "arrow.up.arrow.down")
            }
            Button {
                showCompleted.toggle()
            } label: {
                Label(showCompleted ? "隐藏已完成" : "显示已完成",
                      systemImage: "checkmark.circle")
            }
            Divider()
            Button {
                showCreateGoal = true
            } label: {
                Label("创建目标", systemImage: "plus")
            }
            Button {
                showAddTracked = true
            } label: {
                Label("新建追踪", systemImage: "pin")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.primaryText)
                .frame(width: 48, height: 48)
                .background(theme.surface, in: Circle())
                .overlay(Circle().stroke(theme.border, lineWidth: 1))
        }
        .accessibilityLabel("目标选项")
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(0..<6, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 8)
                    .fill(theme.border.opacity(0.55))
                    .frame(height: 22)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    // MARK: - 追踪

    private var trackedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(dot: .green, title: "追踪",
                          count: store.openTracked.count)
            if store.openTracked.isEmpty {
                emptyCard(icon: "pin",
                          title: "没有正在追踪的事",
                          detail: "有具体承诺要盯着的时候，加一条追踪，她会陪你盯到完成。")
            } else {
                let visible = showAllTracked
                    ? store.openTracked
                    : Array(store.openTracked.prefix(4))
                ForEach(visible) { item in
                    trackedRow(item)
                }
                if store.openTracked.count > 4 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showAllTracked.toggle()
                        }
                    } label: {
                        // full-20 量得：六点拖拽标 +
                        // 灰字 15.
                        HStack(spacing: 8) {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 11, weight: .bold))
                                .rotationEffect(.degrees(90))
                            Text(showAllTracked
                                 ? "收起"
                                 : "显示另外 \(store.openTracked.count - 4) 项")
                                .font(.system(size: 15))
                        }
                        .foregroundStyle(theme.secondaryText)
                    }
                }
            }
            Button {
                showAddTracked = true
            } label: {
                Label("新建追踪", systemImage: "plus")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(theme.museBlue)
            }
        }
    }

    /// full-20 量得：追踪行是平排版——方框
    /// 25、标题 16、说明 14 两行、⋮ 竖点，
    /// 行间发丝线，没有卡片底.
    private func trackedRow(_ item: GoalStore.TrackedItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Button {
                store.toggleTracked(item.id)
            } label: {
                Image(systemName: item.done ? "checkmark.square.fill" : "square")
                    .font(.system(size: 25, weight: .light))
                    .foregroundStyle(item.done ? .green : theme.secondaryText)
            }
            .accessibilityLabel(item.done ? "标记未完成" : "标记完成")
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.primaryText)
                    .strikethrough(item.done)
                if store.showSubtitles, !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(2)
                }
            }
            Spacer()
            Menu {
                Button {
                    store.toggleTracked(item.id)
                } label: {
                    Label(item.done ? "重新打开" : "完成", systemImage: "checkmark")
                }
                Button(role: .destructive) {
                    store.deleteTracked(item.id)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .rotationEffect(.degrees(90))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("追踪选项")
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Divider().overlay(theme.border)
        }
    }

    // MARK: - 目标

    private var goalsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(dot: theme.museBlue, title: "目标",
                          count: store.openGoals.count)
            if store.openGoals.isEmpty {
                emptyCard(icon: "target",
                          title: "还没有目标",
                          detail: "定一个耐久的目标，她会陪你一点点往前推。")
            } else {
                ForEach(store.openGoals) { goal in
                    goalRow(goal)
                }
            }
            // 创建入口在页面底部内嵌区
            // (full-20); 这里不再重复一个按钮.
        }
    }

    private func goalRow(_ goal: GoalStore.GoalItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: GoalStore.categories
                .first { $0.name == goal.category }?.icon ?? "target")
                .font(.system(size: 22))
                .foregroundStyle(theme.museBlue)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(goal.title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(theme.primaryText)
                if store.showSubtitles, !goal.subtitle.isEmpty {
                    Text(goal.subtitle)
                        .font(.system(size: 14))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(2)
                }
                Text(goal.category)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.secondaryText)
            }
            Spacer()
            Menu {
                Button {
                    store.toggleGoal(goal.id)
                } label: {
                    Label("完成", systemImage: "checkmark")
                }
                Button(role: .destructive) {
                    store.deleteGoal(goal.id)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .rotationEffect(.degrees(90))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("目标选项")
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Divider().overlay(theme.border)
        }
    }

    /// full-20 量得：创建目标是页面内嵌区——
    /// 标题 17 + 说明 15 + 七分类平排版行
    /// （图标 22、名 17、右 + 20、行高 54）.
    private var createGoalSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("创建目标")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.primaryText)
            Text("请选择一个类别，告诉我你想要的目标，我将为你制定一套可以动态调整的个性化方案。")
                .font(.system(size: 15))
                .foregroundStyle(theme.secondaryText)
                .padding(.bottom, 6)
            ForEach(Array(GoalStore.categories.enumerated()), id: \.offset) { _, category in
                Button {
                    showCreateGoal = true
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: category.icon)
                            .font(.system(size: 22))
                            .foregroundStyle(theme.primaryText)
                            .frame(width: 28)
                        Text(category.name)
                            .font(.system(size: 17))
                            .foregroundStyle(theme.primaryText)
                        Spacer()
                        Image(systemName: "plus")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(theme.secondaryText)
                    }
                    .frame(height: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 已完成

    private var completedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(dot: theme.secondaryText, title: "已完成",
                          count: store.doneTracked.count + store.doneGoals.count)
            if store.doneTracked.isEmpty && store.doneGoals.isEmpty {
                Text("还没有完成的事。")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryText)
            } else {
                ForEach(store.doneTracked) { item in
                    trackedRow(item)
                }
                ForEach(store.doneGoals) { goal in
                    goalRow(goal)
                }
            }
        }
    }

    // MARK: - Pieces

    private func sectionHeader(dot: Color, title: String, count: Int) -> some View {
        HStack(spacing: 7) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(title)
                .font(.headline)
                .foregroundStyle(theme.primaryText)
            Text("\(count)")
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
            Spacer()
        }
    }

    private func emptyCard(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 24))
                .foregroundStyle(theme.secondaryText)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(theme.primaryText)
            Text(detail)
                .font(.caption)
                .foregroundStyle(theme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.border, lineWidth: 1))
    }
}

/// 创建目标 (iuL 录屏）: seven categories, each row
/// an icon with a + on the right; tapping opens
/// the title form for that category.
struct CreateGoalView: View {
    @EnvironmentObject private var theme: DayNightTheme
    @ObservedObject private var store = GoalStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var pickedCategory: String?
    @State private var title = ""
    @State private var subtitle = ""

    var body: some View {
        NavigationStack {
            List {
                if let pickedCategory {
                    Section("目标") {
                        TextField("目标名字", text: $title)
                        TextField("一句话说明（可空）", text: $subtitle)
                        LabeledContent("分类", value: pickedCategory)
                    }
                    Section {
                        Button("创建") {
                            store.addGoal(title: title, subtitle: subtitle,
                                          category: pickedCategory)
                            dismiss()
                        }
                        .disabled(title.trimmingCharacters(
                            in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    Section("选个分类") {
                        ForEach(Array(GoalStore.categories.enumerated()), id: \.offset) { _, category in
                            Button {
                                pickedCategory = category.name
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: category.icon)
                                        .foregroundStyle(theme.museBlue)
                                        .frame(width: 26)
                                    Text(category.name)
                                        .foregroundStyle(theme.primaryText)
                                    Spacer()
                                    Image(systemName: "plus")
                                        .foregroundStyle(theme.secondaryText)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("创建目标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
