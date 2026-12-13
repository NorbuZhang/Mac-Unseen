import SwiftUI

struct PageCard: Identifiable, Equatable {
    let id: String
    let title: String
    var compact = false
}

extension ContainerValues {
    @Entry var pageCard: PageCard? = nil
}

extension View {
    func pageCard(_ id: String, _ title: String, compact: Bool = false) -> some View {
        containerValue(\.pageCard, PageCard(id: id, title: title, compact: compact))
    }
}

extension SystemReportCard {
    func sortableReport() -> some View {
        pageCard(category.id, title ?? category.title)
    }
}

struct PageCardOrder {
    static func key(for section: DashboardSection) -> String { "page.cardOrder." + section.rawValue }

    private let stored: [String]
    let visible: [PageCard]

    init(saved: Data, cards: [PageCard]) {
        var seen = Set<String>()
        let ids = saved.isEmpty ? [] : (try? JSONDecoder().decode([String].self, from: saved)) ?? []
        stored = ids.filter { seen.insert($0).inserted }
        let available = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        visible = stored.compactMap { available[$0] } + cards.filter { seen.insert($0.id).inserted }
    }

    // Keep slots for temporarily disconnected devices and unavailable sensors.
    func saving(_ order: [String]) -> Data {
        let active = Set(order)
        var remaining = order.makeIterator()
        var merged = stored.map { active.contains($0) ? (remaining.next() ?? $0) : $0 }
        merged.append(contentsOf: remaining)
        return (try? JSONEncoder().encode(merged)) ?? Data()
    }
}

private struct CardRow: Identifiable {
    let first: Subview
    var second: Subview?
    var id: Subview.ID { first.id }
}

struct PageCards<Header: View>: View {
    let section: DashboardSection
    let children: SubviewsCollection
    @Binding var saved: Data
    @ViewBuilder let header: (CardOrderButton?) -> Header

    var body: some View {
        let order = PageCardOrder(saved: saved, cards: children.compactMap { $0.containerValues.pageCard })
        let rows = arrangedRows(order)
        header(order.visible.count > 1 ? CardOrderButton(
            cards: order.visible, canReset: !saved.isEmpty, onChange: { ids in
                saved = ids.map { order.saving($0) } ?? Data()
            }
        ) : nil)
        ForEach(rows) { row in
            if let second = row.second {
                if section == .environment {
                    EnvironmentTopCardLayout { row.first; second }.frame(height: 180)
                } else {
                    HStack(alignment: .top, spacing: 16) { row.first; second }
                }
            } else {
                row.first
            }
        }
    }

    private func arrangedRows(_ order: PageCardOrder) -> [CardRow] {
        let lookup = Dictionary(children.compactMap { child in
            child.containerValues.pageCard.map { ($0.id, child) }
        }, uniquingKeysWith: { first, _ in first })
        var queue = order.visible.makeIterator()
        var rows = [CardRow]()
        for child in children {
            // Instructions and update timestamps stay in their original positions.
            guard child.containerValues.pageCard != nil, let card = queue.next(), let view = lookup[card.id] else {
                rows.append(CardRow(first: child))
                continue
            }
            if card.compact, let previous = rows.last, previous.second == nil,
               previous.first.containerValues.pageCard?.compact == true {
                rows[rows.count - 1].second = view
            } else {
                rows.append(CardRow(first: view))
            }
        }
        return rows
    }
}

struct CardOrderButton: View {
    let cards: [PageCard]
    let canReset: Bool
    let onChange: ([String]?) -> Void
    @State private var editing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(tr("调整顺序"), systemImage: "arrow.up.arrow.down") { editing.toggle() }
            .buttonStyle(.borderless).foregroundStyle(.secondary)
            .popover(isPresented: $editing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr("调整卡片顺序")).font(.headline)
                    Text(tr("拖动卡片或使用箭头调整顺序。")).font(.caption).foregroundStyle(.secondary)
                    List {
                        ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                            HStack(spacing: 9) {
                                Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                Text(tr(card.title)).lineLimit(1).help(tr(card.title))
                                Spacer(minLength: 4)
                                ForEach([-1, 1], id: \.self) { delta in
                                    Button {
                                        move(IndexSet(integer: index), to: delta < 0 ? index - 1 : index + 2)
                                    } label: {
                                        Image(systemName: delta < 0 ? "chevron.up" : "chevron.down")
                                            .frame(width: 20, height: 22).contentShape(Rectangle())
                                    }
                                    .buttonStyle(.borderless)
                                    .disabled(!cards.indices.contains(index + delta))
                                    .accessibilityLabel(tr(card.title) + " " + tr(delta < 0 ? "上移" : "下移"))
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .onMove(perform: move)
                    }
                    .listStyle(.plain)
                    .frame(height: min(CGFloat(cards.count) * 34 + 10, 340))
                    Divider()
                    HStack {
                        Button(tr("恢复默认顺序")) { update(nil) }.disabled(!canReset)
                        Spacer()
                        Button(tr("完成")) { editing = false }.keyboardShortcut(.defaultAction)
                    }
                }.padding(18).frame(width: 340)
            }
    }

    private func move(_ offsets: IndexSet, to destination: Int) {
        var ids = cards.map(\.id)
        guard offsets.allSatisfy(ids.indices.contains), (0...ids.count).contains(destination) else { return }
        ids.move(fromOffsets: offsets, toOffset: destination)
        update(ids)
    }

    private func update(_ order: [String]?) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { onChange(order) }
    }
}
