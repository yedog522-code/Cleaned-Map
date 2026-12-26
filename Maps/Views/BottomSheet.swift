import SwiftUI
import UIKit

struct BottomSheetContainer: View {
    @Bindable var session: MapSession
    let safeBottom: CGFloat
    @Environment(\.mapsUIStyle) private var uiStyle
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.34, dampingFraction: 0.86)))
    private var dragOffset: CGFloat = 0
    @State private var keyboardHeight: CGFloat = 0
    @State private var scrollAtTop = true
    @State private var keyboardDismissedForDrag = false

    var body: some View {
        GeometryReader { proxy in
            let availableHeight = max(proxy.size.height - keyboardHeight, 160)
            let heights = detentHeights(in: availableHeight)
            let collapsed = heights[.collapsed] ?? 118
            let large = heights[.large] ?? availableHeight * 0.92
            let current = heights[session.detent] ?? collapsed
            let height = min(max(current - dragOffset, collapsed), large)
            let bottom = uiStyle.isLiquidGlass ? safeBottom + MapsChrome.sheetInsets(for: uiStyle).bottom : 0
            let snappedInset = current + bottom + (uiStyle.isLiquidGlass ? 10 : 8)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                    .allowsHitTesting(false)
                sheetBody(height: height, heights: heights, collapsed: collapsed, large: large)
            }
            .padding(.bottom, keyboardHeight)
            // Track only the resting height. The gesture is local to the card.
            .onChange(of: snappedInset, initial: true) { _, inset in
                session.updateMapViewport(size: session.mapSize, topInset: session.mapTopInset, bottomInset: inset)
            }
            .onChange(of: session.panel) { _, _ in scrollAtTop = true }
        }
        .ignoresSafeArea(edges: uiStyle.isLiquidGlass ? [] : .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
            keyboardHeight = keyboardOverlap(from: notification)
            if keyboardHeight > 0, session.panel == .search || session.panel == .home {
                session.detent = .large
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardHeight = 0
        }
    }

    private func sheetBody(
        height: CGFloat,
        heights: [SheetDetent: CGFloat],
        collapsed: CGFloat,
        large: CGFloat
    ) -> some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(uiStyle.isLiquidGlass ? 0.45 : 0.35))
                .frame(width: uiStyle.isLiquidGlass ? 42 : 36, height: 5)
                .padding(.top, uiStyle.isLiquidGlass ? 10 : 8)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(sheetDragGesture(heights: heights, collapsed: collapsed, large: large, handleOnly: true))

            SheetContent(session: session, scrollAtTop: $scrollAtTop)
                .contentShape(Rectangle())
                .simultaneousGesture(sheetDragGesture(heights: heights, collapsed: collapsed, large: large, handleOnly: false))
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .mapsSheetBackground(style: uiStyle)
        .padding(MapsChrome.sheetInsets(for: uiStyle))
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: session.detent)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: uiStyle)
        .animation(.easeOut(duration: 0.22), value: keyboardHeight)
    }

    private func sheetDragGesture(
        heights: [SheetDetent: CGFloat],
        collapsed: CGFloat,
        large: CGFloat,
        handleOnly: Bool
    ) -> some Gesture {
        DragGesture(minimumDistance: handleOnly ? 2 : 10)
            .updating($dragOffset) { value, state, _ in
                guard handleOnly || shouldApplyDrag(value.translation) else { return }
                let current = heights[session.detent] ?? collapsed
                state = min(max(value.translation.height, current - large), current - collapsed)
            }
            .onChanged { value in
                guard !keyboardDismissedForDrag, keyboardHeight > 0,
                      handleOnly || shouldApplyDrag(value.translation) else { return }
                keyboardDismissedForDrag = true
                session.dismissKeyboard()
            }
            .onEnded { value in
                keyboardDismissedForDrag = false
                guard handleOnly || shouldApplyDrag(value.translation) else { return }
                let current = heights[session.detent] ?? collapsed
                let projected = current - value.predictedEndTranslation.height
                let next = nearestDetent(to: min(max(projected, collapsed), large), heights: heights)
                if next == .collapsed && (session.panel == .search || session.panel == .results) {
                    session.collapseHome()
                } else if next != session.detent {
                    session.detent = next
                }
            }
    }

    private func shouldApplyDrag(_ translation: CGSize) -> Bool {
        guard abs(translation.height) > abs(translation.width) else { return false }
        return session.detent != .large || (scrollAtTop && translation.height > 0)
    }

    private func detentHeights(in total: CGFloat) -> [SheetDetent: CGFloat] {
        let collapsed: CGFloat = uiStyle.isLiquidGlass ? 98 : 118
        return [
            .collapsed: collapsed,
            .medium: min(total * 0.48, 430),
            .large: total * (uiStyle.isLiquidGlass ? 0.90 : 0.92)
        ]
    }

    private func nearestDetent(to height: CGFloat, heights: [SheetDetent: CGFloat]) -> SheetDetent {
        let collapsed = heights[.collapsed] ?? 118
        let medium = heights[.medium] ?? collapsed
        let large = heights[.large] ?? medium
        let pairs: [(SheetDetent, CGFloat)] = [(.collapsed, collapsed), (.medium, medium), (.large, large)]
        return pairs.min(by: { abs($0.1 - height) < abs($1.1 - height) })?.0 ?? .collapsed
    }

    private func keyboardOverlap(from notification: Notification) -> CGFloat {
        guard
            let frame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        else { return 0 }
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        let bounds = window?.bounds ?? UIScreen.main.bounds
        let keyboard = window?.convert(frame, from: nil) ?? frame
        // Hidden or undocked keyboards sit at or below the bottom edge.
        guard keyboard.minY < bounds.maxY - 1 else { return 0 }
        return max(0, bounds.maxY - keyboard.minY)
    }
}

private struct SheetContent: View {
    let session: MapSession
    @Binding var scrollAtTop: Bool

    @ViewBuilder
    var body: some View {
        switch session.panel {
        case .home, .search, .results:
            SearchHomeView(session: session, scrollAtTop: $scrollAtTop)
        case .place:
            PlaceDetailView(session: session, scrollAtTop: $scrollAtTop)
        case .directions:
            DirectionsPanelView(session: session, scrollAtTop: $scrollAtTop)
        case .navigation:
            EmptyView()
        }
    }
}
