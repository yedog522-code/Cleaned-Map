import SwiftUI

struct SearchHomeView: View {
    @Bindable var session: MapSession
    @Binding var scrollAtTop: Bool
    @Environment(\.mapsUIStyle) private var uiStyle
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: searchFocused || session.detent != .collapsed ? 12 : 8) {
            searchBar
            if session.frequentAssignment != nil {
                FrequentAssignmentBanner(session: session)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if session.detent == .collapsed && session.panel == .home && !searchFocused && session.frequentAssignment == nil {
                EmptyView()
            } else if session.panel == .results {
                resultsBody
            } else if session.panel == .search || searchFocused || session.frequentAssignment != nil {
                searchBody
            } else {
                homeBody
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.84), value: searchFocused)
        .animation(.spring(response: 0.40, dampingFraction: 0.86), value: session.detent)
        .animation(.spring(response: 0.32, dampingFraction: 0.88), value: session.searchText.isEmpty)
        .onChange(of: searchFocused) { _, focused in
            if focused {
                session.openSearch()
            }
        }
        .onChange(of: session.panel) { _, panel in
            if panel == .results || panel == .place || panel == .directions {
                searchFocused = false
            }
        }
        .onChange(of: session.keyboardDismissToken) { _, _ in
            searchFocused = false
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(searchFocused ? MapsTheme.blue : .secondary)
                .scaleEffect(searchFocused ? 1.08 : 1)
            TextField(L10n.searchMaps, text: Binding(
                get: { session.searchText },
                set: { text in
                    // UIKit can write the displayed text back when editing ends.
                    guard session.panel == .search, text != session.searchText else { return }
                    session.updateSearchText(text)
                }
            ))
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .submitLabel(.search)
                .onSubmit {
                    searchFocused = false
                    session.submitSearch()
                }
            if !session.searchText.isEmpty {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        session.clearSearchText()
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .transition(.scale.combined(with: .opacity))
            }
            Button {
                session.showProfileSheet = true
            } label: {
                Image(systemName: "person.crop.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(MapsTheme.blue)
            }
            .accessibilityLabel(L10n.profileAndSettings)
        }
        .padding(.horizontal, searchFocused ? 14 : 12)
        .padding(.vertical, searchFocused || session.detent != .collapsed ? 12 : 11)
        .background {
            if !uiStyle.isLiquidGlass {
                RoundedRectangle(cornerRadius: searchFocused ? 16 : 12, style: .continuous)
                    .fill(Color(.secondarySystemFill))
            }
        }
        .modifier(SearchBarChrome(style: uiStyle, expanded: searchFocused || session.detent != .collapsed))
        .scaleEffect(searchFocused ? 1.015 : 1)
    }

    private var homeBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                FrequentPlacesSection(session: session)
                categoryRow
                if !session.library.favorites.isEmpty {
                    placeSection(title: L10n.favorites, places: session.library.favorites, symbol: "heart.fill")
                }
                if !session.library.recents.isEmpty {
                    HStack {
                        Text(L10n.recentSearches)
                            .font(.headline)
                        Spacer()
                        Button(L10n.clear) { session.library.clearRecents() }
                            .font(.subheadline)
                    }
                    ForEach(session.library.recents) { place in
                        PlaceRow(place: place, session: session) {
                            session.selectPlace(place)
                        }
                    }
                } else if session.library.favorites.isEmpty {
                    Text(L10n.searchHint)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
            .padding(.bottom, 12)
        }
        .mapsSheetScrollContainer(detent: session.detent, scrollAtTop: $scrollAtTop)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var categoryRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(PlaceCategory.all) { category in
                    Button {
                        searchFocused = false
                        session.searchCategory(category)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: category.symbolName)
                            Text(category.title)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background {
                            if uiStyle.isLiquidGlass {
                                Capsule().fill(Color.primary.opacity(0.07))
                            } else {
                                Capsule().fill(Color(.secondarySystemFill))
                            }
                        }
                        .overlay {
                            if uiStyle.isLiquidGlass {
                                Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollDisabled(false)
    }

    @ViewBuilder
    private var searchBody: some View {
        if session.suggestions.isEmpty && session.searchText.isEmpty {
            homeBody
        } else if session.suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(session.isCompleting ? L10n.searchingFor(session.searchText) : L10n.noSuggestions)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(L10n.searchFor(session.searchText)) {
                    session.submitSearch()
                }
                .font(.body.weight(.semibold))
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(session.suggestions) { suggestion in
                        Button {
                            session.chooseSuggestion(suggestion)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                suggestionIcon(suggestion)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(suggestion.title)
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    if !suggestion.subtitle.isEmpty {
                                        Text(suggestion.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                            }
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
            .mapsSheetScrollContainer(detent: session.detent, scrollAtTop: $scrollAtTop)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var resultsBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(session.isSearching ? L10n.searching : L10n.searchResults)
                    .font(.headline)
                Spacer()
                Button(L10n.done) { session.collapseHome() }
            }
            if session.isSearching {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            } else if let error = session.searchError {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(L10n.retry) { session.retrySearch() }
                    .font(.body.weight(.semibold))
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(session.searchResults) { place in
                            PlaceRow(place: place, session: session) {
                                session.selectPlace(place)
                            }
                            Divider()
                        }
                    }
                }
                .mapsSheetScrollContainer(detent: session.detent, scrollAtTop: $scrollAtTop)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func placeSection(title: String, places: [Place], symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(.headline)
            ForEach(places) { place in
                PlaceRow(place: place, session: session) {
                    session.selectPlace(place)
                }
            }
        }
    }
}

struct PlaceRow: View {
    let place: Place
    let session: MapSession
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                POIIconBadge(style: POIIconResolver.style(for: place))
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(place.address ?? place.category ?? L10n.placeFallback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if let distance = session.distanceText(for: place) {
                    Text(distance)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
    }
}

struct POIIconBadge: View {
    let style: POIIconStyle

    var body: some View {
        ZStack {
            Circle().fill(style.color.opacity(0.14))
            Image(systemName: style.symbolName)
                .foregroundStyle(style.color)
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }
}

private func suggestionIcon(_ suggestion: SearchSuggestion) -> some View {
    let style = POIIconResolver.style(for: suggestion)
    return ZStack {
        Circle().fill(style.color.opacity(0.14))
        Image(systemName: style.symbolName)
            .foregroundStyle(style.color)
            .font(.body.weight(.semibold))
    }
    .frame(width: 32, height: 32)
}

private struct SearchBarChrome: ViewModifier {
    var style: UIStyle
    var expanded: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if style.isLiquidGlass {
            content
                .mapsChromeBackground(
                    Capsule(),
                    style: style,
                    classicMaterial: .ultraThinMaterial,
                    interactive: true
                )
                .overlay {
                    Capsule()
                        .strokeBorder(Color.white.opacity(expanded ? 0.55 : 0.28), lineWidth: expanded ? 1.1 : 0.7)
                        .allowsHitTesting(false)
                }
        } else {
            content
        }
    }
}
