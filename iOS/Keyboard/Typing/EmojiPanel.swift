import CoreText
import SwiftUI
import UIKit

/// Every emoji in one long scroll, with a bar of categories that follows it.
struct EmojiPanel: View {
    @ObservedObject var model: KeyboardModel
    let typing: TypingModel
    let width: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current = EmojiCategory.ID.common
    @State private var grid = EmojiGrid.Handle()

    var body: some View {
        VStack(spacing: 0) {
            header.frame(height: 42)
            categories.frame(height: 36)
            EmojiGrid(categories: EmojiLibrary.categories, width: width, current: $current, handle: grid) { emoji in
                KeyFeedback.play(.character)
                typing.insertEmoji(emoji)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            if let notice = model.notice {
                NoticeLine(notice: notice)
            } else {
                Text(L("表情", "Emoji"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color(TypingColor.ink))
                    .padding(.leading, 13)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            Image(systemName: "delete.left")
                .font(.system(size: 19))
                .foregroundStyle(Color(TypingColor.ink))
                .frame(width: KeyLayout.sideKeyWidth, height: 34)
                .background {
                    let shape = RoundedRectangle(cornerRadius: TypingMetrics.keyRadius, style: .continuous)
                    shape.fill(Color(TypingColor.edge)).offset(y: 1)
                    shape.fill(Color(TypingColor.function))
                }
                .frame(width: KeyLayout.sideKeyWidth + 6, height: 42)
                .contentShape(Rectangle())
                .modifier(KeyRepeat(feedback: .delete, accelerates: true) { typing.tap(.delete) })
                .accessibilityElement()
                .accessibilityLabel(L("删除", "Delete"))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { typing.tap(.delete) }
                .accessibilityIdentifier("emoji.delete")
        }
    }

    private var categories: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(EmojiLibrary.categories) { category in
                        button(category.id)
                    }
                }
                .padding(.horizontal, 3)
            }
            .scrollEdgeEffectHidden(true, for: .all)
            .onChange(of: current) { _, id in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { scroll.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func button(_ id: EmojiCategory.ID) -> some View {
        let selected = id == current
        return Button {
            current = id
            grid.jump(to: id)
        } label: {
            Text(id.title)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .foregroundStyle(Color(selected ? TypingColor.selected : TypingColor.secondary))
                .fixedSize()
                .padding(.horizontal, 8)
                // Eight and a half to a screen: the half says there is more.
                .frame(minWidth: (width - 6) / 8.5)
                .frame(height: 28)
                .background {
                    if selected { Color.clear.surface(TypingColor.selection, in: Capsule()) }
                }
                .frame(height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(KeyPressStyle(feedback: .modifier))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .id(id)
    }
}

@MainActor
private enum EmojiLibrary {
    static let categories: [EmojiCategory] = {
        guard let url = Bundle.main.url(forResource: "emoji", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return EmojiCatalog.parse("", canDraw: { _ in false })
        }
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 30, nil)
        return EmojiCatalog.parse(text) { canDraw($0, with: font) }
    }()

    /// One glyph from the emoji font. A sequence the font doesn't know
    /// falls apart into several, or lands in another font.
    private static func canDraw(_ emoji: String, with font: CTFont) -> Bool {
        let string = NSAttributedString(string: emoji, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(string)) as? [CTRun] ?? []
        guard runs.count == 1, CTRunGetGlyphCount(runs[0]) == 1 else { return false }
        var glyph = CGGlyph()
        CTRunGetGlyphs(runs[0], CFRange(location: 0, length: 1), &glyph)
        let attributes = CTRunGetAttributes(runs[0]) as NSDictionary
        guard glyph != 0, let used = attributes[kCTFontAttributeName as String] else { return false }
        return (CTFontCopyPostScriptName(used as! CTFont) as String).hasPrefix("AppleColorEmoji")
    }
}

/// A collection view, because it reuses its cells: nearly 2,000 colour
/// glyphs kept alive would eat the memory recording needs.
private struct EmojiGrid: UIViewRepresentable {
    let categories: [EmojiCategory]
    let width: CGFloat
    @Binding var current: EmojiCategory.ID
    let handle: Handle
    let pick: (String) -> Void

    static let columns = 8
    static let rowHeight: CGFloat = 44
    static let sectionGap: CGFloat = 8

    @MainActor
    final class Handle {
        fileprivate weak var view: UICollectionView?
        fileprivate var order: [EmojiCategory.ID] = []

        func jump(to id: EmojiCategory.ID) {
            guard let view, let section = order.firstIndex(of: id),
                  let first = view.layoutAttributesForItem(at: IndexPath(item: 0, section: section)) else { return }
            view.setContentOffset(CGPoint(x: 0, y: first.frame.minY), animated: false)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 0
        layout.minimumLineSpacing = 0
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = .clear
        view.showsVerticalScrollIndicator = false
        view.register(Cell.self, forCellWithReuseIdentifier: Cell.id)
        view.dataSource = context.coordinator
        view.delegate = context.coordinator
        handle.view = view
        handle.order = categories.map(\.id)
        resize(layout)
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.parent = self
        if let layout = view.collectionViewLayout as? UICollectionViewFlowLayout { resize(layout) }
    }

    private func resize(_ layout: UICollectionViewFlowLayout) {
        // Rounded down, or eight cells could miss the row by a hair.
        let cell = ((width - 6) / CGFloat(Self.columns) * 3).rounded(.down) / 3
        let size = CGSize(width: max(cell, 1), height: Self.rowHeight)
        guard layout.itemSize != size else { return }
        layout.itemSize = size
        let side = max(0, (width - cell * CGFloat(Self.columns)) / 2)
        layout.sectionInset = UIEdgeInsets(top: 0, left: side, bottom: Self.sectionGap, right: side)
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var parent: EmojiGrid

        init(_ parent: EmojiGrid) { self.parent = parent }

        func numberOfSections(in collectionView: UICollectionView) -> Int { parent.categories.count }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            parent.categories[section].emoji.count
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: Cell.id, for: indexPath)
            (cell as? Cell)?.label.text = parent.categories[indexPath.section].emoji[indexPath.item]
            return cell
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            collectionView.deselectItem(at: indexPath, animated: false)
            parent.pick(parent.categories[indexPath.section].emoji[indexPath.item])
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard let view = scrollView as? UICollectionView else { return }
            // The category of the top row; inside the gap between two, keep
            // the last one.
            let probe = CGPoint(x: view.bounds.midX - 1, y: max(0, view.contentOffset.y) + 1)
            guard let section = view.indexPathForItem(at: probe)?.section else { return }
            let id = parent.categories[section].id
            if parent.current != id { parent.current = id }
        }
    }

    private final class Cell: UICollectionViewCell {
        static let id = "emoji"
        let label = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            label.font = .systemFont(ofSize: 30)
            label.textAlignment = .center
            label.frame = contentView.bounds
            label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            contentView.addSubview(label)
            layer.cornerRadius = TypingMetrics.keyRadius
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override var isHighlighted: Bool {
            didSet { backgroundColor = isHighlighted ? TypingColor.keyPressed : .clear }
        }
    }
}
