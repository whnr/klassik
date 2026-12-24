import Foundation

/// How Klassik writes the movement number, as the listener set it.
enum MovementNumbering: String, CaseIterable, Identifiable, Sendable {
    /// Every surface shows the movement name alone.
    case off
    /// Roman for a short work, Arabic for a long one.
    case automatic
    case roman
    case arabic

    var id: Self { self }
}

/// What a surface shows for one movement or track.
struct MovementLabel: Hashable, Sendable {
    /// The movement number as Klassik writes it. Nil when Klassik adds none.
    var number: String?
    /// The movement name, or the track title as tagged.
    var name: String

    /// "III. Adagio": for a surface with one line of text, and for VoiceOver.
    var inline: String { number.map { "\($0). \(name)" } ?? name }
}

/// The movement numbers of the works. One decision covers a whole work, so its rows never mix.
enum MovementNumbers {
    /// The most movements that Automatic writes in Roman. "LXVIII" would fill a quarter of a row.
    private static let romanLimit = 10

    /// The labels of tracks that show movement names, one for each track. Tracks of several works are decided work
    /// by work. A track without a WORK tag belongs to no work, so it gets no number.
    static func labels(of songs: [Song], numbering: MovementNumbering) -> [MovementLabel] {
        var labels = songs.map { MovementLabel(name: $0.movementTitle) }
        let tagged = songs.indices.filter { songs[$0].works?.first != nil }
        for positions in Dictionary(grouping: tagged, by: { WorkIndex.workKey(songs[$0]) }).values {
            let movements = positions.map { songs[$0].movements?.first }
            for (position, number) in zip(positions, numerals(of: movements, numbering: numbering)) {
                labels[position].number = number
            }
        }
        return labels
    }

    /// The numerals of the movements of one work, in the order of `movements`. A track without movement tags is nil.
    static func numerals(of movements: [Song.Movement?], numbering: MovementNumbering) -> [String?] {
        let named = movements.compactMap { $0 }.filter { !$0.name.isEmpty }
        let own = named.count(where: { beginsWithNumber($0.name) })
        // A numbered work: at least half of its names bring their own number, so Klassik adds none to any row.
        guard numbering != .off, own * 2 < named.count else { return movements.map { _ in nil } }
        let total = named.compactMap(\.count).filter { $0 > 0 }.max() ?? named.count
        let isRoman = numbering == .roman || (numbering == .automatic && total <= romanLimit)
        return movements.map { movement in
            guard let movement, !movement.name.isEmpty, let number = movement.number, number > 0 else { return nil }
            return (isRoman ? roman(number) : nil) ?? number.localized()
        }
    }

    /// The words before a number in a movement name, one line for each language.
    private static let numberWords = [
        ["No.", "Nos."],
        ["Nr."],
        ["N°", "Nº"],
    ]

    /// A name begins with its own number in two ways: a numeral with an ending such as "III.", "(3)", "3a)" or
    /// "IV –", or a number word and a number. Roman numerals count from I to XL and only in upper case, and the
    /// ending is required, so "I want", "In the Garden" and "Vivace" do not count.
    private static let ownNumber: NSRegularExpression = {
        let numeral = "(?:(?=[IVX])(?:XL|X{0,3}(?:IX|IV|V?I{0,3}))|[0-9]+)"
        let words = numberWords.joined().map(NSRegularExpression.escapedPattern).joined(separator: "|")
        let bare = #"[(\[]?\#(numeral)[A-Za-z]?(?:[.):\]]|\s[-–—])"#
        let worded = #"[(\[]?(?i:\#(words))\s*\#(numeral)(?![A-Za-z]{2})"#
        // A constant pattern: every test of a name proves that it compiles.
        return try! NSRegularExpression(pattern: "^(?:\(bare)|\(worded))")
    }()

    private static func beginsWithNumber(_ name: String) -> Bool {
        ownNumber.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil
    }

    /// Nil for a number that Roman numerals cannot write.
    private static func roman(_ number: Int) -> String? {
        guard (1..<4000).contains(number) else { return nil }
        let digits = [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
            (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I"),
        ]
        var rest = number
        return digits.reduce(into: "") { text, digit in
            text += String(repeating: digit.1, count: rest / digit.0)
            rest %= digit.0
        }
    }
}

extension WorkIndex.Recording {
    /// What each row of this recording shows. A movement name alone does not say which work of an album it belongs
    /// to, so a whole album without work headings shows its track titles.
    func labels(numbering: MovementNumbering) -> [MovementLabel] {
        isAlbum
            ? songs.map { MovementLabel(name: $0.title) }
            : MovementNumbers.labels(of: songs, numbering: numbering)
    }

    /// What each row of the page shows. With work headings the page lists the tracks of `album`, else the songs of
    /// this recording. The two can differ: the queue keeps the album that it started, and a sync changes the library.
    func rowLabels(on album: WorkIndex.Album?, numbering: MovementNumbering) -> [MovementLabel] {
        guard let album, album.showsWorkHeadings else { return labels(numbering: numbering) }
        return album.labels(numbering: numbering)
    }
}

extension WorkIndex.Album {
    /// What each track shows on the album page, in track order. A track under a work heading shows its movement.
    /// Any other track shows its title as tagged.
    func labels(numbering: MovementNumbering) -> [MovementLabel] {
        let movements = MovementNumbers.labels(of: tracks, numbering: numbering)
        return blocks.flatMap { block in
            block.tracks.enumerated().map { offset, song in
                block.part == nil ? MovementLabel(name: song.title) : movements[block.start + offset]
            }
        }
    }
}
