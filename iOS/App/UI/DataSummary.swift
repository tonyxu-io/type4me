import SwiftUI

/// One thing to know before deciding: a label and what it comes down to.
struct DataPoint: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .scaledFont(16, weight: .medium)
                .foregroundStyle(T4.ink)
                .frame(minWidth: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(T4.ink)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(T4.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The rest of it, a tap away.
struct DataDetails: View {
    let title: String
    let text: String
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(T4.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(T4.ink)
                .frame(minHeight: 44)
        }
        .tint(T4.accent)
    }
}
