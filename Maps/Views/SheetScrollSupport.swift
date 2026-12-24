import SwiftUI

extension View {
    /// Fires only when the scroll view crosses the top threshold, not on every pixel.
    func mapsSheetScrollContainer(detent: SheetDetent, scrollAtTop: Binding<Bool>) -> some View {
        scrollDisabled(detent != .large)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top <= 1
            } action: { _, isAtTop in
                if scrollAtTop.wrappedValue != isAtTop {
                    scrollAtTop.wrappedValue = isAtTop
                }
            }
    }
}
