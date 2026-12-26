import SwiftUI

struct FrequentPlacesSection: View {
    @Bindable var session: MapSession
    @Environment(\.mapsUIStyle) private var uiStyle
    @State private var editor: FrequentEditorState?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("常用地点", systemImage: "star.fill")
                    .font(.headline)
                Spacer()
                Button("添加") {
                    editor = FrequentEditorState(target: .customNew, title: "")
                }
                .font(.subheadline.weight(.semibold))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(FrequentSlotKind.allCases) { slot in
                        slotCard(slot)
                    }
                    ForEach(session.library.customFrequentPlaces) { item in
                        customCard(item)
                    }
                }
            }
            .scrollDisabled(false)
        }
        .sheet(item: $editor) { state in
            FrequentPlaceEditor(session: session, state: state)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .environment(\.mapsUIStyle, uiStyle)
        }
    }

    private func slotCard(_ slot: FrequentSlotKind) -> some View {
        let place = session.library.place(for: slot)
        return Button {
            if let place {
                session.openFrequentPlace(place)
            } else {
                editor = FrequentEditorState(target: .slot(slot), title: slot.title)
            }
        } label: {
            frequentCard(
                title: slot.title,
                subtitle: place?.name ?? "点击设置",
                symbol: slot.symbolName,
                filled: place != nil
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if place != nil {
                Button("更改") {
                    editor = FrequentEditorState(target: .slot(slot), title: slot.title)
                }
                Button("移除", role: .destructive) {
                    session.library.clearSlot(slot)
                }
            } else {
                Button("设置\(slot.title)") {
                    editor = FrequentEditorState(target: .slot(slot), title: slot.title)
                }
            }
        }
    }

    private func customCard(_ item: FrequentPlace) -> some View {
        Button {
            session.openFrequentPlace(item.place)
        } label: {
            frequentCard(
                title: item.title,
                subtitle: item.place.name,
                symbol: POIIconResolver.style(for: item.place).symbolName,
                filled: true
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("更改") {
                editor = FrequentEditorState(target: .custom(item.id), title: item.title)
            }
            Button("移除", role: .destructive) {
                session.library.removeCustomFrequent(id: item.id)
            }
        }
    }

    private func frequentCard(title: String, subtitle: String, symbol: String, filled: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(filled ? MapsTheme.blue : .secondary)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(12)
        .frame(width: 118, alignment: .leading)
        .background {
            if uiStyle.isLiquidGlass {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemFill))
            }
        }
        .overlay {
            if uiStyle.isLiquidGlass {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
            }
        }
    }
}

struct FrequentEditorState: Identifiable {
    var id: String { target.id }
    var target: FrequentAssignmentTarget
    var title: String
}

struct FrequentPlaceEditor: View {
    @Bindable var session: MapSession
    var state: FrequentEditorState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.mapsUIStyle) private var uiStyle
    @State private var customTitle: String = ""

    var body: some View {
        NavigationStack {
            List {
                if case .customNew = state.target {
                    TextField("名称，例如健身房", text: $customTitle)
                } else if case .custom = state.target {
                    TextField("名称", text: $customTitle)
                }

                Section {
                    Button {
                        startAssignment()
                        dismiss()
                    } label: {
                        Label("搜索地点", systemImage: "magnifyingglass")
                    }
                    Button {
                        startAssignment()
                        session.assignFrequentUsingCurrentLocation()
                        dismiss()
                    } label: {
                        Label("使用当前位置", systemImage: "location.fill")
                    }
                    .disabled(session.locationService.isDenied)
                    Button {
                        startAssignment()
                        session.assignFrequentUsingMapCenter()
                        dismiss()
                    } label: {
                        Label("使用地图中心", systemImage: "plus.viewfinder")
                    }
                } footer: {
                    Text("设置后可在首页常用地点中一键打开。长按已保存的地点可以更改或移除。")
                }

                if canRemove {
                    Section {
                        Button("移除这个常用地点", role: .destructive) {
                            remove()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(editorTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                customTitle = state.title
            }
        }
    }

    private var editorTitle: String {
        switch state.target {
        case .slot(let slot): return "设置\(slot.title)"
        case .customNew: return "添加常用地点"
        case .custom: return "更改常用地点"
        }
    }

    private var canRemove: Bool {
        switch state.target {
        case .slot(let slot): return session.library.place(for: slot) != nil
        case .custom: return true
        case .customNew: return false
        }
    }

    private func startAssignment() {
        session.pendingCustomFrequentTitle = customTitle
        session.beginFrequentAssignment(state.target)
    }

    private func remove() {
        switch state.target {
        case .slot(let slot):
            session.library.clearSlot(slot)
        case .custom(let id):
            session.library.removeCustomFrequent(id: id)
        case .customNew:
            break
        }
    }
}

struct FrequentAssignmentBanner: View {
    @Bindable var session: MapSession
    @Environment(\.mapsUIStyle) private var uiStyle

    var body: some View {
        if let assignment = session.frequentAssignment {
            HStack(spacing: 10) {
                Image(systemName: "star.fill")
                    .foregroundStyle(MapsTheme.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("正在设置\(assignment.title)")
                        .font(.subheadline.weight(.semibold))
                    Text("搜索并选择一个地点，或使用当前位置 / 地图中心。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") {
                    session.cancelFrequentAssignment()
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(12)
            .background {
                if uiStyle.isLiquidGlass {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color(.secondarySystemFill))
                }
            }
        }
    }
}
