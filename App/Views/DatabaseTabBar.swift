import AppKit
import SwiftUI

/// Connected Chrome-style tab bar showing each registered/open KeePass database.
///
/// Styled like Google Chrome browser tabs:
/// - Active tab has the signature Chrome curved bottom fillets flaring outward to the baseline.
/// - The active tab is physically and visually connected to the content area below with an open bottom (no separator line).
/// - The tab bar baseline divider runs under inactive tabs and empty space, but is open under the active tab.
/// - Inactive tabs sit on the shelf with subtle vertical dividers, hover states, and smooth spring animations.
/// - Real-time unlock indicator (emerald open lock vs locked), unsaved changes dot, and close buttons on hover.
/// - Dedicated "+" button to quickly open another database and trailing switcher button.
struct DatabaseTabBar: View {
    @Environment(DatabaseManager.self) private var manager
    @Environment(VaultModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme

    var showsTrafficLightSpacing: Bool = true

    var body: some View {
        guard manager.hasMultiple else {
            return AnyView(EmptyView())
        }

        return AnyView(
            ZStack(alignment: .bottom) {
                // Shelf background
                shelfBackground
                    .frame(height: 36)

                // Baseline shelf divider (visible under inactive tabs and empty spaces)
                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.10))
                    .frame(height: 1)

                // Tabs strip sitting flush on the baseline
                HStack(spacing: 0) {
                    // Leading margin for macOS traffic lights (close/minimize/zoom)
                    if showsTrafficLightSpacing {
                        Spacer()
                            .frame(width: 78)
                    }

                    // Tabs shelf with overlapping flanges for authentic Chrome tab styling
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: -6) {
                            ForEach(Array(manager.databases.enumerated()), id: \.element.id) { index, info in
                                let isActive = manager.activeDatabaseID == info.id
                                let isUnlocked = model.isDatabaseUnlocked(info.id)
                                let hasUnsaved = model.hasUnsavedChanges(for: info.id)

                                DatabaseTab(
                                    info: info,
                                    isActive: isActive,
                                    isUnlocked: isUnlocked,
                                    hasUnsaved: hasUnsaved,
                                    onSwitch: {
                                        model.switchToDatabase(info.id)
                                    },
                                    onClose: {
                                        model.closeDatabase(info.id)
                                    }
                                )
                                .zIndex(isActive ? 10 : Double(index))

                                if shouldShowDivider(after: index) {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.12))
                                        .frame(width: 1, height: 16)
                                        .padding(.horizontal, 2)
                                        .padding(.bottom, 2)
                                }
                            }

                            // "+" button to open another database
                            Button {
                                model.chooseDatabase()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 26, height: 26)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(Color.primary.opacity(0.04))
                                    )
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Open another database… (⌘O)")
                            .padding(.leading, 8)
                            .padding(.bottom, 4)
                        }
                        .padding(.horizontal, 4)
                    }

                    Spacer(minLength: 8)

                    // Quick Database Switcher / Manager button on the trailing end
                    Button {
                        model.showingDatabaseSwitcher = true
                    } label: {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 26)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Manage databases… (⇧⌘O)")
                    .padding(.trailing, 12)
                    .padding(.bottom, 4)
                }
            }
            .frame(height: 36)
        )
    }

    private func shouldShowDivider(after index: Int) -> Bool {
        guard index < manager.databases.count - 1 else { return false }
        let currentActive = manager.activeDatabaseID == manager.databases[index].id
        let nextActive = manager.activeDatabaseID == manager.databases[index + 1].id
        return !currentActive && !nextActive
    }

    @ViewBuilder
    private var shelfBackground: some View {
        Color.clear
    }
}

/// A Chrome-style database tab with bottom outward fillets and connected baseline.
private struct DatabaseTab: View {
    let info: DatabaseInfo
    let isActive: Bool
    let isUnlocked: Bool
    let hasUnsaved: Bool
    let onSwitch: () -> Void
    let onClose: () -> Void

    @State private var isHovered = false
    @State private var isCloseHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            onSwitch()
        } label: {
            HStack(spacing: 6) {
                // Status icon: lock / lock.open with ambient emerald glow when unlocked
                Image(systemName: isUnlocked ? "lock.open.fill" : "lock.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .shadow(color: isUnlocked ? Color.green.opacity(colorScheme == .dark ? 0.35 : 0.2) : .clear, radius: 2)

                // Database name
                Text(info.name)
                    .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)

                // Unsaved changes indicator dot
                if hasUnsaved {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 6, height: 6)
                        .help("Unsaved changes")
                }

                // Close button: visible on hover or active
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(isCloseHovered ? Color.primary : Color.secondary.opacity(0.8))
                        .frame(width: 16, height: 16)
                        .background(
                            Circle()
                                .fill(isCloseHovered ? Color.primary.opacity(0.12) : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .opacity(isHovered ? 1.0 : (isActive ? 0.65 : 0.0))
                .help("Close “\(info.name)”")
                .onHover { isCloseHovered = $0 }
            }
            .padding(.horizontal, isActive ? 16 : 10)
            .frame(minWidth: isActive ? 150 : 130, idealWidth: isActive ? 190 : 170, maxWidth: 240)
            .frame(height: isActive ? 36 : 28)
            .background(tabBackground)
            .overlay(tabBorder)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, isActive ? 0 : 4)
        .help(tabHelp)
        .onHover { isHovered = $0 }
        .animation(.snappy(duration: 0.16), value: isHovered)
        .animation(.snappy(duration: 0.16), value: isActive)
    }

    private var iconColor: Color {
        if isUnlocked {
            return Color(red: 0.25, green: 0.78, blue: 0.45)
        }
        return isActive ? Color.primary.opacity(0.7) : Color.secondary.opacity(0.6)
    }

    @ViewBuilder
    private var tabBackground: some View {
        if isActive {
            ChromeTabShape(cornerRadius: 8, flangeWidth: 10)
                .fill(connectedTabFill)
        } else if isHovered {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var tabBorder: some View {
        if isActive {
            ChromeTabOutline(cornerRadius: 8, flangeWidth: 10)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.28 : 0.75),
                            Color.white.opacity(colorScheme == .dark ? 0.08 : 0.20)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        }
    }

    private var connectedTabFill: Color {
        if colorScheme == .dark {
            return Color(red: 0.13, green: 0.16, blue: 0.16)
        } else {
            return Color(red: 0.94, green: 0.95, blue: 0.94)
        }
    }

    private var tabHelp: String {
        if isActive {
            return "\(info.name) (Active vault — \(isUnlocked ? "unlocked" : "locked"))"
        }
        return "Switch to “\(info.name)” (\(isUnlocked ? "unlocked" : "locked"))"
    }
}

/// The signature Chrome tab shape with outward-curving bottom fillets (flanges).
struct ChromeTabShape: Shape {
    var cornerRadius: CGFloat = 8
    var flangeWidth: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = cornerRadius
        let f = flangeWidth

        // Start at bottom-left corner of the flange (on baseline)
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))

        // 1. Bottom-left concave fillet (curves up from baseline into tab side)
        path.addCurve(
            to: CGPoint(x: rect.minX + f, y: rect.maxY - f),
            control1: CGPoint(x: rect.minX + f * 0.55, y: rect.maxY),
            control2: CGPoint(x: rect.minX + f, y: rect.maxY - f * 0.45)
        )

        // 2. Left vertical edge
        path.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + r))

        // 3. Top-left convex corner
        path.addCurve(
            to: CGPoint(x: rect.minX + f + r, y: rect.minY),
            control1: CGPoint(x: rect.minX + f, y: rect.minY + r * 0.45),
            control2: CGPoint(x: rect.minX + f + r * 0.45, y: rect.minY)
        )

        // 4. Top horizontal edge
        path.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.minY))

        // 5. Top-right convex corner
        path.addCurve(
            to: CGPoint(x: rect.maxX - f, y: rect.minY + r),
            control1: CGPoint(x: rect.maxX - f - r * 0.45, y: rect.minY),
            control2: CGPoint(x: rect.maxX - f, y: rect.minY + r * 0.45)
        )

        // 6. Right vertical edge
        path.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))

        // 7. Bottom-right concave fillet (curves down to baseline)
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control1: CGPoint(x: rect.maxX - f, y: rect.maxY - f * 0.45),
            control2: CGPoint(x: rect.maxX - f * 0.55, y: rect.maxY)
        )

        // 8. Close across bottom for fill
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()

        return path
    }
}

/// Outline stroke for Chrome tab that leaves the bottom OPEN so it flows into the container below.
struct ChromeTabOutline: Shape {
    var cornerRadius: CGFloat = 8
    var flangeWidth: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = cornerRadius
        let f = flangeWidth

        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))

        // 1. Bottom-left concave fillet
        path.addCurve(
            to: CGPoint(x: rect.minX + f, y: rect.maxY - f),
            control1: CGPoint(x: rect.minX + f * 0.55, y: rect.maxY),
            control2: CGPoint(x: rect.minX + f, y: rect.maxY - f * 0.45)
        )

        // 2. Left vertical edge
        path.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + r))

        // 3. Top-left convex corner
        path.addCurve(
            to: CGPoint(x: rect.minX + f + r, y: rect.minY),
            control1: CGPoint(x: rect.minX + f, y: rect.minY + r * 0.45),
            control2: CGPoint(x: rect.minX + f + r * 0.45, y: rect.minY)
        )

        // 4. Top horizontal edge
        path.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.minY))

        // 5. Top-right convex corner
        path.addCurve(
            to: CGPoint(x: rect.maxX - f, y: rect.minY + r),
            control1: CGPoint(x: rect.maxX - f - r * 0.45, y: rect.minY),
            control2: CGPoint(x: rect.maxX - f, y: rect.minY + r * 0.45)
        )

        // 6. Right vertical edge
        path.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))

        // 7. Bottom-right concave fillet
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control1: CGPoint(x: rect.maxX - f, y: rect.maxY - f * 0.45),
            control2: CGPoint(x: rect.maxX - f * 0.55, y: rect.maxY)
        )

        // The bottom is left open so it merges into the surface below!
        return path
    }
}
