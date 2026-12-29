import SwiftUI

/// Settings › General & About › Acknowledgements: where the app comes from,
/// and the license texts that have to travel with it.
struct AcknowledgementsView: View {
    @State private var notices: [Notice] = []

    private struct Notice: Identifiable {
        let id: String
        let title: String
        let text: String
    }

    var body: some View {
        Form {
            Section {
                Text(L(
                    "TypeX 基于 Jonathan Wong 和贡献者们的 Type4Me 开发，按 MIT 许可证使用。TypeX 是独立项目，与 Type4Me 没有隶属关系，也未获其背书。",
                    "TypeX is based on Type4Me by Jonathan Wong and contributors, used under the MIT License. It is an independent project, not affiliated with or endorsed by Type4Me."
                ))
                .foregroundStyle(T4.ink)
                Link(L("Type4Me 项目主页", "Type4Me on GitHub"), destination: AppLinks.upstream)
            }
            ForEach(notices) { notice in
                Section {
                    Text(notice.text)
                        .scaledFont(12)
                        .foregroundStyle(T4.ink)
                        .textSelection(.enabled)
                } header: {
                    Text(notice.title).foregroundStyle(T4.secondary)
                }
            }
        }
        .settingsPage(L("致谢与许可", "Acknowledgements"))
        .task { notices = Self.load() }
    }

    private static func load() -> [Notice] {
        let resources: [(name: String, type: String?, title: String)] = [
            ("LICENSE", nil, L("TypeX 与 Type4Me", "TypeX and Type4Me")),
            ("Orb-LICENSE", nil, L("录音光球", "Recording Orb")),
            ("THIRD_PARTY_NOTICES", "txt", L("打字键盘的第三方组件", "Typing Keyboard Components")),
        ]
        return resources.compactMap { resource in
            guard let url = Bundle.main.url(forResource: resource.name, withExtension: resource.type),
                  let text = try? String(contentsOf: url, encoding: .utf8)
            else { return nil }
            return Notice(id: resource.name, title: resource.title, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
