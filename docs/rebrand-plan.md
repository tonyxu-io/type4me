# Rebrand plan: from Type4Me fork to a personal product

> Document type: plan (fork only, do not send upstream)
> Status: Phases 2 and 3 are implemented on `feat/ios-full-keyboard`, not yet built or checked on a device. The other phases are open
> Date: 2026-12-26
> Baseline: `9af94405` on `feat/ios-full-keyboard`, compared with upstream `joewongjc/type4me` main at `a06615ae`

> **Name decided: TypeX.** It replaces the working name Tonyvox. The rest of this document keeps the original proposal, so read "Tonyvox" as "TypeX" and `tonyvox` as `typex`.

### What's done and what's left

| Item | State |
|---|---|
| Release and Dev identity, version 1.0.0 (1) | Done in `iOS/Signing.local.xcconfig` and `iOS/project.yml`. Check with `xcodebuild -showBuildSettings` that the `[config=Debug]` values apply |
| Darwin names, visible text, links, UI test labels | Done. Update check is off (`UpdateCheck.manifestURL` is nil) |
| Icon, marks, README, `LICENSE`, Acknowledgements, privacy policy | Done. Alternate icons are gone |
| Links in the app | They point to `tonyxu-io/type4me`, which GitHub redirects after a rename. The privacy link opens the default branch, so it shows the TypeX policy only once this work is there. Issues must be enabled on the fork |
| TestFlight | Prepared, nothing uploaded: [TypeX 1.0.0 release materials](releases/typex-ios-1.0.0.md). The bundle ID in use is `io.tonyxu.typex.ios`, not the brand-free prefix recommended below; it is fixed by the first upload |
| Screenshots | The Type4Me ones are out of `iOS/README.md`. Take new ones on a device |
| App colors | Unchanged; only the mark is teal |
| Name clearance | **Open, with a known conflict**, see below |

> **Name conflict to settle before any public release.** The US App Store already has a keyboard app, "Acti: Agentic Keyboard", from a company called **TypeX Limited** (`cc.typex.app`), as well as "TypeX - Freely & Secure" (`com.hash.coco`, social) and "Type X - Vintage Expander" (music). A keyboard from a company with the same name is the serious one: it risks a trademark complaint, a rejection or users mixing the two up. Search USPTO, EUIPO and CNIPA (classes 9 and 42), and try to reserve the name in App Store Connect. Changing the name later touches `Signing.local.xcconfig`, the strings listed in `iOS/README.md` and the documents, not the bundle ID.

## 1. Summary

Turn `tonyxu-io/type4me` into two things that no longer get in each other's way:

- **Upstream contributor.** General fixes keep going to `joewongjc/type4me` as small PRs, under the Type4Me name.
- **Own product.** The full typing keyboard ships as a separate iPhone app with its own name, icon, bundle ID and support channel, and credits Type4Me openly.

| Decision | Recommendation |
|---|---|
| Scope | iPhone only. Keep using the upstream Mac app as the companion; don't ship a Mac or Android build |
| Name | **Tonyvox** (working name, see [section 4](#4-name)) |
| Bundle ID prefix | `io.tonyxu.voicekeyboard`: carries no brand name, so a later rename doesn't touch it |
| Icon | New mark: a sound wave that ends in a text cursor. Nothing from the "4!" mark |
| License | Stay MIT. Keep the upstream copyright line, add your own |
| Internal names | Leave `Type4Me*` modules, `t4m_*`, `tf_*` and file formats alone, to keep upstream merges cheap |
| Migration | New app installs beside the old one; move data by preference file and Mac QR code |

**Decide before Phase 2:** the name and the bundle ID prefix. An App Store app can't change its bundle ID after the first upload; the display name can change later.

## 2. Where things stand

| Fact | Consequence |
|---|---|
| `origin/main` has no commits of its own and is 81 behind upstream | It can become a clean mirror |
| `feat/ios-full-keyboard` is 9 commits ahead and 81 behind | A trial merge conflicts in 4 files: `VoiceSession.swift`, `VocabularyStore.swift`, `VocabularySettingsView.swift` and `DoubaoChatClientTests.swift` |
| 8 of those 9 commits exist only on this machine | Back them up (push to the fork) before any restructuring |
| `72952299` is one snapshot of 281 files, including Mac and Android changes | It can't be sent upstream as it is. 16 of the 72 files this branch changes outside `iOS/` already match upstream |
| The fork signs as `io.tonyxu.type4me`, "Type4Me Dev", `type4me-dev://` | The identity is already configurable through `Signing.xcconfig`; the rebrand builds on that |
| Upstream is live on the App Store | The fork must be clearly a different app, not a re-skin |

Your upstream PRs (every PR number in this document is in `joewongjc/type4me`):

| PR | State on 2026-12-26 |
|---|---|
| #457 trailing slash, #461 words after a sentence final, #469 bulk-add hotwords | Merged |
| #459 Azure as a built-in text model | Closed by policy: cloud platforms use the Custom provider |
| #462 provider switch fixes and Azure guide | Open. The requested change and the screenshot are in; waiting for the maintainer |
| #460 dictation inside the keyboard | Open, 40 files |

## 3. What goes upstream, what stays in the fork

**Rule:** if a Type4Me user would want it and it doesn't depend on the typing keyboard, offer it upstream first. If it changes what the product is, or carries your brand, it stays here.

### Upstream

| Change | How |
|---|---|
| #462, #460 | Finish these first. If #460 is declined, it becomes a fork feature |
| Darwin notification names built from the App Group | New small PR. See the finding below |
| Acknowledgements page and full license texts in the app | New PR. No screen shows them today, and the Mac notice file only links to several of them |
| Contrast and switch colors on Mac, iOS and Android | Extract from `72952299` after checking what upstream already has. One PR per platform |
| Fixes in `9af94405` and `effd7a40` (interrupted dictation, last words) | Only the parts that apply without the typing keyboard, and after #460 is settled |
| Full keyboard and pinyin engine | Don't open a PR of this size. Open an issue and ask whether upstream wants it; assume it doesn't |

> **Finding: two installed copies disturb each other.** `iOS/Shared/DictationIPC.swift` uses fixed names such as `com.type4me.ios.command`. Darwin notifications are system-wide, so your app and the App Store Type4Me wake each other when both are installed. The data itself is separate (each has its own App Group), but `keyboardAppeared` can reach the wrong app. This must be fixed before release and is useful upstream too.

### Fork only

- Typing keyboard, `iOS/PinyinEngine`, `iOS/CandidateModel`, learning, Smart Ranking, AI Assist, preference files
- Name, icon, colors, signing, privacy policy, store listing, update and support links
- This document and `iOS/Signing.local.xcconfig`

### Branches

```text
joewongjc/main ──▶ main               mirror, fast-forward only, never commit here
                    ├─▶ fix/…, feat/…  upstream PRs, always cut from main
                    └─▶ product        the app; merges main regularly; releases are tagged here
```

- **Merge** `main` into `product`; don't rebase it. The history is large and conflicts would come back every time.
- Set `product` as the fork's default branch, so visitors see your README.
- `product` is a long-lived branch, which `AGENTS.md` doesn't allow by default. Add the exception in the fork's copy.
- Keep all branding in its own commits, so an upstream PR never picks it up. Before each PR, search its diff for the new name, `io.tonyxu` and the Team ID.
- Merge upstream at least once per upstream release. 81 commits already produce conflicts.

## 4. Name

A personal brand should say who made it, work in Chinese and English, and not contain "Type4Me", "4Me" or a "4".

Checked on 2026-12-26: App Store search (US and China), Homebrew casks for some, domain registry, GitHub, and a short web search. **This is a first screen, not a trademark clearance.**

| Name | Idea | App Store US/CN | Domains | Verdict |
|---|---|---|---|---|
| **Tonyvox** | Tony + *vox* (voice) | No match | `.app` unregistered, `.com` taken | **Recommended.** Personal, clear, easy to say in both languages |
| **Koushu 口述** | "To dictate" in Chinese | No match | `.app` unregistered, `.com` taken | Best Chinese meaning, but descriptive, so hard to protect; opaque in English |
| **Dictony** | Dictate + Tony | No match | `.app` unregistered, `.com` taken | Clever, but can be misheard in English in an embarrassing way |
| **Xuvox** | Xu + *vox* | No match | `.app` unregistered, `.com` taken | Hard to pronounce, and close to VOXU, a voice-to-text trademark filing |
| **Type4Me by Tony** | Keeps the link | n/a | n/a | Avoid: looks official and invites confusion |

Rejected because the name is already used for voice or dictation software: Hushtype, Voxkey, SayKey, Utter, Murmur, Koe, ToneScribe, Voxtap, Tonvo. Voxu is out because of the VOXU filing.

Suggested form:

- Store name: `Tonyvox: Voice Keyboard` / `Tonyvox 语音键盘`
- Home screen and keyboard list: `Tonyvox`
- URL scheme: `tonyvox`
- Repository: `tonyxu-io/tonyvox`. Renaming keeps GitHub's fork link and redirects the old address

**Before committing to it:** search USPTO, EUIPO and CNIPA in classes 9 and 42, reserve the name in App Store Connect, and register the `.app` domain.

## 5. Icon and visual identity

The MIT license covers the artwork files but doesn't clearly give you the right to use Type4Me's name and logo as your brand. Replace every form of the "4!" mark.

| Concept | Description | Notes |
|---|---|---|
| **A. Wave to cursor (recommended)** | Three or four sound bars, the last one a tall text cursor | Says "voice becomes text" without letters; still readable at 26 pt in the keyboard |
| B. T cursor | A "T" whose stem is a text cursor | Ties to the name, but many text apps use a T |
| C. Speaking key | A keycap with a sound wave | Close to upstream's keycap icon set, so it separates less |

**Style:** avoid upstream's black mark with a red dot. Start from deep teal on warm white, with an inverted dark version. Keep the 4.5:1 text and 3:1 control contrast rule from `AGENTS.md`.

**To replace for the iPhone app:**

- `iOS/App/Assets.xcassets`: `AppIcon` (light, dark, tinted), 6 alternate icons and their previews, `MarkGlyph`, `MarkDot`, `Wordmark`
- `iOS/Keyboard/Assets.xcassets`: `MarkGlyph`, `MarkDot`
- `BrandMark` in `Theme.swift` and `OpenAppButton` in `KeyboardRootView.swift`, which draw the glyph and the dot as two layers
- `scripts/generate-ios-app-icons.py`, which paints the "4"
- `AppIconChoice.swift` and the alternate icon list in `iOS/project.yml`. Ship version 1 with the main icon only
- README header, screenshots and store images

Draw the master as SVG, and check it at 1024, 60 and 26 px in light, dark and tinted.

## 6. Bundle and identifiers

### iPhone app

| Item | Now | Release | Development |
|---|---|---|---|
| `T4M_BUNDLE_ID_PREFIX` | `io.tonyxu.type4me` | `io.tonyxu.voicekeyboard` | `io.tonyxu.voicekeyboard.dev` |
| App / keyboard / widgets | `….ios`, `….ios.keyboard`, `….ios.widgets` | Same pattern | Same pattern |
| App Group | `group.io.tonyxu.type4me.ios` | `group.io.tonyxu.voicekeyboard.ios` | `group.io.tonyxu.voicekeyboard.dev.ios` |
| `T4M_DISPLAY_NAME` | Type4Me Dev | Tonyvox | Tonyvox Dev |
| `T4M_URL_SCHEME` | `type4me-dev` | `tonyvox` | `tonyvox-dev` |
| Version | 1.2.0 (4) | 1.0.0 (1) | same |

Put these in the tracked `iOS/Signing.local.xcconfig`, which upstream's file already includes. Use `[config=Debug]` values for the development column, and check with `xcodebuild -showBuildSettings` that they apply.

**Then change what the config doesn't reach:**

1. `DarwinName` in `DictationIPC.swift`: derive the names from the App Group.
2. Visible "Type4Me" text: about 56 lines in `iOS/App`, `Keyboard`, `Shared`, `Preferences` and `Widgets`, in Chinese and English. Use one constant fed by `T4M_DISPLAY_NAME`, so that upstream merges conflict less.
3. Usage descriptions in `project.yml` and `InfoPlist.strings`. Text about the Mac QR code must still say "Type4Me", because that is the Mac app's name.
4. Links to `joewongjc`: update file (`UpdateCheck.swift`), privacy policy and support (`AIConsentView.swift`).
5. UI tests that look for the label `Type4Me` (`KeyboardDriverTests.swift`).

> **Update check is a release blocker.** `UpdateCheck` reads upstream's `updates-ios.json`. A TestFlight or App Store build would offer your users the *Type4Me* app as an update. Turn it off or point it at your own file.

### Keep as they are

| Name | Why |
|---|---|
| Modules, targets and folders (`Type4MeiOS`, `Sources/Type4Me`, …) | Invisible to users. Renaming touches hundreds of files (704 mention the name) and breaks every merge |
| Logger and queue names `com.type4me.*`, `t4m_*`, `tf_*` | Same |
| Keychain services `com.type4me.ios.*` | Separated by access group on iOS |
| `type4me.preferences` format | Old exports must stay importable. Change only the exported file name |
| `type4me://import` and the QR payload | Needed to read codes from the upstream Mac app. Only read this format; don't register the `type4me` scheme |

### Mac and Android, if you ever ship them

Don't just change the Mac bundle ID. As the code stands, such a build would:

- share `~/Library/Application Support/Type4Me` with the installed Type4Me (`AppDataLocation` ignores the bundle ID on purpose);
- use the same Keychain services (`com.type4me.grouped`, `com.type4me.scalar`) and trigger access prompts;
- sync into the same `Type4Me Sync` iCloud Drive folder;
- show upstream's releases, and file issues in upstream's repository with upstream's GitHub client ID.

Each needs its own value first, plus your own Developer ID, notary profile, provisioning profile and `UpdatePolicy`. Never reuse Team `T98LK79X2K` or `scripts/Type4Me.provisionprofile`. `APP_FLAVOR` in `scripts/package-app.sh` is a good place to start. Android needs a new `applicationId`; its `namespace` can stay.

## 7. License and attribution

MIT allows a renamed, closed or paid fork, as long as the copyright and license notice stay with it. This is a practical reading, not legal advice.

1. **`LICENSE`:** keep the text and upstream's line, and add yours:

   ```text
   Copyright (c) 2026 Type4Me Contributors
   Copyright (c) 2026 Tony Xu
   ```

2. **README, near the top:**

   > Tonyvox is based on [Type4Me](https://github.com/joewongjc/type4me) by Jonathan Wong and contributors, used under the MIT License. It is an independent project, not affiliated with or endorsed by Type4Me.

3. **In the app:** add Settings › About › Acknowledgements with that sentence, the MIT text and all third-party notices. `THIRD_PARTY_NOTICES.txt` is bundled with the keyboard, but nothing in the app displays it.
4. **Git history:** keep it, with every author. Don't squash or start a fresh repository.
5. **Store listing:** don't use "Type4Me" in the name, subtitle or keywords. One credit line in the description is fine.
6. **Contributing back:** work you send upstream is MIT there too. If you later close part of the fork, keep that code out of upstream PRs.

**Third-party parts of the typing keyboard:**

| Part | License | To do |
|---|---|---|
| AOSP PinyinIME (modified) | Apache-2.0 | Keep `NOTICE`, the license text and the change marks |
| Wanxiang word list | CC BY 4.0 | Credit and state changes. **Ask the author where the corpus came from before any public release**, as `iOS/PinyinEngine/README.md` already says |
| Conway Stroke Data | CC BY 4.0 | Credit and state changes |
| pinyin-ime-reranker-4M weights | Apache-2.0; data ODC-BY and MIT | Keep the notice and the file's metadata. Don't copy from its GPL-3.0 training code |
| Provider logos | Trademarks of their owners | Use only to identify the service |

## 8. Migration

### Your own devices: Type4Me Dev to Tonyvox

The new bundle ID means a separate app, so nothing is overwritten and going back is easy.

| Data | How it moves |
|---|---|
| Hotwords, quick phrases, fuzzy pinyin, learned picks, corrections, phrases, sentences, blocked words | Export a preference file in the old app, import it in the new one |
| API keys, providers, modes, snippets, hotwords, text output | Scan the QR code from the Mac app, using the scanner **inside** Tonyvox |
| Address used in quick phrases | Enter again; exports leave it out on purpose |
| Dictation history (up to 300 entries) | Not covered. Leave it in the old app, or build the bridge below |
| App settings, privacy consents | Set again. Consent should be asked for anew |
| Keyboard, Full Access, microphone | Grant again; iOS ties them to the bundle ID |

Order: back up the old app → install the new one → import → add the keyboard and allow Full Access → use it for a week → remove the old app. Deleting the old app deletes its history.

**Optional bridge for history:** a last build of the old app can also join the new App Group, because both belong to your team, and copy `history.json` there for the new app to import once. Only worth it if you need the history.

### People coming from the App Store Type4Me

They have no preference export, since that is a fork feature. They use the Mac QR code, or set up by hand. State this plainly in the README and don't promise automatic migration. Apps from different teams can't read each other's data.

### Repository

1. Push all work, then create `product` from `feat/ios-full-keyboard`.
2. Fast-forward `main` to upstream, merge it into `product`, and resolve the 4 conflicts.
3. Rename the repository, update `origin`, and add `upstream` as a fetch-only remote.
4. Check that #460 and #462 still point to the right branches. Keep the `pr-assets` branch: the screenshot in #462 loads from it, so confirm it still shows after the rename.

## 9. Phases

| Phase | Work | Done when |
|---|---|---|
| **0. Protect** | Push local commits, create `product`, make `main` a mirror | Nothing exists only on one machine |
| **1. Settle upstream** | Finish #462 and #460, send the Darwin name fix, ask about the full keyboard | Each has an answer, or 3 weeks have passed. Don't let this block Phase 2 |
| **2. Identity** | Clear the name, register IDs, change config, text, links and tests | Release and Dev builds run beside the App Store Type4Me without disturbing each other |
| **3. Look and credits** | Icon, marks, README, `LICENSE`, Acknowledgements, privacy policy | The brand check below is clean |
| **4. Own use** | Migrate your devices, use it daily | One week without data loss or a fallback to the old app |
| **5. TestFlight** | Small external group | Main flows confirmed on real devices |
| **6. App Store** | Listing, review notes, release | Approved |

Phases 2 and 3 are separate commits on `product`. Phases 0 to 3 can be undone; the first App Store Connect upload fixes the bundle ID.

**Brand check.** Every remaining hit must be a credit, the Mac app's name, or on the "keep" list:

```bash
git grep -n -i 'type4me' -- iOS/App iOS/Keyboard iOS/Shared iOS/Preferences iOS/Widgets iOS/project.yml
git grep -n 'joewongjc' -- iOS README.md docs/legal
```

**Device check:** install next to the App Store Type4Me, then dictate in each keyboard, scan a Mac QR code, import an old preference file, switch between Chinese and English, and check light, dark and tinted icons.

## 10. Risks

| Risk | Response |
|---|---|
| App Review sees a copy of an existing app (guidelines on copycats and spam) | Lead with the typing keyboard in name, screenshots and review notes; explain the MIT origin. Read the current guidelines first; they weren't checked for this plan |
| Recording inside the keyboard is rejected | It works around an iOS limit, as #460 says. Keep it off by default and make sure the app works without it, so it can be removed quickly |
| The word list's source turns out to be a problem | Ask now. The fallback is AOSP's own list, with lower accuracy |
| Upstream merges get harder | Merge often, keep internal names, keep branding in few files |
| Name conflict appears later | The bundle ID carries no brand, so only the name, icon and scheme change |
| Relationship with upstream suffers | Tell the maintainer before the public release, credit clearly, keep sending fixes |

## 11. Open decisions

1. **Name:** decided, TypeX, subject to the clearance above.
2. **Distribution:** App Store, or TestFlight and self-built only? Without the App Store, Phase 6 and most review risks disappear.
3. **Bundle ID prefix:** `io.tonyxu.voicekeyboard`, as recommended. It can still change until the first App Store Connect upload.
4. **History:** build the bridge, or start fresh?
5. **Price:** free, or paid? MIT allows both; a paid app makes trademark clearance and the word list question more pressing.
