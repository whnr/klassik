import SwiftUI

/// The picture, the name and the description line. Without a picture the page shows the name on the plain ground.
/// `kind` prefixes the accessibility identifiers. Every picture shows.
struct PersonHero: View {
    /// The ground of a named picture before it loads. It is opaque, because the heading keeps the page room's
    /// colours there and the unselected fermata needs its contrast floor on it.
    static let placeholder = Palette.backgroundElevated

    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @AppStorage(Setting.timelineSide.rawValue) private var side = TimelineSide.standard
    let name: String
    let facts: PersonFacts?
    let line: String?
    let kind: Person.Kind
    let topInset: CGFloat
    let width: CGFloat
    /// True when the Chronology button follows. The hero then keeps the specimen gap below it.
    var spacesChronology = false
    @State private var loadedPortrait: LoadedPortrait?
    private var portrait: LoadedPortrait? { PortraitLoader.ready(facts?.portrait) ?? loadedPortrait }
    @State private var showsPicture = false
    /// The height of the name and the facts line, which sets the blur and the scrim under them.
    @State private var textHeight: CGFloat = 96
    /// The right edge of the longest text line in the hero. Blur and scrim end beside it.
    @State private var textRight: CGFloat?
    /// The fermata after the name, in the frame of the name.
    @State private var mark: CGRect?
    @ScaledMetric(space: .inGroup) private var gap: CGFloat
    @ScaledMetric(relativeTo: .title) private var nameSize = TypeStyle.pageTitle.size

    /// The picture runs under the bars and keeps the specimen's proportion: 118% of the width, at most 470 pt.
    /// The fade over the name and the room above it set the least height.
    private var frame: CGSize {
        CGSize(
            width: width,
            height: max(
                min(width * Layout.pictureRatio, Layout.pictureMaxHeight),
                textHeight + Layout.pictureFade + Layout.pictureAboveFade))
    }

    /// The space stays reserved for a picture that Wikidata names, loaded or not, so the name never jumps when it
    /// arrives or fails (ADR 0059).
    private var hasPicture: Bool {
        portrait != nil || facts?.portrait != nil
    }

    var body: some View {
        // The load sits on one container outside the branches: a switch between them must not restart it.
        VStack(spacing: 0) {
            if hasPicture {
                let framing = portrait.map {
                    PortraitFraming.rect(
                        image: $0.image.size, frame: frame, face: $0.framingFace(for: kind))
                }
                ZStack(alignment: .bottomLeading) {
                    if let portrait, let framing {
                        picture(portrait, framing: framing, frame: frame)
                    } else {
                        Rectangle().fill(Self.placeholder)
                    }
                    heading
                        .padding(.bottom, Layout.personHeadBottom)
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: {
                            textHeight = $0
                        }
                }
                .coordinateSpace(.named(HeroSpace.name))
                .frame(width: width, height: frame.height, alignment: .bottomLeading)
                .clipped()
                .padding(.bottom, spacesChronology ? Layout.pictureBottom + Layout.buttonRowTop : 0)
            } else {
                // No picture: the name sits close under the back arrow, as a page title does. Its edge is the page
                // edge, as `.page-head`: 20 pt without a timeline, 16 pt on the side
                // away from it. The width frame keeps the list from insetting the name, as in the picture branch.
                heading
                    .frame(width: width, alignment: .leading)
                    .padding(.top, topInset + Layout.headTop)
                    .padding(.bottom, Layout.personHeadBottom + (spacesChronology ? Layout.buttonRowTop : 0))
            }
        }
        // The list moves as one unit; the full-width portrait stays fixed behind the moving name.
        .offset(x: -Layout.contentShift(side: side, timeline: model.showsTimeline))
        .environment(\.pageContentPositioned, false)
        .modifier(load)
    }

    private var load: PortraitLoad {
        PortraitLoad(
            task: PortraitTask(portrait: facts?.portrait, screen: screen, store: .pictures),
            facts: facts,
            portrait: $loadedPortrait, showsPicture: $showsPicture)
    }

    private var heading: some View {
        textLines
            .onGeometryChange(for: CGFloat.self) {
                $0.frame(in: .named(HeroSpace.name)).maxX
            } action: {
                textRight = $0
            }
            .pagePadding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("\(kind.rawValue)-name")
    }

    /// The name and the line, as wide as the longer of the two.
    private var textLines: some View {
        VStack(alignment: .leading, spacing: gap) {
            if let favourite = model.recordingOrder.target(person: name) {
                FavouriteTitle(
                    title: shownName, isSet: model.recordingOrder.isFavourite(favourite),
                    action: { model.recordingOrder.toggleAtOnce(favourite) },
                    textIdentifier: "\(kind.rawValue)-title",
                    ink: portrait == nil ? Palette.textPrimary.color : paper, minimumHeight: nil,
                    onMark: { mark = $0.isNull ? nil : $0 }
                )
                // The portrait scrim uses the dark room's ink and favourite colours.
                .environment(\.colorScheme, portrait == nil ? scheme : .dark)
                .accessibilityIdentifier("favourite-\(kind.rawValue)")
                .tip(.favourite, at: mark, when: mark != nil)
            } else {
                Text(shownName)
                    .typeStyle(Layout.pageTitle)
                    .foregroundStyle(portrait == nil ? Palette.textPrimary.color : paper)
            }
            if let line {
                Text(line)
                    .typeStyle(Layout.metaLine)
                    .foregroundStyle(portrait == nil ? Palette.textSecondary.color : paper)
                    .accessibilityIdentifier("\(kind.rawValue)-description")
            }
        }
    }

    private var shownName: String {
        let edges = Layout.edges(side: side, timeline: model.showsTimeline)
        let font =
            TypeStyle.pageTitle.face.flatMap { UIFont(name: $0, size: nameSize) }
            ?? .systemFont(ofSize: nameSize, weight: .medium)
        return Hyphenation.soften(
            name, locale: Localization.shared.locale, width: width - edges.leading - edges.trailing, font: font)
    }

    private var screen: PortraitSize.Screen {
        PortraitSize.Screen(hero: frame, scale: displayScale)
    }

    struct PortraitTask: Equatable {
        var portrait: PersonPortrait?
        var screen: PortraitSize.Screen
        var revision: Int

        @MainActor init(portrait: PersonPortrait?, screen: PortraitSize.Screen, store: ImageStore) {
            self.portrait = portrait
            self.screen = screen
            let files = portrait.map(PortraitLoader.files(of:)) ?? []
            revision = store.revision(of: files.map(\.absoluteString))
        }
    }

    /// Loads the picture and presents it whole. Both branches of the hero carry it, so a load survives the switch.
    fileprivate struct PortraitLoad: ViewModifier {
        let task: PortraitTask
        let facts: PersonFacts?
        @Binding var portrait: LoadedPortrait?
        @Binding var showsPicture: Bool

        func body(content: Content) -> some View {
            content
                .task(id: task) {
                    guard let file = facts?.portrait else {
                        portrait = nil
                        return
                    }
                    // A shown picture stays until its replacement loads.
                    if let result = await PortraitLoader.load(file, screen: task.screen), !Task.isCancelled {
                        portrait = result
                    }
                }
                .fullScreenCover(isPresented: $showsPicture) {
                    if let portrait {
                        WholePicture(
                            image: portrait.image, credit: facts?.credits.first { $0.kind == .picture },
                            isPresented: $showsPicture)
                    }
                }
        }
    }

    /// Picture pixels for each screen pixel in the hero. Only a UI test with stubbed facts reads it, as the
    /// accessibility value, so VoiceOver never speaks it.
    private func density(_ portrait: LoadedPortrait, framing: CGRect) -> String {
        #if DEBUG
            if PersonLaunchStub.fetch != nil {
                return String(format: "%.2f", portrait.image.size.width / (framing.width * displayScale))
            }
        #endif
        return ""
    }

    private var paper: Color {
        Color(red: PictureScrim.text.red, green: PictureScrim.text.green, blue: PictureScrim.text.blue)
    }

    private func picture(_ portrait: LoadedPortrait, framing: CGRect, frame: CGSize) -> some View {
        // The scrim comes from the picture under the text, as the frame shows it.
        let visible = PortraitFraming.visible(of: framing, in: frame)
        // From the bottom: the text block with a margin, the blur strip, and the fade of the scrim.
        let geometry = ScrimGeometry(
            frame: frame, textHeight: textHeight, textRight: textRight ?? frame.width, margin: Space.m.points)
        let under = geometry.under
        let blurTop = geometry.blurTop
        let scrimTop = geometry.scrimTop
        // Only the text needs the contrast, so the measured region ends at the longest line.
        let region = CGRect(
            x: visible.minX, y: visible.minY + visible.height * (1 - under), width: visible.width * geometry.across,
            height: visible.height * under)
        let opacity = PictureScrim.opacity(
            over: portrait.brightestColour(in: region), increasedContrast: contrast == .increased)
        let hall = PictureScrim.hall
        let hallColour = Color(red: hall.red, green: hall.green, blue: hall.blue)
        let image = Image(uiImage: portrait.image).resizable()
        return Button {
            showsPicture = true
        } label: {
            ZStack {
                image
                    .frame(width: framing.width, height: framing.height)
                    .position(x: framing.midX, y: framing.midY)
                    .accessibilityHidden(true)
                // The name sits on a blur, which averages a small bright patch away.
                image
                    .frame(width: framing.width, height: framing.height)
                    .position(x: framing.midX, y: framing.midY)
                    .blur(radius: 16)
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 1 - blurTop),
                                .init(color: .black, location: 1 - geometry.blurUnder),
                            ], startPoint: .top, endPoint: .bottom)
                    )
                    .mask(sideMask(geometry))
                    .accessibilityHidden(true)
                if model.playback.item != nil {
                    // Under the timeline the picture blurs and fades towards the hall colour, as under a bar.
                    // The fade only darkens, so the scrim below, measured on the sharp picture, still covers it.
                    ZStack {
                        image
                            .frame(width: framing.width, height: framing.height)
                            .position(x: framing.midX, y: framing.midY)
                            .blur(radius: 14)
                        hallColour.opacity(0.5)
                    }
                    .mask(edgeMask)
                    .accessibilityHidden(true)
                }
                // The scrim is the top layer, so that it lifts the text over the blurred strip as well.
                LinearGradient(
                    stops: [
                        .init(color: hallColour.opacity(0), location: 1 - scrimTop),
                        .init(color: hallColour.opacity(opacity), location: 1 - under),
                        .init(color: hallColour.opacity(opacity), location: 1),
                    ], startPoint: .top, endPoint: .bottom
                )
                .mask(sideMask(geometry))
            }
            .frame(width: frame.width, height: frame.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Picture of \(name)")
        .accessibilityValue(density(portrait, framing: framing))
        .accessibilityHint("Shows the whole picture with its credit.")
        .accessibilityIdentifier("\(kind.rawValue)-picture")
    }

    /// Full beside the text, then a fade to nothing: the picture stays sharp and bright where no text is.
    private func sideMask(_ geometry: ScrimGeometry) -> some View {
        LinearGradient(
            stops: [
                .init(color: .black, location: geometry.sideFull),
                .init(color: .clear, location: geometry.sideClear),
            ], startPoint: .leading, endPoint: .trailing)
    }

    private var edgeMask: some View {
        let strip = min(1, (Measure.hitTarget + Space.l.points) / max(width, 1))
        let stops: [Gradient.Stop] =
            side == .right
            ? [.init(color: .clear, location: 1 - strip), .init(color: .black, location: 1)]
            : [.init(color: .black, location: 0), .init(color: .clear, location: strip)]
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }
}
