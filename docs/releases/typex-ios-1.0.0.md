# TypeX 1.0.0 (1) TestFlight 发版材料

> 状态：材料已备好，**还不能提交审核**，先解决下面的「提交审核前必须解决」。没有签名的归档，也没有上传。
> 适用：`iOS/project.yml` 里的 `MARKETING_VERSION` 1.0.0、`CURRENT_PROJECT_VERSION` 1。TypeX 是独立的新 App，和 App Store 上的 Type4Me（1.2.0）不共用版本号。

## 提交审核前必须解决

| 事项 | 说明 |
|---|---|
| 后台待命 | 为了让键盘随时能叫起录音，App 在两次听写之间会循环播放无声音频，并开一个看不见的画中画。准则 2.5.4 只允许后台模式用于它本来的用途，很可能因此被拒。打算改成：在 App 前台开始录音，切回原来的 App 后在键盘上点「完成」；没有录音时不留在后台。要改语音流程并在真机上验证 |
| 键盘内录音 | 实验功能，用隐藏网页在键盘里录音。Apple 的文档说键盘扩展用不了麦克风，正式版应去掉 |
| 键盘打开 App | 通过响应链找到 `UIApplication` 再调用 `openURL`，不是扩展的公开用法 |
| 授权范围 | 换服务商、同步到其他 iPhone 时沿用原来的授权，见文末「审核风险」 |

## 上传前先定下来

| 事项 | 说明 |
|---|---|
| Bundle ID | Release 现在是 `io.tonyxu.typex.ios`，第一次上传后不能再改。[改名计划](../rebrand-plan.md)原本建议用不带品牌的前缀；要换就在上传前改 `iOS/Signing.local.xcconfig` |
| 名字 | App Store 已有公司 TypeX Limited 的键盘 App。先查商标，并确认 App Store Connect 能用这个名字 |
| 隐私政策 | App 和商店里的链接都指向仓库默认分支。这个分支合并并推送后，链接打开的才是 TypeX 的政策；外部测试前必须做完 |
| 真机 | `iOS/README.md` 的真机检查还没做，尤其是第 44 项 iCloud 同步，要用两台 iPhone |

## 在 App Store Connect 里填写

| 栏目 | 内容 |
|---|---|
| 平台、主要语言 | iOS，简体中文 |
| 名称 | TypeX Keyboard。主屏幕和键盘列表里显示的名字仍是 TypeX，长名字放不下，界面里也会变成「TypeX Keyboard 键盘」 |
| Bundle ID | `io.tonyxu.typex.ios` |
| SKU | `typex-ios` |
| 类别 | 效率（Productivity） |
| 隐私政策 | <https://github.com/tonyxu-io/type4me/blob/HEAD/docs/legal/ios-privacy.md> |
| 反馈邮箱、审核联系人 | **由你填写** |

开发者网站上要有这些标识，Xcode 自动签名时通常会建好：

- App ID：`io.tonyxu.typex.ios`、`io.tonyxu.typex.ios.keyboard`、`io.tonyxu.typex.ios.widgets`
- App Group：`group.io.tonyxu.typex.ios`
- iCloud 容器：`iCloud.io.tonyxu.typex.ios`，只给主 App，用 iCloud Documents

### 出口合规

`Info.plist` 已写 `ITSAppUsesNonExemptEncryption = false`，上传后不会再问。依据：App 只用 iOS 自带的加密，即 HTTPS、CryptoKit（iCloud 同步的 AES-GCM、腾讯云签名的 HMAC）和钥匙串，没有自带或自己实现的加密算法。以后加入别的加密库时要重新判断。

### App 隐私

建议选「不收集数据」，和三个 `PrivacyInfo.xcprivacy` 一致：开发者没有服务器，也没有统计或广告 SDK；语音和文字只发给用户用自己的账号和 API Key 配置的服务；iCloud 里的内容开发者读不到。这是按 Apple 对「收集」的定义作出的判断，提交前请自己确认。

## 构建

在 Mac 上，用 Xcode 26 或更新版本：

```bash
cd iOS
xcodegen generate
xcodebuild test -project Type4MeiOS.xcodeproj -scheme Type4MeiOS \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:Type4MeUnitTests
xcodebuild archive -project Type4MeiOS.xcodeproj -scheme Type4MeiOS -configuration Release \
  -destination 'generic/platform=iOS' -archivePath .build/TypeX.xcarchive -allowProvisioningUpdates
xcodebuild -exportArchive -archivePath .build/TypeX.xcarchive \
  -exportOptionsPlist ExportOptions.plist -exportPath .build/export -allowProvisioningUpdates
```

`ExportOptions.plist` 只导出 IPA，不上传。上传前检查签名里的权限：

```bash
cd .build/export && unzip -q *.ipa && codesign -d --entitlements - Payload/*.app
```

- App ID、App Group 和 iCloud 容器都是上面的正式标识，不带 `.dev`。
- `com.apple.developer.icloud-container-environment` 是 `Production`。
- `get-task-allow` 是 `false`。

确认要上传时，用 Transporter 打开这个 IPA，或在 Xcode 的 Organizer 里选 Distribute App。每上传一次，`CURRENT_PROJECT_VERSION` 都要加 1，App、键盘和小组件共用这一个号。

先发给内部测试员，不需要审核；发给外部测试员的第一个版本要过 Beta 版审核。

## TestFlight：Beta 版 App 说明

### 简体中文

TypeX 是语音和打字键盘。轻点麦克风听写，长按说命令，拼音和英文也能直接打。需要你自己的语音识别服务 API Key；润色、翻译和 AI 辅助还需要文本模型的 API Key。内容只发给你自己配置的服务，开发者没有服务器。

TypeX 基于开源项目 Type4Me 开发，是独立的 App，与 Type4Me 没有隶属关系。

### English

TypeX is a keyboard for speaking and typing. Tap the mic to dictate, hold it to speak a command, or type in Pinyin and English. You need your own API key for a speech recognition service, and one for a text model for cleanup, translation and AI Assist. Your content goes only to the services you set up; the developer runs no servers.

TypeX is built on the open-source project Type4Me. It is an independent app, not affiliated with Type4Me.

## TestFlight：测试重点

### 简体中文

感谢测试 TypeX 1.0.0！请重点体验：

- 在几个常用 App 里切到 TypeX 键盘，检查每次都能弹出、能打字。
- 用拼音和英文打字，看候选是否合适，选过的词下次是否排在前面。
- 轻点麦克风听写，再长按说一条命令，确认结果先预览、点了才插入。
- 有两台 iPhone 时打开「iCloud 同步」：API Key、授权、历史、热词、片段和设置应在另一台出现；删除和清空也应传过去。
- 在一台上撤回授权，或删除 iCloud 里的同步数据，检查另一台是否跟着变化。

「iCloud 同步」会带上 API Key 和历史记录，加密后存进你自己的 iCloud。请只在登录你的 Apple 账号的 iPhone 都是你自己的时打开。

遇到问题时，请通过 GitHub Issues 反馈 iOS 版本、机型和步骤。输入诊断里有你打过的字，分享前请检查。

### English

Thank you for testing TypeX 1.0.0! Please try:

- Switch to the TypeX keyboard in the apps you use most. Check that it opens and types every time.
- Type in Pinyin and English. Check that the candidates fit, and that words you picked come first the next time.
- Tap the mic to dictate, then hold it and speak a command. Check that you see the result first and that it goes in only when you tap it.
- With two iPhones, turn on iCloud Sync. API keys, your agreement, history, hotwords, snippets and settings should appear on the other one, and so should anything you delete or clear.
- Withdraw your agreement on one iPhone, or delete the synced data in iCloud, and check that the other one follows.

iCloud Sync includes API keys and history, encrypted in your own iCloud. Turn it on only if all iPhones signed in to your Apple Account are yours.

If something goes wrong, open a GitHub issue with your iOS version, iPhone model and the steps. Typing reports contain text you typed, so look them over before sharing.

## Beta 版审核备注

提交时附上一组**限额、可随时停用**的演示 API Key，只填在 App Store Connect 里，不要写进仓库。没有 Key，审核员用不了听写。

> TypeX is a custom keyboard for typing and dictation. No account is needed. Speech and text features use the user's own API keys; demo keys for review are provided in the sign-in information field.
>
> To test: open the app, follow the setup, add the keyboard in Settings › General › Keyboard › Keyboards, and turn on Allow Full Access. Enter the demo keys in Settings, agree to share data with the service, then open Notes, switch to TypeX and tap the mic.
>
> Full Access lets the keyboard talk to the app, which records, and keep what it learns. Typing works without it. The audio background mode keeps a recording going after the user returns to the app they are typing in. Between dictations, while a voice session is on, the app plays silent audio and holds a minimal Picture in Picture session so that the keyboard can start the next recording; the user can end the session at any time, and it ends by itself after an idle time (60 minutes unless changed in Settings, where it can also be set to never). What is typed is kept for the history only if the user turns that on.
>
> Before anything is sent to a third-party AI service, the app names the service and the data and asks for permission. The permission stays valid when the user picks another provider. If the user turns on iCloud Sync, which is off until they choose it, the permission also applies on their other iPhones; the sync screen says so. It can be withdrawn at any time in Settings › Privacy & Data.
>
> TypeX is based on the MIT-licensed project Type4Me and credits it in Settings › General & About › Acknowledgements.

**审核风险**：准则 5.1.2(i) 要求在把个人数据交给第三方 AI 之前说明去向并取得同意。换服务商不再问，以及把同意同步到其他 iPhone，都可能被认为不够。被拒时，改成换服务商或在新 iPhone 上首次使用时再确认一次。
