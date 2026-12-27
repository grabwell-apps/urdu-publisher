import Composer
import SwiftUI

/// Format › Tabs… (InPage's Tabs dialog): position, alignment and leader of each stop, Add, Modify, Remove,
/// Remove All, and the default interval. Applies to every paragraph the selection touches.
struct TabsDialog: View {
    static let alignments = ["Left", "Right", "Centre", "Decimal", "Comma"]

    let startTabs: [TabStop]
    let startDefault: Double
    let rightToLeft: Bool
    let done: (_ tabs: [TabStop]?, _ defaultTab: Double?) -> Void

    @State private var tabs: [TabStop]
    @State private var defaultTab: Double
    @State private var selected: Int?
    @State private var position: Double = 0
    @State private var alignment = 0
    @State private var leader = ""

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
                                if !tabs[i].leader.isEmpty { Text(tabs[i].leader).foregroundStyle(.secondary) }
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
                    LabeledContent("Leader") { LeaderField(leader: $leader) { leader = $0 } }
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

/// A tab leader: free text (InPage 4.1 keeps its first four characters), with a menu of InPage's list (none, dots,
/// dashes, underline). `commit` gets the kept text on Return or a menu pick.
struct LeaderField: View {
    @Binding var leader: String
    let commit: (String) -> Void

    var body: some View {
        HStack(spacing: 2) {
            TextField("", text: Binding(get: { leader }, set: { leader = TabLeader.kept($0) }))
                .labelsHidden().frame(width: 48)
                .onSubmit { commit(TabLeader.kept(leader)) }
            Menu {
                ForEach(TabLeader.offered, id: \.text) { l in
                    Button(LocalizedStringKey(l.name)) { leader = l.text; commit(l.text) }
                }
            } label: { Image(systemName: "chevron.up.chevron.down") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .fixedSize()
    }
}
