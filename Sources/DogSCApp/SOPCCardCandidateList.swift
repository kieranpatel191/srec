import SwiftUI

struct SOPCCardCandidateList: View {
    let cards: [SOPCCardSuggestion]
    let focused: Int?
    @Binding var checked: Set<Int>
    let onPreview: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(String(format: appLocalized("%d 处候选"), cards.count)).font(.caption.bold())
                Spacer()
                Button(appLocalized(checked.count == cards.count ? "取消全选" : "全选")) {
                    checked = checked.count == cards.count ? [] : Set(cards.indices)
                }.buttonStyle(.link).font(.caption).accessibilityIdentifier("packaging.batch.selectAll")
            }
            ForEach(cards.indices, id: \.self) { i in
                let card = cards[i]
                HStack(spacing: 7) {
                    Toggle(isOn: Binding(get: { checked.contains(i) }, set: { include in
                        if include { checked.insert(i) } else { checked.remove(i) }
                    })) {
                        Text(String(format: appLocalized("勾选第 %d 张"), i + 1))
                    }
                    .toggleStyle(.checkbox).labelsHidden()
                    .accessibilityIdentifier("packaging.batch.check.\(i)")
                    Button { onPreview(i) } label: {
                        HStack(spacing: 7) {
                            Text(SOPCPackagingPanel.clock(card.anchorTime))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(verbatim: card.leftTitle + " / " + card.rightTitle)
                                .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(focused == i ? [.isSelected] : [])
                    .accessibilityIdentifier("packaging.batch.preview.\(i)")
                }
                .font(.callout)
                .padding(.horizontal, 6).padding(.vertical, 5)
                .background(focused == i ? Color.accentColor.opacity(0.16) : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }
}
