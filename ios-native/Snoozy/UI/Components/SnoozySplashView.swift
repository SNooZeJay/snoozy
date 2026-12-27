import SwiftUI

/// First screen the app paints after the system launch card. One mark, one
/// bloom, one pass of light across it. It exists to cover the first library
/// scan, so it never waits longer than the scan plus a short floor.
public struct SnoozySplashView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var hasAppeared = false
    @State private var sweepOffset: CGFloat = -1.4

    private let markSize: CGFloat = 96

    private var theme: SnoozyThemeColors {
        SnoozyThemeColors.resolve(
            isDark: colorScheme == .dark,
            seed: .emerald,
            artworkPalette: .emeraldDefault
        )
    }

    public init() {}

    public var body: some View {
        ZStack {
            theme.background.ignoresSafeArea()
            bloom

            VStack(spacing: 22) {
                mark
                wordmark
            }
            .opacity(hasAppeared ? 1 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Snoozy")
        .onAppear(perform: animateIn)
    }

    private var bloom: some View {
        RadialGradient(
            stops: [
                .init(color: theme.accent.opacity(colorScheme == .dark ? 0.26 : 0.16), location: 0.0),
                .init(color: theme.accent.opacity(0.06), location: 0.55),
                .init(color: .clear, location: 1.0)
            ],
            center: .init(x: 0.5, y: 0.42),
            startRadius: 0,
            endRadius: 340
        )
        .ignoresSafeArea()
        .scaleEffect(hasAppeared || reduceMotion ? 1 : 0.9)
    }

    private var mark: some View {
        Image("SnoozyBrandLogo")
            .resizable()
            .scaledToFit()
            .frame(width: markSize, height: markSize)
            .clipShape(RoundedRectangle(cornerRadius: markSize * 0.235, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: markSize * 0.235, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.30), .white.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            }
            .overlay { sheen }
            .shadow(color: theme.accent.opacity(0.34), radius: 26, y: 12)
            .scaleEffect(hasAppeared || reduceMotion ? 1 : 0.94)
            .offset(y: hasAppeared || reduceMotion ? 0 : 10)
    }

    private var sheen: some View {
        LinearGradient(
            colors: [.clear, .white.opacity(0.34), .clear],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(width: markSize * 0.5, height: markSize * 2)
        .rotationEffect(.degrees(18))
        .offset(x: sweepOffset * markSize)
        .blendMode(.plusLighter)
        .mask {
            Image("SnoozyBrandLogo")
                .resizable()
                .scaledToFit()
                .frame(width: markSize, height: markSize)
                .clipShape(RoundedRectangle(cornerRadius: markSize * 0.235, style: .continuous))
        }
        .allowsHitTesting(false)
    }

    private var wordmark: some View {
        Text("Snoozy")
            .font(SnoozyTypography.title(26))
            .tracking(1.6)
            .foregroundStyle(theme.ink.opacity(0.92))
    }

    private func animateIn() {
        guard !hasAppeared else { return }
        if reduceMotion {
            hasAppeared = true
            return
        }
        withAnimation(.easeOut(duration: 0.55)) {
            hasAppeared = true
        }
        withAnimation(.easeInOut(duration: 1.05).delay(0.2)) {
            sweepOffset = 1.4
        }
    }
}
