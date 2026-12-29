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
                    .font(.system(size: 12, weight: .medium))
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

    /// With the candidates below, the bar says what they are for and narrows
    /// them down.
    private var heading: some View {
        HStack(spacing: 0) {
            title
            if typing.canFilter { CandidateOrderPicker(typing: typing) }
        }
    }

    /// English has no reading: what was typed is one of the candidates.
    private var title: some View {
        Text(typing.reading.isEmpty ? L("全部候选", "All candidates") : typing.listedReading)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Color(TypingColor.ink))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            // The end is what is being typed. Another reading may differ at
            // either end.
            .truncationMode(typing.filter.group == nil ? .head : .middle)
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
                        if isForSpace { Color.clear.surface(TypingColor.selection, in: Capsule()) }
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

/// Words and characters by how common they are, or only single characters.
private struct CandidateOrderPicker: View {
    let typing: TypingModel

    var body: some View {
        HStack(spacing: 0) {
            FilterButton(title: L("词频", "Frequency"), isOn: !typing.filter.showsSingles) { typing.showSingles(false) }
                .accessibilityLabel(L("按词频显示", "By frequency"))
                .accessibilityIdentifier("typing.byFrequency")
            FilterButton(title: L("单字", "Single"), isOn: typing.filter.showsSingles) { typing.showSingles(true) }
                .accessibilityLabel(L("只看单字", "Single characters"))
                .accessibilityIdentifier("typing.singles")
        }
        .fixedSize()
    }
}

/// Can be tapped over the bar's full height.
private struct FilterButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: isOn ? .semibold : .regular))
                .foregroundStyle(Color(isOn ? TypingColor.selected : TypingColor.ink))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(minWidth: 44)
                .frame(height: 30)
                .background {
                    if isOn { Color.clear.surface(TypingColor.selection, in: Capsule()) }
                }
                .frame(height: TypingMetrics.barHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityAddTraits(isOn ? .isSelected : [])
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
        let hasRail = !typing.readingGroups.isEmpty
        let columns = CandidateGrid.columns(for: typing.listed, width: width, hasRail: hasRail)
        let unit = CandidateGrid.unit(width: width, columns: columns, hasRail: hasRail)
        let rows = CandidateGrid.rows(typing.listed, unit: unit, columns: columns)
        HStack(spacing: CandidateGrid.margin) {
            VStack(spacing: CandidateGrid.margin) {
                if typing.filter.showsSingles { strokes }
                paper(rows, unit: unit, hasRail: hasRail)
            }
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
                .clipShape(RoundedRectangle(cornerRadius: TypingMetrics.panelRadius, style: .continuous))
                .panelSurface(TypingColor.function)
            }
            .frame(width: CandidateGrid.sideWidth)
        }
        .padding(.horizontal, CandidateGrid.margin)
        // Leaves exactly four rows.
        .padding(.bottom, KeyLayout.bottomInset)
    }

    /// In the place of one row, for the first stroke of the character meant.
    private var strokes: some View {
        HStack(spacing: 0) {
            ForEach(FirstStroke.allCases, id: \.self) { stroke in
                let isOn = typing.filter.stroke == stroke
                Button { typing.toggle(stroke) } label: {
                    Text(stroke.symbol).font(.system(size: 18, weight: isOn ? .semibold : .regular))
                }
                .buttonStyle(StrokeKeyStyle(isOn: isOn))
                .disabled(!typing.strokes.contains(stroke))
                .accessibilityLabel(L("首笔\(stroke.name)", "First stroke: \(stroke.name)"))
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityIdentifier("typing.stroke.\(stroke.rawValue)")
            }
        }
        .frame(height: CandidateGrid.rowHeight - CandidateGrid.margin)
        .clipShape(RoundedRectangle(cornerRadius: TypingMetrics.panelRadius, style: .continuous))
        .panelSurface(TypingColor.function)
    }

    /// The readings stay put beside the words of the one chosen.
    private func paper(_ rows: [CandidateGrid.Row], unit: CGFloat, hasRail: Bool) -> some View {
        HStack(spacing: 0) {
            if hasRail { ReadingRail(typing: typing) }
            words(rows, unit: unit)
        }
        .clipShape(RoundedRectangle(cornerRadius: TypingMetrics.paperRadius, style: .continuous))
        .panelSurface(TypingColor.selection, radius: TypingMetrics.paperRadius)
    }

    private func words(_ rows: [CandidateGrid.Row], unit: CGFloat) -> some View {
        let highlighted = typing.highlighted
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    HStack(spacing: 0) {
                        ForEach(row.cells) { cell in
                            word(cell, width: unit * CGFloat(cell.span), isForSpace: cell.candidate == highlighted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) {
                        if row.id != rows.first?.id {
                            Color(TypingColor.rule).frame(height: 1).padding(.horizontal, CandidateGrid.wordPadding)
                        }
                    }
                    .padding(.horizontal, CandidateGrid.inset)
                    .frame(height: CandidateGrid.rowHeight)
                    .onAppear {
                        if row.id == rows.last?.id { typing.loadMoreCandidates() }
                    }
                }
            }
        }
        .scrollPosition($position)
        .scrollEdgeEffectHidden(true, for: .all)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in offset = y }
        .onScrollPhaseChange { _, phase in if phase == .interacting { typing.browsed() } }
        .holdsOrder(typing)
        .onChange(of: typing.reading) { _, _ in position.scrollTo(edge: .top) }
        .onChange(of: typing.filter) { _, _ in position.scrollTo(edge: .top) }
        .overlay {
            if rows.isEmpty {
                Text(typing.filter.showsSingles ? L("没有单字", "No single characters") : L("没有候选词", "No candidates"))
                    .font(.system(size: 15))
                    .foregroundStyle(Color(TypingColor.secondary))
            }
        }
    }

    private func word(_ cell: CandidateGrid.Cell, width: CGFloat, isForSpace: Bool) -> some View {
        Button { typing.choose(listed: cell.candidate) } label: {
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
        .decidesOnHold(typing) { typing.longPressed(listed: cell.candidate, isTouch: $0) }
    }

    private func sideKey(_ title: String, symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 18))
            } else {
                Text(title).font(.system(size: 16)).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(PanelKeyStyle(radius: TypingMetrics.panelRadius))
        .accessibilityLabel(title)
    }

    private func pageKey(_ title: String, symbol: String, direction: Int, rows: Int) -> some View {
        let target = CandidateGrid.page(from: offset, by: direction, rows: rows, visibleRows: typing.filter.showsSingles ? CandidateGrid.rowsBelowStrokes : CandidateGrid.visibleRows)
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

/// The ways to read the letters, always at hand. The list has the words of the
/// one chosen; tapped again, it goes back to the one in use.
private struct ReadingRail: View {
    let typing: TypingModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = typing.shownGroup
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(typing.readingGroups) { group in
                        ReadingButton(group: group, isOn: group == shown) { typing.toggle(group) }.id(group.id)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollEdgeEffectHidden(true, for: .all)
            .onAppear { if let shown { scroll.scrollTo(shown.id) } }
            .onChange(of: shown?.id) { _, id in
                if let id { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { scroll.scrollTo(id) } }
            }
        }
        .frame(width: CandidateGrid.railWidth)
        .background(Color(TypingColor.function))
        .id(typing.reading)
        .accessibilityIdentifier("typing.readings")
    }
}

/// The one chosen is a tab that opens onto the paper with its words.
private struct ReadingButton: View {
    let group: PinyinComposition.ReadingGroup
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        let lines = group.label.lines
        Button(action: action) {
            VStack(spacing: 0) {
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index])
                        .font(.system(size: CandidateGrid.railFontSize(lines: lines.count), weight: isOn ? .semibold : .regular))
                        .lineLimit(1)
                        .minimumScaleFactor(CandidateGrid.railMinimumScale)
                }
            }
            .foregroundStyle(Color(isOn ? TypingColor.selected : TypingColor.ink))
            .padding(.horizontal, CandidateGrid.railPadding)
            .frame(width: CandidateGrid.railWidth, height: CandidateGrid.railKeyHeight)
            .background {
                if isOn {
                    UnevenRoundedRectangle(topLeadingRadius: TypingMetrics.panelRadius, bottomLeadingRadius: TypingMetrics.panelRadius, style: .continuous)
                        .fill(Color(TypingColor.selection))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityLabel(L("拼音 \(group.title)", "Pinyin \(group.title)"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("typing.reading.\(group.title)")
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
                    Color.clear.panelSurface(
                        configuration.isPressed ? TypingColor.wordPressed : TypingColor.spaceWord,
                        radius: TypingMetrics.keyRadius
                    )
                }
            }
            .frame(width: width, height: CandidateGrid.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { KeyFeedback.play(.character) }
            }
    }
}

/// The five touch each other, so that none of the strip is dead.
private struct StrokeKeyStyle: ButtonStyle {
    let isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(isOn ? TypingColor.selected : TypingColor.ink).opacity(isEnabled ? 1 : 0.3))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if isOn || configuration.isPressed {
                    RoundedRectangle(cornerRadius: TypingMetrics.keyRadius, style: .continuous)
                        .fill(Color(configuration.isPressed ? TypingColor.functionPressed : TypingColor.selection))
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { KeyFeedback.play(.modifier) }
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
