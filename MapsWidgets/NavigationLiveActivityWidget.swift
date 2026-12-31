import ActivityKit
import SwiftUI
import WidgetKit

struct NavigationLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NavigationActivityAttributes.self) { context in
            NavigationLiveActivityLockScreenView(context: context)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    maneuverIcon(context.state.maneuverSymbolName, size: 28)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(NavigationLiveActivityFormatting.remainingTime(context.state.remainingTimeSeconds))
                            .font(.headline)
                        Text(context.state.etaText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.maneuverInstruction)
                            .font(.headline)
                            .lineLimit(2)
                        Text(NavigationLiveActivityFormatting.compactDistance(context.state.distanceToManeuverMeters))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                maneuverIcon(context.state.maneuverSymbolName, size: 16)
            } compactTrailing: {
                Text(NavigationLiveActivityFormatting.compactDistance(context.state.distanceToManeuverMeters))
                    .font(.caption.weight(.semibold))
                    .minimumScaleFactor(0.7)
            } minimal: {
                maneuverIcon(context.state.maneuverSymbolName, size: 14)
            }
        }
    }

    private func maneuverIcon(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Color(red: 0.00, green: 0.48, blue: 1.00))
    }
}

private struct NavigationLiveActivityLockScreenView: View {
    let context: ActivityViewContext<NavigationActivityAttributes>

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: context.state.maneuverSymbolName)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Circle().fill(Color(red: 0.00, green: 0.48, blue: 1.00)))

            VStack(alignment: .leading, spacing: 4) {
                Text(context.state.maneuverInstruction)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(NavigationLiveActivityFormatting.compactDistance(context.state.distanceToManeuverMeters))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.86))
                Text(L10n.headingTo(context.attributes.destinationName))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 4) {
                Text(NavigationLiveActivityFormatting.remainingTime(context.state.remainingTimeSeconds))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(NavigationLiveActivityFormatting.compactDistance(context.state.remainingDistanceMeters))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.86))
                Text(context.state.etaText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(16)
        .activityBackgroundTint(Color.black.opacity(0.92))
        .activitySystemActionForegroundColor(.white)
    }
}
