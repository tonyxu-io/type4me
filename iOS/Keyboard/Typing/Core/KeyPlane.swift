import CoreGraphics

/// The keys as they should look right now. A plain value, so the view can
/// tell which keys changed and redraw only those.
struct KeyPlane: Equatable {
    enum Label: Equatable {
        case text(String, size: CGFloat, bold: Bool = false)
        case symbol(String)
        /// Both characters, the current language larger.
        case language(InputLanguage)
        case mic(MicState)
    }

    /// `unavailable` is hollow: pressing it explains or opens the app.
    enum MicState: Equatable { case ready, unavailable, recording }

    enum Style: Equatable { case letter, function, submit, recording, command }

    struct Face: Equatable {
        var label: Label
        var style: Style
        /// Dimmed, and ignores touches.
        var enabled = true
        /// A line under the glyph: caps lock.
        var underlined = false
    }

    /// `held` and `commanding` have a finger on the mic, `locked` doesn't.
    enum Recording: Equatable { case none, held, commanding, locked, processing }

    let layout: KeyLayout
    let faces: [Face]

    func index(at point: CGPoint) -> Int? {
        guard let placed = layout.key(at: point), let index = layout.keys.firstIndex(of: placed) else { return nil }
        return faces[index].enabled ? index : nil
    }
}

extension TypingModel {
    func plane(width: CGFloat, globe: Bool, mic: KeyPlane.MicState, recording: KeyPlane.Recording) -> KeyPlane {
        let rows: KeyLayout.Rows
        switch face {
        case _ where recording != .none, .emoji: rows = .none
        case .letters: rows = .letters
        case .numbers: rows = .numbers(language)
        case .symbols: rows = .symbols(language)
        }
        let emojiSlot: Key
        switch (face, field.kind) {
        case (.emoji, _): emojiSlot = .letters
        case (.letters, .email): emojiSlot = .character("@")
        case (.letters, .url): emojiSlot = .character(".")
        default: emojiSlot = .emoji
        }
        let layout = KeyLayout(width: width, rows: rows, bottom: recording == .locked
            ? .lockedRecording
            : .keys(face: face == .numbers || face == .symbols ? .letters : .numbers, emojiSlot: emojiSlot, globe: globe))
        return KeyPlane(layout: layout, faces: layout.keys.map { placed in
            var face = look(of: placed.key, width: placed.face.width, mic: mic)
            switch recording {
            case .none: break
            case .held where placed.key == .mic: face = .init(label: .mic(.recording), style: .recording)
            case .commanding where placed.key == .mic: face = .init(label: .mic(.recording), style: .command)
            case .locked: break
            case .held, .commanding, .processing: face.enabled = false
            }
            return face
        })
    }

    private func look(of key: Key, width: CGFloat, mic: KeyPlane.MicState) -> KeyPlane.Face {
        switch key {
        case .character(let character):
            guard character.first?.isLetter == true, character.first?.isASCII == true else {
                return .init(label: .text(character, size: 22), style: .letter)
            }
            // Letters stay small in Chinese unless shift is really on.
            return shift == .off || isComposing && !isComposingWord
                ? .init(label: .text(character, size: 23), style: .letter)
                : .init(label: .text(character.uppercased(), size: 22), style: .letter)
        case .shift:
            guard !isComposing || isComposingWord else { return .init(label: .text("'", size: 23), style: .function) }
            return .init(
                label: .symbol(shift == .off ? "shift" : "shift.fill"),
                style: shift == .off ? .function : .letter,
                underlined: shift == .locked
            )
        case .delete: return .init(label: .symbol("delete.left"), style: .function)
        case .numbers: return .init(label: .text("123", size: 16), style: .function)
        case .symbols: return .init(label: .text("#+=", size: 16), style: .function)
        case .letters:
            return .init(label: .text(language == .chinese && face != .emoji ? "拼音" : "ABC", size: width < 40 ? 14 : 16), style: .function)
        case .language: return .init(label: .language(language), style: .function, enabled: canTypeChinese)
        case .emoji: return .init(label: .symbol("face.smiling"), style: .function)
        case .globe: return .init(label: .symbol("globe"), style: .function)
        case .space: return .init(label: .text(spaceTitle, size: 16), style: .letter)
        case .mic: return .init(label: .mic(mic), style: .letter)
        case .enter:
            if isComposing, !isComposingWord {
                return .init(label: .text(language == .chinese ? "原文" : "raw", size: 16), style: .function)
            }
            let submits = field.returnKey.submits && isReturnEnabled
            return .init(
                label: .text(field.returnKey.title(language), size: 16, bold: submits),
                style: submits ? .submit : .function,
                enabled: isReturnEnabled
            )
        case .cancelRecording: return .init(label: .text(L("取消", "Cancel"), size: 17, bold: true), style: .function)
        case .finishRecording: return .init(label: .text(L("■  完成", "■  Done"), size: 17, bold: true), style: .letter)
        }
    }

    /// Says what pressing space would do.
    var spaceTitle: String {
        if isComposingWord {
            guard let first = spaceCandidate, first.id != PinyinComposition.Candidate.rawID else { return "space" }
            return first.text.count <= 12 ? first.text : "correct"
        }
        if let first = spaceCandidate {
            return first.text.count <= 5 ? first.text : "选定"
        }
        if announcesLanguage { return language == .chinese ? "拼音" : "English" }
        return language == .chinese ? "空格" : "space"
    }
}
