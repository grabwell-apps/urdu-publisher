import Composer
import SwiftUI

/// Format › Tabs… (InPage's Tabs dialog): position, alignment and leader of each stop, Add, Modify, Remove,
/// Remove All, and the default interval. Applies to every paragraph the selection touches.
struct TabsDialog: View {
    static let alignments = ["Left", "Right", "Centre", "Decimal", "Comma"]
    /// Leader choices: none, dots, dashes, underline (InPage's list).
    static let leaders: [(String, UInt16)] = [("None", 0), ("Dotted", 0x2E), ("Dashed", 0x2D), ("Underline", 0x5F)]

    let startTabs: [TabStop]
    let startDefault: Double
    let rightToLeft: Bool
    let done: (_ tabs: [TabStop]?, _ defaultTab: Double?) -> Void

    @State private var tabs: [TabStop]
    @State private var defaultTab: Double
    @State private var selected: Int?
    @State private var position: Double = 0
    @State private var alignment = 0
    @State private var leader: UInt16 = 0

    init(tabs: [TabStop], defaultTab: Double, rightToLeft: Bool,
         done: @escaping (_ tabs: [TabStop]?, _ defaultTab: Double?) -> Void) {
        startTabs = tabs; startDefault = defaultTab; self.rightToLeft = rightToLeft; self.done = done
        _tabs = State(initialValue: tabs)
        _defaultTab = State(initialValue: defaultTab > 0 ? defaultTab : 36)
    }

    private func sorted(_ t: [TabStop]) -> [TabStop] {
        var seen = Set<Double>()
        return t.sorted { $0.position < $1.position }.filter { seen.insert(($0.position * 100).rounded()).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tabs").font(.headline)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    List(selection: $selected) {
                        ForEach(tabs.indices, id: \.self) { i in
                            HStack {
                                Text("\(tabs[i].position.formatted(.number.precision(.fractionLength(0...2)))) pt")
                                Spacer()
                                Text(LocalizedStringKey(Self.alignments[min(4, max(0, tabs[i].alignment))]))
                                    .foregroundStyle(.secondary)
                            }
                            .tag(i)
                        }
                    }
                    .frame(width: 200, height: 170)
                    .onChange(of: selected) { _, i in
                        guard let i, tabs.indices.contains(i) else { return }
                        position = tabs[i].position; alignment = tabs[i].alignment; leader = tabs[i].leader
                    }
                    Text(rightToLeft ? "Positions are measured from the column's right edge."
                                     : "Positions are measured from the column's left edge.")
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(width: 200, alignment: .leading)
                }
                Form {
                    LabeledContent("Position") {
                        HStack(spacing: 4) {
                            TextField("", value: $position, format: .number.precision(.fractionLength(0...2)))
                                .labelsHidden().frame(width: 70)
                            Text("pt").foregroundStyle(.secondary)
                        }
                    }
                    Picker("Alignment", selection: $alignment) {
                        ForEach(Self.alignments.indices, id: \.self) { i in Text(LocalizedStringKey(Self.alignments[i])).tag(i) }
                    }
                    Picker("Leader", selection: $leader) {
                        ForEach(Self.leaders, id: \.1) { l in Text(LocalizedStringKey(l.0)).tag(l.1) }
                        if !Self.leaders.contains(where: { $0.1 == leader }) {
                            Text(String(UnicodeScalar(leader).map(Character.init) ?? "?")).tag(leader)
                        }
                    }
                    HStack {
                        Button("Add") {
                            tabs = sorted(tabs.filter { abs($0.position - position) > 0.005 }
                                          + [TabStop(position: max(0, position), alignment: alignment, leader: leader)])
                            selected = tabs.firstIndex { abs($0.position - position) < 0.005 }
                        }
                        .disabled(position < 0 || tabs.count >= TabRecords.limit)
                        Button("Modify") {
                            guard let i = selected, tabs.indices.contains(i) else { return }
                            var t = tabs
                            t[i] = TabStop(position: max(0, position), alignment: alignment, leader: leader)
                            tabs = sorted(t)
                        }
                        .disabled(selected == nil)
                    }
                    HStack {
                        Button("Remove") {
                            guard let i = selected, tabs.indices.contains(i) else { return }
                            tabs.remove(at: i); selected = nil
                        }
                        .disabled(selected == nil)
                        Button("Remove All") { tabs = []; selected = nil }.disabled(tabs.isEmpty)
                    }
                    LabeledContent("Default stops every") {
                        HStack(spacing: 4) {
                            TextField("", value: $defaultTab, format: .number.precision(.fractionLength(0...2)))
                                .labelsHidden().frame(width: 70)
                            Text("pt").foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(width: 300)
            }
            Text("Up to \(TabRecords.limit) stops per paragraph.").font(.footnote).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { done(nil, nil) }.keyboardShortcut(.cancelAction)
                Button("OK") {
                    let d = max(1, defaultTab)
                    done(tabs == startTabs ? nil : tabs,
                         abs(d - (startDefault > 0 ? startDefault : 36)) < 0.005 ? nil : d)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}
