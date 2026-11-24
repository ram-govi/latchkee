import SwiftUI

/// Shared Liquid Glass surfaces, atmospheric backdrop, and macOS controls.
///
/// Follows Apple's two-layer model:
/// 1. Ambient content backdrop + frosted content cards.
/// 2. Floating functional layer (sidebar, top command/search bar, unlock panel)
///    using native `glassEffect` on macOS 26+ with material & Reduce Transparency fallbacks.
struct AmbientVaultBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
        } else {
            ZStack {
                baseColor
                // Atmospheric light diffusion for Liquid Glass to refract.
                RadialGradient(
                    colors: [
                        primaryGlow.opacity(colorScheme == .dark ? 0.48 : 0.36),
                        .clear
                    ],
                    center: .topLeading,
                    startRadius: 30,
                    endRadius: 760
                )
                RadialGradient(
                    colors: [
                        secondaryGlow.opacity(colorScheme == .dark ? 0.40 : 0.30),
                        .clear
                    ],
                    center: .bottomTrailing,
                    startRadius: 20,
                    endRadius: 720
                )
                RadialGradient(
                    colors: [
                        tertiaryGlow.opacity(colorScheme == .dark ? 0.28 : 0.22),
                        .clear
                    ],
                    center: UnitPoint(x: 0.78, y: 0.18),
                    startRadius: 10,
                    endRadius: 560
                )
                RadialGradient(
                    colors: [
                        Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12),
                        .clear
                    ],
                    center: UnitPoint(x: 0.25, y: 0.85),
                    startRadius: 10,
                    endRadius: 520
                )
            }
            .ignoresSafeArea()
        }
    }

    private var baseColor: Color {
        colorScheme == .dark
            ? Color(red: 0.06, green: 0.09, blue: 0.12)
            : Color(red: 0.90, green: 0.93, blue: 0.96)
    }

    private var primaryGlow: Color {
        colorScheme == .dark
            ? Color(red: 0.08, green: 0.42, blue: 0.38)
            : Color(red: 0.46, green: 0.80, blue: 0.76)
    }

    private var secondaryGlow: Color {
        colorScheme == .dark
            ? Color(red: 0.24, green: 0.22, blue: 0.52)
            : Color(red: 0.68, green: 0.72, blue: 0.94)
    }

    private var tertiaryGlow: Color {
        colorScheme == .dark
            ? Color(red: 0.44, green: 0.28, blue: 0.14)
            : Color(red: 0.96, green: 0.80, blue: 0.62)
    }
}

extension View {
    /// Floating functional-layer surface: native Liquid Glass on macOS 26+,
    /// regular material on macOS 14–25, and opaque fallback for Reduce Transparency.
    func floatingGlassPanel(cornerRadius: CGFloat = 22) -> some View {
        modifier(FloatingGlassPanelModifier(cornerRadius: cornerRadius))
    }

    /// Main rounded content canvas that houses lists and inspectors.
    func frostedContentCanvas(cornerRadius: CGFloat = 22) -> some View {
        modifier(FrostedContentCanvasModifier(cornerRadius: cornerRadius))
    }

    /// Inner frosted card for grouped entry details and status panels.
    func glassCard(cornerRadius: CGFloat = 16) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }

    /// Prominent Liquid Glass button style on macOS 26+, borderedProminent earlier.
    @ViewBuilder
    func prominentGlassButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
    }

    /// Secondary Liquid Glass button style on macOS 26+, bordered earlier.
    @ViewBuilder
    func secondaryGlassButton() -> some View {
        if #available(macOS 26, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }
}

private struct FloatingGlassPanelModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            content
                .background(Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: contrast == .increased ? 1.5 : 1))
                .clipShape(shape)
        } else {
            glassBase(content: content, shape: shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.22 : 0.65),
                                Color.white.opacity(colorScheme == .dark ? 0.06 : 0.20)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: contrast == .increased ? 1.5 : 1
                    )
                }
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.08), radius: 18, y: 8)
        }
    }

    @ViewBuilder
    private func glassBase(content: Content, shape: RoundedRectangle) -> some View {
        if #available(macOS 26, *) {
            content
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .clipShape(shape)
        }
    }
}

private struct FrostedContentCanvasModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .windowBackgroundColor))
                } else {
                    shape.fill(.thinMaterial)
                        .overlay(
                            shape.fill(
                                colorScheme == .dark
                                    ? Color.white.opacity(0.03)
                                    : Color.white.opacity(0.45)
                            )
                        )
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.18 : 0.70),
                            Color.white.opacity(colorScheme == .dark ? 0.05 : 0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: contrast == .increased ? 1.5 : 1
                )
            }
            .clipShape(shape)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.22 : 0.06), radius: 16, y: 6)
    }
}

private struct GlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                if reduceTransparency {
                    shape.fill(Color(nsColor: .controlBackgroundColor))
                } else {
                    shape.fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.055)
                            : Color.white.opacity(0.58)
                    )
                }
            }
            .overlay {
                shape.strokeBorder(
                    Color.primary.opacity(contrast == .increased ? 0.24 : (colorScheme == .dark ? 0.10 : 0.08)),
                    lineWidth: 1
                )
            }
            .clipShape(shape)
    }
}

/// Circular glass action button for the floating top bar (32×32 pt hit target).
struct GlassToolbarIconButton: View {
    let systemImage: String
    let label: String
    var isEmphasized: Bool = false
    var badgeDot: Bool = false
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 32, height: 32)
                    .foregroundStyle(isEmphasized ? .white : .primary)
                    .background {
                        if isEmphasized {
                            Circle().fill(Color.accentColor)
                        } else {
                            Circle()
                                .fill(
                                    isHovered
                                        ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09)
                                        : Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.05)
                                )
                        }
                    }
                    .overlay {
                        Circle()
                            .strokeBorder(
                                Color.white.opacity(colorScheme == .dark ? 0.16 : 0.55),
                                lineWidth: 1
                            )
                    }

                if badgeDot {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 7, height: 7)
                        .offset(x: -1, y: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Compact keyboard shortcut keycap inside search bars or hints.
struct GlassKeycap: View {
    let text: String
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            )
    }
}
