import SwiftUI

enum AppLinks {
    static let privacyPolicy = URL(string: "https://github.com/tonyxu-io/type4me/blob/HEAD/docs/legal/ios-privacy.md")!
    static let support = URL(string: "https://github.com/tonyxu-io/type4me/issues")!
    static let upstream = URL(string: "https://github.com/joewongjc/type4me")!
}

/// Names the third-party services dictation sends data to and asks before
/// their first use (`AIConsent`).
struct AIConsentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "hand.raised")
                    .scaledFont(28, weight: .medium)
                    .foregroundStyle(T4.ink)
                    .padding(.top, 8)
                Text(L("发送到第三方 AI 服务", "Sending to Third-Party AI Services"))
                    .scaledFont(26, weight: .heavy)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(L(
                    "\(Brand.name) 没有自己的服务器。听写时，下面这些你自己配置的服务会收到数据，由它们按各自的隐私政策处理：",
                    "\(Brand.name) has no servers of its own. When you dictate, the services you set up below receive data and handle it under their own privacy policies:"
                ))
                .scaledFont(15)
                .foregroundStyle(T4.secondary)
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 12) {
                    ForEach(AIConsent.recipients, id: \.self) { recipient in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(recipient.name)
                                .scaledFont(16, weight: .semibold)
                                .foregroundStyle(T4.ink)
                            Text(recipient.receives)
                                .scaledFont(14)
                                .foregroundStyle(T4.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .t4Card()

                VStack(alignment: .leading, spacing: 12) {
                    DataPoint(
                        symbol: "arrow.left.arrow.right",
                        title: L("以后换服务商", "If you change provider"),
                        detail: L("换服务商、模型或地址后，这份同意继续有效，数据会发给新的那个", "This agreement goes on with another provider, model or address, and the new one receives the data")
                    )
                    DataPoint(
                        symbol: "iphone",
                        title: L("本机和其他 iPhone", "This iPhone and your others"),
                        detail: L("历史记录存在本机。打开 iCloud 同步时，历史记录和这份同意也会加密同步到你的其他 iPhone，在那边同样有效", "History is kept on this iPhone. With iCloud Sync on, it and this agreement also sync, encrypted, to your other iPhones, where the agreement counts too")
                    )
                    DataPoint(
                        symbol: "hand.raised",
                        title: L("随时撤回", "Withdraw anytime"),
                        detail: L("在「设置」里撤回授权", "Withdraw this in Settings")
                    )
                }
                Link(L("隐私政策", "Privacy Policy"), destination: AppLinks.privacyPolicy)
                    .scaledFont(14, weight: .medium)
                    .frame(minHeight: 44)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button(L("同意并继续", "Agree and Continue")) { model.answerAIConsent(agreed: true) }
                    .buttonStyle(PrimaryButtonStyle())
                Button(L("暂不", "Not Now")) { model.answerAIConsent(agreed: false) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(T4.background)
        }
        .background(DottedCanvas())
    }
}
