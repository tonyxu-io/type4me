import SwiftUI
import UniformTypeIdentifiers

/// Saves what Type4Me has learned as one file, and merges such a file in.
struct PreferencesView: View {
    @Environment(\.scenePhase) private var scenePhase

    /// What may leave this iPhone. nil while it can't be read.
    @State private var available: PreferenceMerge?
    @State private var availableError: Error?
    @State private var chosen = Set(PreferenceSection.allCases)
    @State private var picksFile = false
    @State private var isReading = false
    @State private var incoming: Incoming?
    @State private var importError: Error?
    @State private var merged: Int?

    private struct Incoming: Identifiable {
        let id = UUID()
        let file: PreferenceFile
        let merge: PreferenceMerge
    }

    private let store = PreferenceStore.live

    var body: some View {
        Form {
            Section {
                if let available {
                    ForEach(PreferenceSection.allCases) { exportToggle($0, in: available) }
                    exportButton(available)
                } else if let availableError {
                    message(PreferenceText.failure(availableError), symbol: "exclamationmark.circle.fill", color: T4.recording)
                }
            } header: {
                Text(L("导出", "Export")).foregroundStyle(T4.secondary)
            } footer: {
                Text(L(
                    "存成一个 JSON 文件，不含密钥、听写历史和快捷短语用的地址。像密码、验证码、号码、邮箱或链接的内容会自动排除。文件没有加密，里面有你打过的字，请只交给信任的人和地方。",
                    "Saves one JSON file, without API keys, dictation history or the address your quick phrases use. Anything that looks like a password, code, number, email or link is left out. The file isn't encrypted and holds words you've typed, so share it only with people and places you trust."
                ))
                .foregroundStyle(T4.secondary)
            }

            Section {
                Button { picksFile = true } label: {
                    ActionRow(
                        symbol: "square.and.arrow.down",
                        title: L("导入偏好文件", "Import Preference File"),
                        detail: L("先看会改动多少，确认后才合并", "See what would change before anything is merged"),
                        accessory: isReading ? .progress : .chevron
                    )
                }
                .disabled(isReading)
                .fileImporter(isPresented: $picksFile, allowedContentTypes: [.json], onCompletion: read)
                if let importError {
                    message(PreferenceText.failure(importError), symbol: "exclamationmark.circle.fill", color: T4.recording)
                } else if let merged {
                    message(mergedText(merged), symbol: "checkmark.circle.fill", color: T4.success)
                }
            } header: {
                Text(L("导入", "Import")).foregroundStyle(T4.secondary)
            } footer: {
                Text(L(
                    "只会合并，不会删除这台 iPhone 上已有的内容。同一份文件导入多次也不会重复。",
                    "Importing only merges; nothing on this iPhone is removed. Importing the same file twice changes nothing."
                ))
                .foregroundStyle(T4.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(DottedCanvas(base: T4.formBackground))
        .navigationTitle(L("个人偏好", "Personal Preferences"))
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: merged) { _, new in new != nil }
        .onAppear {
            PreferenceExport.removeLeftovers()
            reload()
        }
        .onChange(of: scenePhase) { _, phase in
            // The keyboard may have learned more in another app.
            if phase == .active { reload() }
        }
        .sheet(item: $incoming) { incoming in
            NavigationStack {
                PreferenceImportView(file: incoming.file, store: store, merge: incoming.merge, onMerged: finish)
            }
        }
    }

    // MARK: - Export

    private func exportToggle(_ section: PreferenceSection, in available: PreferenceMerge) -> some View {
        let count = available.result.count(section)
        let amount = count > 0 ? PreferenceText.amount(section, count) : L("还没有内容", "Nothing yet")
        let leftOut = available.counts[section].flatMap(PreferenceText.leftOut)
        return Toggle(isOn: Binding(
            get: { count > 0 && chosen.contains(section) },
            set: { on in if on { chosen.insert(section) } else { chosen.remove(section) } }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(PreferenceText.title(section))
                Text(amount)
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(T4.secondary)
                if let leftOut {
                    Text(leftOut)
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(T4.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityLabel(PreferenceText.title(section))
        .accessibilityHint([amount, leftOut].compactMap { $0 }.joined(separator: L("，", ", ")))
        .disabled(count == 0)
    }

    private func exportButton(_ available: PreferenceMerge) -> some View {
        let content = available.result.only(chosen)
        let count = PreferenceSection.allCases.reduce(0) { $0 + content.count($1) }
        return ShareLink(
            item: PreferenceExport(content: content),
            preview: SharePreview(L("Type4Me 个人偏好", "Type4Me Preferences"))
        ) {
            ActionRow(
                symbol: "square.and.arrow.up",
                title: L("导出偏好文件", "Export Preference File"),
                detail: count > 0
                    ? L("共 \(count) 项，可以存到「文件」或分享出去", count == 1 ? "1 item, to Files or the share sheet" : "\(count) items, to Files or the share sheet")
                    : L("先选中至少一类有内容的偏好", "Turn on at least one kind with something in it"),
                accessory: .none
            )
        }
        .disabled(count == 0)
    }

    private func reload() {
        do {
            available = try store.prepareExport()
            availableError = nil
        } catch {
            available = nil
            availableError = error
        }
    }

    // MARK: - Import

    private func read(_ picked: Result<URL, Error>) {
        merged = nil
        importError = nil
        isReading = true
        Task {
            defer { isReading = false }
            do {
                let file = try await PreferenceFile.read(picked.get())
                incoming = Incoming(file: file, merge: try store.preview(file))
            } catch {
                importError = error
                announce(PreferenceText.failure(error))
            }
        }
    }

    private func finish(_ count: Int) {
        merged = count
        reload()
        Task {
            // Once the sheet is gone, or VoiceOver talks over it.
            try? await Task.sleep(for: .milliseconds(700))
            announce(mergedText(count))
        }
    }

    private func mergedText(_ count: Int) -> String {
        L("已合并 \(count) 项", count == 1 ? "Merged 1 item" : "Merged \(count) items")
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }

    private func message(_ text: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(T4.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 14))
    }
}
