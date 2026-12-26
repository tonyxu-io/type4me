import SwiftUI

/// Pinyin on a thin line, the candidates under it. Each candidate can be
/// tapped over the bar's full height.
struct CandidateBar: View {
    let typing: TypingModel
    @State private var position = ScrollPosition(edge: .leading)

    private static let readingHeight: CGFloat = 14

    var body: some View {
        HStack(spacing: 0) {
            if typing.showsAllCandidates {
                heading
            } else {
                candidates
            }
            Button { typing.toggleAllCandidates() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 16, weight: .medium))
                    .rotationEffect(.degrees(typing.showsAllCandidates ? 180 : 0))
                    .foregroundStyle(Color(TypingColor.ink))
                    .padding(.top, typing.showsAllCandidates ? 0 : Self.readingHeight)
                    .frame(width: 44, height: TypingMetrics.barHeight)
                    .background {
                        if typing.showsAllCandidates { Circle().fill(Color(TypingColor.function)).frame(width: 34, height: 34) }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(KeyPressStyle(feedback: .modifier))
            .accessibilityLabel(typing.showsAllCandidates ? L("收起候选", "Fewer candidates") : L("全部候选", "All candidates"))
            .accessibilityIdentifier("typing.allCandidates")
        }
        .overlay(alignment: .topLeading) {
            if !typing.showsAllCandidates {
                Text(typing.reading)
                    .font(.system(size: 12))
                    .foregroundStyle(Color(TypingColor.secondary))
                    .lineLimit(1)
                    // The end is what is being typed.
                    .truncationMode(.head)
                    .frame(height: Self.readingHeight)
                    .padding(.leading, TypingMetrics.barFade + 12)
                    .padding(.trailing, 50)
                    .padding(.top, 1)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("typing.reading")
            }
        }
    }

    /// With the candidates below, the bar says what they are for. English has
    /// no reading: what was typed is one of them.
    private var heading: some View {
        Text(typing.reading.isEmpty ? L("全部候选", "All candidates") : typing.reading)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Color(TypingColor.ink))
            .lineLimit(1)
            .truncationMode(.head)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("typing.reading")
    }

    private var candidates: some View {
        let spaceCandidate = typing.spaceCandidate
        return ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 0) {
                ForEach(typing.candidates) { candidate in
                    CandidateButton(candidate: candidate, isForSpace: candidate == spaceCandidate) {
                        typing.choose(candidate)
                    }
                    .decidesOnHold(typing) { typing.longPressed(candidate, isTouch: $0) }
                    .onAppear {
                        if candidate.id == typing.candidates.last?.id { typing.loadMoreCandidates() }
                    }
                }
            }
            .padding(.leading, TypingMetrics.barFade)
        }
        .scrollPosition($position)
        .scrollEdgeEffectHidden(true, for: .all)
        .holdsOrder(typing)
        .onChange(of: typing.reading) { _, _ in position.scrollTo(edge: .leading) }
        .fadesAtTheEdges()
    }

    private struct CandidateButton: View {
        let candidate: PinyinComposition.Candidate
        /// Only what space takes is highlighted.
        let isForSpace: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Text(candidate.text)
                    .font(.system(size: 19, weight: isForSpace ? .semibold : .regular))
                    .foregroundStyle(Color(isForSpace ? TypingColor.selected : TypingColor.ink))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(minWidth: 40)
                    .frame(height: 30)
                    .background {
                        if isForSpace { Capsule().fill(Color(TypingColor.selection)) }
                    }
                    .padding(.top, 16)
                    .padding(.bottom, 2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(KeyPressStyle(feedback: .character))
            .accessibilityAddTraits(isForSpace ? .isSelected : [])
        }
    }
}

/// Phrases to tap before anything is typed, in the candidates' place. Space
/// stays a space, so none of them is highlighted.
struct SuggestionBar: View {
    let typing: TypingModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition(edge: .leading)

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(typing.suggestions, id: \.self) { text in
                    phrase(text, isFirst: text == typing.suggestions.first)
                        .transition(.opacity)
                }
            }
            // Only what the text model adds slides in. The rest is just there.
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: typing.suggestionRefreshes)
            .padding(.leading, TypingMetrics.barFade)
            .padding(.trailing, 16)
        }
        .scrollPosition($position)
        .scrollEdgeEffectHidden(true, for: .all)
        .onChange(of: typing.suggestionRound) { _, _ in position.scrollTo(edge: .leading) }
        .fadesAtTheEdges()
        .holdsOrder(typing)
    }

    private func phrase(_ text: String, isFirst: Bool) -> some View {
        Button { typing.choose(suggestion: text) } label: {
            Text(text)
                .font(.system(size: 19))
                .foregroundStyle(Color(TypingColor.ink))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(minWidth: 44)
                .frame(height: 32)
                .frame(height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .character))
        .decidesOnHold(typing) { typing.longPressed(suggestion: text, isTouch: $0) }
        .accessibilityLabel(L("推荐：\(text)", "Suggestion: \(text)"))
        .accessibilityIdentifier(isFirst ? "typing.firstSuggestion" : "typing.suggestion")
    }
}

extension View {
    /// Words scroll out softly beside the mode and the next button.
    fileprivate func fadesAtTheEdges() -> some View {
        mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: TypingMetrics.barFade)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
            }
        }
    }

    /// Keeps the bar's order while a finger is on it or it is still moving.
    func holdsOrder(_ typing: TypingModel) -> some View {
        gesture(TouchWatcher { typing.touched(.candidates, isDown: $0) })
            .onScrollPhaseChange { _, phase in typing.touched(.scrolling, isDown: phase != .idle) }
            .onDisappear {
                typing.touched(.candidates, isDown: false)
                typing.touched(.scrolling, isDown: false)
            }
    }
}

/// All the candidates in place of the keys: the words on one quiet surface,
/// and beside them the keys that edit and the ones that turn pages.
struct AllCandidates: View {
    let typing: TypingModel
    let width: CGFloat

    @State private var position = ScrollPosition(edge: .top)
    @State private var offset: CGFloat = 0

    var body: some View {
        let unit = CandidateGrid.unit(width: width)
        let rows = CandidateGrid.rows(typing.candidates, unit: unit)
        HStack(spacing: CandidateGrid.margin) {
            paper(rows, unit: unit)
            VStack(spacing: 10) {
                VStack(spacing: 6) {
                    sideKey(L("删除", "Delete"), symbol: "delete.left") { typing.tap(.delete) }
                    sideKey(L("重输", "Clear")) { typing.discardComposition() }
                }
                VStack(spacing: 0) {
                    pageKey(L("上一页", "Previous page"), symbol: "chevron.up", direction: -1, rows: rows.count)
                    Color(TypingColor.rule).frame(height: 1).padding(.horizontal, 10)
                    pageKey(L("下一页", "Next page"), symbol: "chevron.down", direction: 1, rows: rows.count)
                }
                .background(Color(TypingColor.function))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .frame(width: CandidateGrid.sideWidth)
        }
        .padding(.horizontal, CandidateGrid.margin)
        // Leaves exactly four rows.
        .padding(.bottom, KeyLayout.bottomInset)
    }

    private func paper(_ rows: [CandidateGrid.Row], unit: CGFloat) -> some View {
        let spaceCandidate = typing.spaceCandidate
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    HStack(spacing: 0) {
                        ForEach(row.cells) { cell in
                            word(cell, width: unit * CGFloat(cell.span), isForSpace: cell.candidate == spaceCandidate)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) {
                        if row.id != rows.first?.id {
                            Color(TypingColor.rule).frame(height: 1).padding(.horizontal, CandidateGrid.wordPadding)
                        }
                    }
                    .onAppear {
                        if row.cells.last?.candidate.id == typing.candidates.last?.id { typing.loadMoreCandidates() }
                    }
                }
            }
            .padding(.horizontal, CandidateGrid.inset)
        }
        .scrollPosition($position)
        .scrollEdgeEffectHidden(true, for: .all)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in offset = y }
        .onScrollPhaseChange { _, phase in if phase == .interacting { typing.browsed() } }
        .holdsOrder(typing)
        .onChange(of: typing.reading) { _, _ in position.scrollTo(edge: .top) }
        .background(Color(TypingColor.selection))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func word(_ cell: CandidateGrid.Cell, width: CGFloat, isForSpace: Bool) -> some View {
        Button { typing.choose(cell.candidate) } label: {
            Text(cell.candidate.text)
                .font(.system(size: cell.lines > 1 ? 17 : CandidateGrid.fontSize, weight: isForSpace ? .semibold : .regular))
                .foregroundStyle(Color(isForSpace ? TypingColor.spaceWordInk : TypingColor.ink))
                .lineLimit(cell.lines)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, CandidateGrid.wordPadding)
                .frame(minHeight: 36)
        }
        .buttonStyle(CandidateWordStyle(width: width, isForSpace: isForSpace))
        .accessibilityAddTraits(isForSpace ? .isSelected : [])
        .decidesOnHold(typing) { typing.longPressed(cell.candidate, isTouch: $0) }
    }

    private func sideKey(_ title: String, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 18))
            } else {
                Text(title).font(.system(size: 16)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(PanelKeyStyle(radius: 12))
        .accessibilityLabel(title)
    }

    private func pageKey(_ title: String, symbol: String, direction: Int, rows: Int) -> some View {
        let target = CandidateGrid.page(from: offset, by: direction, rows: rows)
        return Button {
            typing.browsed()
            position.scrollTo(y: target)
        } label: {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
        }
        .buttonStyle(PanelKeyStyle(radius: 0))
        // Less than a point is rounding, or the bounce at an end.
        .disabled((target - offset) * CGFloat(direction) < 1)
        .accessibilityLabel(title)
    }
}

/// The highlight hugs the word; the touch area is the whole cell.
private struct CandidateWordStyle: ButtonStyle {
    let width: CGFloat
    let isForSpace: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if configuration.isPressed || isForSpace {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(configuration.isPressed ? TypingColor.wordPressed : TypingColor.spaceWord))
                }
            }
            .frame(width: width, height: CandidateGrid.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { KeyFeedback.play(.character) }
            }
    }
}

private struct PanelKeyStyle: ButtonStyle {
    let radius: CGFloat
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(TypingColor.ink).opacity(isEnabled ? 1 : 0.3))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Color(configuration.isPressed ? TypingColor.functionPressed : TypingColor.function),
                in: RoundedRectangle(cornerRadius: radius, style: .continuous)
            )
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { KeyFeedback.play(.modifier) }
            }
    }
}
