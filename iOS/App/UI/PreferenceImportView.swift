import SwiftUI

/// What merging a preference file would change, before it does.
struct PreferenceImportView: View {
    let file: PreferenceFile
    let store: PreferenceStore
    /// Called with how many items were added or updated.
    let onMerged: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var merge: PreferenceMerge
    @State private var chosen: Set<PreferenceSection>
    @State private var countsChanged = false
    @State private var errorMessage: String?

    init(file: PreferenceFile, store: PreferenceStore, merge: PreferenceMerge, onMerged: @escaping (Int) -> Void) {
        self.file = file
        self.store = store
        self.onMerged = onMerged
        _merge = State(initialValue: merge)
        _chosen = State(initialValue: Set(PreferenceSection.allCases))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(introduction)
                    .font(.system(size: 15))
                    .foregroundStyle(T4.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if countsChanged { notice(L("这台 iPhone 上的内容刚有变化，数量已经更新，请再确认一次。", "Something on this iPhone just changed, so these counts were updated. Please check them again.")) }
                if let errorMessage { notice(errorMessage) }

                if !file.sections.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(file.sections) { section in
                            if section != file.sections.first { Divider().overlay(T4.border) }
                            row(section)
                        }
                    }
                    .t4Card(padding: 14)
                }

                Text(L(
                    "两边都有的，保留次数较多的记录和较近的使用时间，次数不会相加。模糊音只会多开几组，不会关掉已经打开的。",
                    "For anything on both sides, the higher count and the later use are kept; counts are never added together. Fuzzy pairs are only turned on, never off."
                ))
                .font(.system(size: 13))
                .foregroundStyle(T4.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
            }
            .padding(20)
        }
        .background(DottedCanvas())
        .navigationTitle(L("导入偏好文件", "Import Preference File"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L("取消", "Cancel")) { dismiss() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button(actionTitle) { canMerge ? save() : dismiss() }
                .buttonStyle(PrimaryButtonStyle())
                .monospacedDigit()
                .disabled(canMerge && changes == 0)
                .opacity(canMerge && changes == 0 ? 0.4 : 1)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
        }
    }

    // MARK: - Texts

    private var introduction: String {
        guard canMerge else {
            return L("没有可以合并到这台 iPhone 的内容，不会有任何改动。", "There's nothing to merge into this iPhone, so nothing will change.")
        }
        guard let date = file.exportedAt else {
            return L("勾选要合并到这台 iPhone 的内容。", "Check what to merge into this iPhone.")
        }
        let day = date.formatted(.dateTime.year().month().day().locale(AppLanguage.current.locale))
        return L("\(day)导出。勾选要合并到这台 iPhone 的内容。", "Exported \(day). Check what to merge into this iPhone.")
    }

    private var actionTitle: String {
        guard canMerge else { return L("完成", "Done") }
        guard changes > 0 else { return L("合并", "Merge") }
        return L("合并 \(changes) 项", changes == 1 ? "Merge 1 Item" : "Merge \(changes) Items")
    }

    /// Why this part can't be taken now.
    private func obstacle(_ section: PreferenceSection) -> String? {
        guard section == .sentences, !SharedSettings.keyboardRemembersText else { return nil }
        return L("「参考打过的内容」已关闭，这台 iPhone 不保存句子。", "Use Recent Typing is off, so this iPhone doesn't keep sentences.")
    }

    /// Which switch it takes for this part to be used.
    private func dormant(_ section: PreferenceSection) -> String? {
        let name: String
        switch section {
        case .hotwords: return nil
        case _ where SharedSettings.keyboardTyping != true: name = L("键盘输入", "Keyboard Typing")
        case .fuzzyPinyin, .quickPhrases, .blocked: return nil
        case .picks:
            guard !SharedSettings.keyboardLearnsPicks else { return nil }
            name = L("记住选词", "Learn My Picks")
        case .corrections:
            guard !SharedSettings.keyboardLearnsCorrections else { return nil }
            name = L("记住改正", "Learn My Corrections")
        case .phrases:
            guard !SharedSettings.keyboardSuggestions else { return nil }
            name = L("推荐词", "Suggested Phrases")
        case .sentences:
            guard !AIConsent.ranksCandidates else { return nil }
            name = L("智能排序", "Smart Ranking")
        }
        return L("在设置里打开「\(name)」后才会用到。", "Used once \(name) is on in Settings.")
    }

    // MARK: - Rows

    private func row(_ section: PreferenceSection) -> some View {
        let counts = merge.counts[section] ?? PreferenceCounts()
        let available = isAvailable(section)
        let isOn = available && chosen.contains(section)
        return Button {
            if isOn { chosen.remove(section) } else { chosen.insert(section) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(isOn ? T4.ink : T4.controlOutline.opacity(available ? 1 : 0.4))
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(PreferenceText.title(section))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(available ? T4.ink : T4.tertiary)
                    detail(PreferenceText.changes(counts), T4.secondary)
                    if let leftOut = PreferenceText.leftOut(counts) { detail(leftOut, T4.tertiary) }
                    if counts.changes > 0, let note = obstacle(section) ?? dormant(section) { detail(note, T4.secondary) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func detail(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 13))
            .monospacedDigit()
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func notice(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(T4.recording)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(T4.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 14))
    }

    // MARK: - Merging

    private func isAvailable(_ section: PreferenceSection) -> Bool {
        merge.changes(in: [section]) > 0 && obstacle(section) == nil
    }

    private var canMerge: Bool { PreferenceSection.allCases.contains(where: isAvailable) }
    private var selected: Set<PreferenceSection> { chosen.filter(isAvailable) }
    private var changes: Int { merge.changes(in: selected) }

    private func save() {
        errorMessage = nil
        countsChanged = false
        let count = changes
        do {
            if let fresh = try store.apply(file, selected, shown: merge) {
                merge = fresh
                countsChanged = true
                announce(L("数量已经更新，请再确认一次。", "The counts were updated. Please check them again."))
            } else {
                onMerged(count)
                dismiss()
            }
        } catch {
            let reason = PreferenceText.failure(error)
            // Some parts may be in already; what is left shows in the counts.
            if let fresh = try? store.preview(file) { merge = fresh }
            errorMessage = L("没有全部合并。可以再试一次，不会重复。\n\(reason)", "Not everything was merged. You can try again; nothing is added twice.\n\(reason)")
            announce(errorMessage ?? reason)
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
