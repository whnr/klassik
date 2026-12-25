import SwiftUI

/// The tagging guide: the tags that Klassik needs, one example, and the way to the full guide. Onboarding, the
/// Classical Filter page and Settings open it. `Route` is the page type of the stack that shows it.
struct TaggingGuideView<Route: Hashable>: View {
    /// The library that the counts read. Nil before sign-in: the guide then shows no counts.
    let library: Library?
    let albumsToTag: (GuideTag) -> Route

    var body: some View {
        let counts = library?.tagCounts
        PageForm {
            // The sentence stands in the section of the page heading, as on the Classical Filter page.
            Text("Klassik shows what your tags say and never changes your files.")
                .typeStyle(Layout.guideIntro)
                .foregroundStyle(Palette.textSecondary)
                .keepsEveryLine()
                .listRowInsets(.top, 0)
                .listRowInsets(.bottom, Layout.headBottom)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            Section {
                rows([.composer, .work, .genre], counts)
            } header: {
                Text("Three tags that your files need")
            } footer: {
                if counts != nil {
                    Text("Albums that have the tag on every track. Tap a row to see the other albums.")
                }
            }

            Section {
                rows([.movementName, .movementNumber], counts)
            } header: {
                Text("For works with several tracks")
            } footer: {
                Text("A work in a single track needs no movement tags.")
            }

            Section {
                TagExample(title: "Composer", value: "Ludwig van Beethoven")
                TagExample(title: "Work", value: "Symphony No. 5 in C minor, Op. 67")
                TagExample(title: "Genre", value: "Classical")
                TagExample(title: "Movement name", value: "Allegro con brio")
                TagExample(title: "Movement number", value: "1")
                TagExample(title: "Movement total", value: "4")
            } header: {
                Text("Example: the first movement of a symphony")
            }

            Section {
                Link("Full Guide on GitHub", destination: TaggingGuide.fullGuide)
                    .accessibilityIdentifier("full-guide")
            } footer: {
                Text("It adds performers, dates, the field names of MP3, FLAC and M4A files, and common traps.")
            }
        }
        .pageTitle(L("How to Tag"))
        .environment(\.pageHeadingBottom, Layout.metaTop)
    }

    /// A tag that some album lacks opens the list of those albums. The others open nothing.
    private func rows(_ tags: [GuideTag], _ counts: [GuideTag: TaggingGuide.Count]?) -> some View {
        ForEach(tags, id: \.self) { tag in
            let count = counts?[tag]
            Group {
                if let count, count.lacking > 0 {
                    NavigationLink(value: albumsToTag(tag)) { GuideRow(tag: tag, count: count) }
                } else {
                    GuideRow(tag: tag, count: count)
                        .accessibilityElement(children: .ignore)
                }
            }
            .accessibilityLabel(tag.name + ". " + tag.purpose)
            .accessibilityValue(count?.spoken ?? "")
            .accessibilityIdentifier("guide-\(tag)")
        }
    }
}

/// A tag, what it does, and how many albums have it. The count moves under the text when both do not fit.
private struct GuideRow: View {
    let tag: GuideTag
    let count: TaggingGuide.Count?

    var body: some View {
        LabeledContent {
            if let count {
                Text(verbatim: count.shown)
                    .typeStyle(Layout.guideCount)
                    .monospacedDigit()
                    .foregroundStyle(Palette.textSecondary)
            }
        } label: {
            VStack(alignment: .leading, spacing: Layout.rowLineGap) {
                Text(verbatim: tag.name)
                    .typeStyle(Layout.guideTag)
                    .foregroundStyle(Palette.textPrimary)
                Text(verbatim: tag.purpose)
                    .typeStyle(Layout.guidePurpose)
                    .foregroundStyle(Palette.textSecondary)
            }
            .multilineTextAlignment(.leading)
            .keepsEveryLine()
        }
        .labeledContentStyle(TrailingValue(alignment: .center))
    }
}

/// A tag with an example of its value, as a file holds it.
struct TagExample: View {
    let title: String
    let value: String

    var body: some View {
        LabeledContent {
            // `ink()` alone draws the value as dark as its label.
            Text(verbatim: value)
                .foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.trailing)
        } label: {
            Text(LocalizedStringKey(title))
        }
        .ink()
    }
}

/// The albums that lack a tag of the guide, with the album lines of the list pages.
struct AlbumsToTagView: View {
    /// Another library or filter lists other albums.
    private struct Question: Equatable {
        let filter: ClassicalFilter
        let syncedAt: Date?
    }

    @Environment(AppModel.self) private var model
    let tag: GuideTag
    /// The albums that have a page. Nil in Onboarding, where no album has one yet.
    let index: WorkIndex?
    @State private var albums: [WorkIndex.Album] = []

    var body: some View {
        let library = model.library
        let favourites = Set(model.recordingOrder.favouriteAlbums.map(\.id))
        PageList {
            if let count = library.tagCounts?[tag] {
                Text(verbatim: tag.lack(count.lacking))
                    .typeStyle(Layout.guideIntro)
                    .foregroundStyle(Palette.textSecondary)
                    .keepsEveryLine()
                    .pageEdges(bottom: Layout.headBottom + Layout.sectionTop)
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("albums-to-tag-count")
            }
            PageLines(
                lines: albums.map { PageLine.albumToTag($0, in: index, favourites: favourites) }, form: .rich)
        }
        .pageTitle(L("Albums to Tag"))
        .environment(\.pageHeadingBottom, Layout.metaTop)
        .task(id: Question(filter: library.filter, syncedAt: library.syncedAt)) {
            let found = await library.albums(without: tag)
            // A newer question has its own answer.
            guard !Task.isCancelled else { return }
            albums = found
        }
    }
}

extension TaggingGuide.Count {
    fileprivate var shown: String { L("\(tagged) of \(total)") }

    /// VoiceOver names what the numbers count.
    fileprivate var spoken: String { L("\(tagged) of \(WorkIndex.Recording.counted(total, .album))") }
}

extension GuideTag {
    fileprivate var name: String {
        switch self {
        case .composer: L("Composer")
        case .work: L("Work")
        case .genre: L("Genre")
        case .movementName: L("Movement name")
        case .movementNumber: L("Movement number and total")
        }
    }

    fileprivate var purpose: String {
        switch self {
        case .composer: L("Gives each composer a page with all their works.")
        case .work: L("Joins the movements and lists all your recordings of the work.")
        case .genre: L("The Classical Filter reads it to decide which albums show.")
        case .movementName: L("Names the movement in the track list.")
        case .movementNumber:
            L("Show whether a recording is complete. The total counts the whole work, not your tracks.")
        }
    }

    /// The sentence over the albums that lack the tag.
    fileprivate func lack(_ albums: Int) -> String {
        switch self {
        case .composer: L("\(albums) albums have a track without Composer.")
        case .work: L("\(albums) albums have a track without Work.")
        case .genre: L("\(albums) albums have a track without Genre.")
        case .movementName: L("\(albums) albums have a track without Movement name.")
        case .movementNumber: L("\(albums) albums have a track without Movement number and total.")
        }
    }
}
