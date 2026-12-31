import SwiftUI

struct PlaceDetailView: View {
    @Bindable var session: MapSession
    @Binding var scrollAtTop: Bool
    @Environment(\.mapsUIStyle) private var uiStyle

    var body: some View {
        if let place = session.selectedPlace {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(place.name)
                                .font(.title2.weight(.bold))
                            if let category = place.category, !category.isEmpty {
                                Text(category)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            session.collapseHome()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title2)
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let address = place.address, !address.isEmpty {
                        Label(address, systemImage: "mappin.and.ellipse")
                            .font(.subheadline)
                    }

                    if let distance = session.distanceText(for: place) {
                        Label(distance, systemImage: "location")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        session.startDirections(to: place)
                    } label: {
                        Label(L10n.directions, systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(MapsTheme.blue)

                    HStack(spacing: 10) {
                        actionButton(
                            title: session.library.isFavorite(place) ? L10n.saved : L10n.save,
                            symbol: session.library.isFavorite(place) ? "heart.fill" : "heart"
                        ) {
                            session.toggleFavorite(place)
                        }

                        ShareLink(item: place.shareText) {
                            actionLabel(title: L10n.share, symbol: "square.and.arrow.up")
                        }

                        if let phone = place.phone, let url = URL(string: "tel://\(phone.filter { $0.isNumber || $0 == "+" })") {
                            Link(destination: url) {
                                actionLabel(title: L10n.call, symbol: "phone.fill")
                            }
                        }

                        if let website = place.website, let url = URL(string: website) {
                            Link(destination: url) {
                                actionLabel(title: L10n.website, symbol: "safari")
                            }
                        }
                    }

                    if let phone = place.phone, !phone.isEmpty {
                        Label(phone, systemImage: "phone")
                            .font(.subheadline)
                    }
                    if let website = place.website, !website.isEmpty {
                        Label(website, systemImage: "link")
                            .font(.subheadline)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .mapsSheetScrollContainer(detent: session.detent, scrollAtTop: $scrollAtTop)
        } else {
            VStack(spacing: 12) {
                Text(L10n.noPlaceSelected)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(L10n.back) { session.collapseHome() }
            }
            .frame(maxWidth: .infinity, minHeight: 80)
        }
    }

    private func actionButton(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            actionLabel(title: title, symbol: symbol)
        }
        .buttonStyle(.plain)
    }

    private func actionLabel(title: String, symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.headline)
            Text(title)
                .font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background {
            if uiStyle.isLiquidGlass {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemFill))
            }
        }
        .overlay {
            if uiStyle.isLiquidGlass {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7)
            }
        }
        .foregroundStyle(.primary)
    }
}
