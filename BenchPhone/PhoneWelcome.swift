import BenchKit
import SwiftUI

/// First launch: what Bench for iPhone (or iPad) is, what it does, then
/// pairing. Swipe or tap Continue between pages.
///
/// It looks like the website, and like the Mac's welcome: one of the site's
/// night scenes behind each page (the Sunset, the forest, then the lake),
/// its display face and its cream button (`Brand`, `NightScene`). Nothing
/// here follows the theme. The artwork is always night, so every color on
/// it is a light one of the site's own.
struct PhoneWelcome<Pair: View>: View {
    @ViewBuilder let pair: Pair
    @State private var page = Self.firstPage
    /// Titles are set larger where there's an iPad's room for them.
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var isRoomy: Bool { sizeClass == .regular }

    /// The artwork behind each page: the walk the website takes as you scroll.
    private var scene: NightScene.Art {
        switch page {
        case 0: .sunset
        case 1: .forest
        default: .lake
        }
    }

    var body: some View {
        ZStack {
            Brand.night.ignoresSafeArea()
            ZStack {
                NightScene(art: scene)
                    .id(scene)
                    .transition(.opacity)
                // The forest and the lake are bright in places, so the
                // words over them get a veil of the night sky, as the
                // site's do.
                Brand.night.opacity(page == 0 ? 0 : 0.45)
            }
            .ignoresSafeArea()
            .animation(.smooth(duration: 0.7), value: page)
            .allowsHitTesting(false)
            // On an iPhone Duo the bar down one side insets the pages, which
            // would sit off-center under the glow. Where there's room, the
            // other side gets the same inset, so they're centered on the screen.
            GeometryReader { proxy in
                let insets = proxy.safeAreaInsets
                let balance = Self.balance(leading: insets.leading, trailing: insets.trailing, width: proxy.size.width)
                ZStack {
                    TabView(selection: $page) {
                        hero.tag(0)
                        highlights.tag(1)
                        pair.tag(2)
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    VStack {
                        Spacer()
                        if page < 2 {
                            footer.transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.leading, balance.leading)
                .padding(.trailing, balance.trailing)
            }
        }
        .foregroundStyle(Brand.ink)
    }

    /// What to add to each side so both are inset alike, given the safe
    /// area's insets and the width between them. Nothing when evening them
    /// out would leave the pages narrower than their column: a closed
    /// iPhone Duo has no room to spare.
    static func balance(leading: CGFloat, trailing: CGFloat, width: CGFloat) -> (leading: CGFloat, trailing: CGFloat) {
        let difference = abs(leading - trailing)
        guard difference > 0, width - difference >= welcomeColumnWidth else { return (0, 0) }
        return leading < trailing ? (difference, 0) : (0, difference)
    }

    /// BENCH_WELCOME_PAGE=<n> opens on a later page, for screenshots.
    private static var firstPage: Int {
        #if DEBUG
        if let n = ProcessInfo.processInfo.environment["BENCH_WELCOME_PAGE"].flatMap(Int.init) { return n }
        #endif
        return 0
    }

    private var footer: some View {
        VStack(spacing: 18) {
            HStack(spacing: 6) {
                ForEach(0..<3) { index in
                    Capsule()
                        .fill(index == page ? Brand.ink : Brand.ink.opacity(0.3))
                        .frame(width: index == page ? 22 : 7, height: 7)
                }
            }
            .animation(.snappy(duration: 0.3), value: page)
            Button {
                withAnimation(.smooth(duration: 0.4)) { page += 1 }
            } label: {
                Text(page == 0 ? "Get Started" : "Continue")
            }
            .buttonStyle(.brand)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: welcomeColumnWidth)
    }

    /// Room at the foot of a page for the dots and the button over it.
    private let footerHeight: CGFloat = 110

    private var hero: some View {
        WelcomePage {
            VStack(spacing: 0) {
                Spacer()
                BenchMark(size: 112)
                    .shadow(color: .black.opacity(0.45), radius: 26, y: 14)
                Text("Workbench for \(Device.name)")
                    .brandDisplay(size: isRoomy ? 52 : 38, relativeTo: .largeTitle)
                    .multilineTextAlignment(.center)
                    // Kept off the edges of a narrow screen, on one line
                    // if a slightly smaller size is all that takes.
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
                Text("Your coding agents, in your pocket. Keep things moving while they work on your Mac.")
                    .font(.body)
                    .foregroundStyle(Brand.inkSoft)
                    .multilineTextAlignment(.center)
                    .shadow(color: Brand.textShadow, radius: 5, y: 1)
                    .padding(.horizontal, 36)
                    .padding(.top, 12)
                Spacer(minLength: footerHeight / 2)
                Spacer(minLength: footerHeight / 2)
            }
        }
    }

    private var highlights: some View {
        WelcomePage {
            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text("Everything your agent is doing")
                    .brandDisplay(size: isRoomy ? 38 : 31, relativeTo: .title1)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 28)
                VStack(alignment: .leading, spacing: 24) {
                    Highlight(symbol: "bubble.left.and.text.bubble.right.fill", tint: Brand.moon,
                              title: "Every session as a chat",
                              detail: "Read along, see edits and commands, and send your next message.")
                    Highlight(symbol: "hand.raised.fill", tint: Brand.ember,
                              title: "Answer when it asks",
                              detail: "Pick an option, allow a command, or stop the agent mid-step.")
                    Highlight(symbol: "bell.badge.fill", tint: Brand.sky,
                              title: "Know when it needs you",
                              detail: "Get a notification and a Live Activity when your agent finishes or has a question.")
                    Highlight(symbol: "arrow.triangle.branch", tint: Brand.mint,
                              title: "Review and hand off",
                              detail: "Browse the diffs, or start an agent on its own branch.")
                }
                Spacer(minLength: footerHeight / 2)
                Spacer(minLength: footerHeight / 2)
            }
            .padding(.horizontal, 30)
        }
    }

    private struct Highlight: View {
        let symbol: String
        let tint: Color
        let title: String
        let detail: String

        var body: some View {
            HStack(alignment: .top, spacing: 16) {
                Image(benchSymbol: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: PhoneTheme.Radius.control, style: .continuous).fill(Brand.glass))
                    .overlay(RoundedRectangle(cornerRadius: PhoneTheme.Radius.control, style: .continuous).strokeBorder(Brand.glassEdge))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Brand.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .shadow(color: Brand.textShadow, radius: 5, y: 1)
            }
        }
    }
}

extension View {
    /// The site's display face, tightly set, at a size that grows with the
    /// text size chosen in Settings as `style` would.
    func brandDisplay(size: CGFloat, relativeTo style: UIFont.TextStyle) -> some View {
        modifier(BrandDisplay(size: size, style: style))
    }
}

private struct BrandDisplay: ViewModifier {
    let size: CGFloat
    let style: UIFont.TextStyle
    /// Read so the title is set again when the text size changes.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        let scaled = UIFontMetrics(forTextStyle: style).scaledValue(for: size)
        content
            .font(Brand.displayFont(size: scaled))
            .tracking(Brand.tracking(size: scaled))
    }
}

/// The welcome's main button: the website's, cream on the night sky with
/// the horizon's glow under it.
struct BrandButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Brand.onButton)
            .tint(Brand.onButton)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Capsule().fill(Brand.button).shadow(color: Brand.ember.opacity(isEnabled ? 0.45 : 0), radius: 16, y: 6))
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.5)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == BrandButtonStyle {
    static var brand: BrandButtonStyle { BrandButtonStyle() }
}

/// As wide as the welcome gets on an iPad, like a project's start page.
private let welcomeColumnWidth: CGFloat = 520

/// One page of the welcome, or pairing: a column that stays a comfortable
/// width on an iPad, and scrolls when large text or a small screen leaves
/// it too tall to fit. When it fits, it fills the page, so spacers inside
/// place things as they would without the scroll view.
struct WelcomePage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(maxWidth: welcomeColumnWidth)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

/// The app's icon as it is on the Home Screen, whichever one is chosen.
/// It's the real icon's picture, not a drawing of it, so it never picks
/// up the theme's colors.
struct BenchMark: View {
    var size: CGFloat = 80

    var body: some View {
        Group {
            if let url = AppIconChoice(alternateIconName: UIApplication.shared.alternateIconName).previewURL,
               let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .fill(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
