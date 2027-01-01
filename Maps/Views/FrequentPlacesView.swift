import SwiftUI

struct FrequentPlacesSection: View {
    @Bindable var session: MapSession
    @Environment(\.mapsUIStyle) private var uiStyle
    @State private var editor: FrequentEditorState?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L10n.frequentPlaces, systemImage: "star.fill")
                    .font(.headline)
                Spacer()
                Button(L10n.add) {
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
                subtitle: place?.name ?? L10n.tapToSet,
                symbol: slot.symbolName,
                filled: place != nil
            )
        }
        .buttonStyle(.plain)
        .contextMenu {
            if place != nil {
                Button(L10n.change) {
                    editor = FrequentEditorState(target: .slot(slot), title: slot.title)
                }
                Button(L10n.remove, role: .destructive) {
                    session.library.clearSlot(slot)
                }
            } else {
                Button(L10n.setSlot(slot.title)) {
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
            Button(L10n.change) {
                editor = FrequentEditorState(target: .custom(item.id), title: item.title)
            }
            Button(L10n.remove, role: .destructive) {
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
                    TextField(L10n.nameExampleGym, text: $customTitle)
                } else if case .custom = state.target {
                    TextField(L10n.name, text: $customTitle)
                }

                Section {
                    Button {
                        startAssignment()
                        dismiss()
                    } label: {
                        Label(L10n.searchPlace, systemImage: "magnifyingglass")
                    }
                    Button {
                        startAssignment()
                        session.assignFrequentUsingCurrentLocation()
                        dismiss()
                    } label: {
                        Label(L10n.useCurrentLocation, systemImage: "location.fill")
                    }
                    .disabled(session.locationService.isDenied)
                    Button {
                        startAssignment()
                        session.assignFrequentUsingMapCenter()
                        dismiss()
                    } label: {
                        Label(L10n.useMapCenter, systemImage: "plus.viewfinder")
                    }
                } footer: {
                    Text(L10n.frequentPlacesFooter)
                }

                if canRemove {
                    Section {
                        Button(L10n.removeThisFrequentPlace, role: .destructive) {
                            remove()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(editorTitle)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.done) { dismiss() }
                }
            }
            .onAppear {
                customTitle = state.title
            }
        }
    }

    private var editorTitle: String {
        switch state.target {
        case .slot(let slot): return L10n.setSlot(slot.title)
        case .customNew: return L10n.addFrequentPlace
        case .custom: return L10n.changeFrequentPlace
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
                    Text(L10n.settingAssignment(assignment.title))
                        .font(.subheadline.weight(.semibold))
                    Text(L10n.assignmentHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.cancel) {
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
