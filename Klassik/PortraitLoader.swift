import ImageIO
import UIKit
import Vision

/// A person picture on the device, upright, with the faces that Vision found.
struct LoadedPortrait: @unchecked Sendable {
    let image: UIImage
    /// Faces in the unit square of the picture, from its top left, largest first.
    let faces: [CGRect]

    /// The largest face: the picture of a composer centres on it.
    var face: CGRect? { faces.first }

    /// A portrait shows one person: a picture with no face or with several faces is no portrait.
    var isPortrait: Bool { faces.count == 1 }

    /// The face that the frame centres on. A composer picture centres on its largest face. A performer group or
    /// hall has none: it fills the frame from its centre.
    func framingFace(for kind: Person.Kind) -> CGRect? { kind == .performer && !isPortrait ? nil : face }

    /// The brightest quarter of a region of the picture, as one colour. A region is in the unit square of the
    /// picture. The brightest part decides, because the scrim must lift the text over the lightest spot.
    func brightestColour(in region: CGRect) -> PictureScrim.RGB {
        let white = PictureScrim.RGB(red: 1, green: 1, blue: 1)
        guard let cgImage = image.cgImage else { return white }
        let pixels = CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height)
        let crop = CGRect(
            x: region.minX * pixels.width, y: region.minY * pixels.height, width: region.width * pixels.width,
            height: region.height * pixels.height
        ).integral.intersection(pixels)
        guard !crop.isEmpty, let part = cgImage.cropping(to: crop) else { return white }
        let side = 16
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            // A coarse copy is a blur: the scrim answers the picture as the eye sees it behind the text.
            context.interpolationQuality = .high
            context.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return white }
        let cells = (0..<side * side).map { index in
            PictureScrim.RGB(
                red: Double(bytes[index * 4]) / 255, green: Double(bytes[index * 4 + 1]) / 255,
                blue: Double(bytes[index * 4 + 2]) / 255)
        }.sorted { $0.luminance > $1.luminance }
        let top = cells.prefix(max(1, cells.count / 4))
        let count = Double(top.count)
        return PictureScrim.RGB(
            red: top.map(\.red).reduce(0, +) / count, green: top.map(\.green).reduce(0, +) / count,
            blue: top.map(\.blue).reduce(0, +) / count)
    }
}

enum PortraitLoader {
    private final class Prepared: NSObject {
        weak var store: ImageStore?
        let revision: Int
        let portrait: LoadedPortrait

        init(store: ImageStore, revision: Int, portrait: LoadedPortrait) {
            self.store = store
            self.revision = revision
            self.portrait = portrait
        }
    }

    /// Decoded pixels can be discarded under memory pressure; the persistent picture store remains complete.
    /// The cap stops a large library from reaching the jetsam limit before a memory warning arrives.
    /// A person page outside the cache decodes its stored file before the push.
    @MainActor private static let prepared: NSCache<NSString, Prepared> = {
        let cache = NSCache<NSString, Prepared>()
        cache.totalCostLimit = 192 * 1024 * 1024
        return cache
    }()

    @MainActor private static func preparedKey(_ portrait: PersonPortrait, store: ImageStore) -> NSString {
        "\(ObjectIdentifier(store))|\(portrait.url.absoluteString)" as NSString
    }

    /// A hero reads decoded pixels synchronously, before its navigation transition draws the first frame.
    @MainActor static func ready(_ portrait: PersonPortrait?, store: ImageStore = .pictures) -> LoadedPortrait? {
        guard let portrait, let found = prepared.object(forKey: preparedKey(portrait, store: store)),
            found.store === store,
            files(of: portrait).contains(where: { store.contains($0.absoluteString) }),
            found.revision == store.revision(of: files(of: portrait).map(\.absoluteString))
        else { return nil }
        return found.portrait
    }

    /// Tells whether a file of the picture is on the device. It reads no pixels and never uses the network, so a
    /// pass over every person stays cheap.
    @MainActor static func isKept(_ portrait: PersonPortrait, store: ImageStore = .pictures) -> Bool {
        files(of: portrait).contains { store.contains($0.absoluteString) }
    }

    @MainActor private static func prepare(_ loaded: LoadedPortrait, for portrait: PersonPortrait, store: ImageStore) {
        guard files(of: portrait).contains(where: { store.contains($0.absoluteString) }) else { return }
        let entry = Prepared(
            store: store, revision: store.revision(of: files(of: portrait).map(\.absoluteString)), portrait: loaded)
        let pixels = loaded.image.cgImage
        prepared.setObject(
            entry, forKey: preparedKey(portrait, store: store),
            cost: (pixels?.bytesPerRow ?? 0) * (pixels?.height ?? 0))
    }

    /// The shorter side of the copy that small views show, in pixels. The widest small view is a tile in a grid
    /// of three, which stays below this on every iPhone.
    static let smallSide = 400

    private static func smallKey(_ portrait: PersonPortrait) -> String {
        "small-\(smallSide):\(portrait.url.absoluteString)"
    }

    @MainActor private static let preparedSmall: NSCache<NSString, Prepared> = {
        let cache = NSCache<NSString, Prepared>()
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    @MainActor static func clearPrepared() {
        prepared.removeAllObjects()
        preparedSmall.removeAllObjects()
    }

    /// Changes when the small copy on disk changes, so that a visible small view loads it again.
    @MainActor static func smallRevision(_ portrait: PersonPortrait, store: ImageStore = .pictures) -> Int {
        store.revision(of: [smallKey(portrait)])
    }

    /// The decoded small copy, for the first frame of a small view.
    @MainActor static func readySmall(_ portrait: PersonPortrait?, store: ImageStore = .pictures) -> UIImage? {
        guard let portrait, let found = preparedSmall.object(forKey: preparedKey(portrait, store: store)),
            found.store === store, store.contains(smallKey(portrait)),
            found.revision == smallRevision(portrait, store: store)
        else { return nil }
        return found.portrait.image
    }

    /// The picture of a small view: the stored small copy, else one made from a kept file. It never uses the
    /// network. It stays off the page decoder, so a small view never waits for a page picture.
    @MainActor static func small(_ portrait: PersonPortrait, store: ImageStore = .pictures) async -> UIImage? {
        if let ready = readySmall(portrait, store: store) { return ready }
        await store.loaded()
        if let data = await store.data(for: smallKey(portrait)), let image = await downscaled(data) {
            prepareSmall(image, for: portrait, store: store)
            return image
        }
        let sources = PortraitSize.candidates(portrait, screen: deviceScreen) + files(of: portrait)
        for source in sources where store.contains(source.absoluteString) {
            guard let data = await store.data(for: source.absoluteString) else { continue }
            if let image = await keepSmall(of: data, for: portrait, store: store) { return image }
        }
        return nil
    }

    @MainActor private static func keepSmall(
        of data: Data, for portrait: PersonPortrait, store: ImageStore
    ) async -> UIImage? {
        guard let image = await downscaled(data) else { return nil }
        let copy = await Task.detached(priority: .utility) { () -> Data? in
            // JPEG has no transparency.
            let opaque: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
            guard let alpha = image.cgImage?.alphaInfo, opaque.contains(alpha) else { return image.pngData() }
            return image.jpegData(compressionQuality: 0.9)
        }.value
        if let copy, await store.store(copy, for: smallKey(portrait)) {
            prepareSmall(image, for: portrait, store: store)
        }
        return image
    }

    @MainActor private static func prepareSmall(_ image: UIImage, for portrait: PersonPortrait, store: ImageStore) {
        let entry = Prepared(
            store: store, revision: smallRevision(portrait, store: store),
            portrait: LoadedPortrait(image: image, faces: []))
        preparedSmall.setObject(
            entry, forKey: preparedKey(portrait, store: store),
            cost: (image.cgImage?.bytesPerRow ?? 0) * (image.cgImage?.height ?? 0))
    }

    /// The upright picture with its shorter side at `smallSide` at most, with its pixels decoded. No face search:
    /// a small view fills its frame from the top.
    nonisolated private static func downscaled(_ data: Data) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
            else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: CoverArt.squareLimit(
                    width: width, height: height, pixels: smallSide),
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                .map { UIImage(cgImage: $0) }
        }.value
    }

    /// The longest side of the copy that the app keeps when it does not know the screen, in pixels.
    static let longestSide = CGFloat(PortraitSize.steps[PortraitSize.steps.count - 1])
    /// The most bytes that a picture download may hold. A Commons JPEG at the largest step is far smaller.
    static let maxBytes = 16_000_000

    struct TooLarge: Error {}

    /// The pictures stay in `ImageStore.pictures`, which the listener can see (ADR 0051). A URL cache
    /// beside it would hold each picture twice.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// The download of the app: a picture that is on the device loads from there.
    static let download: Web.Fetch = stored(network) { ImageStore.pictures }

    /// A fetch that reads the store first and keeps each successful answer in it.
    static func stored(
        _ fetch: @escaping Web.Fetch, in store: @escaping @MainActor @Sendable () -> ImageStore
    ) -> Web.Fetch {
        { request in
            let key = request.url?.absoluteString ?? ""
            try Task.checkCancellation()
            let destination = await store()
            if let data = await destination.data(for: key) { return .init(data: data, status: 200) }
            let answer = try await fetch(request)
            if answer.isSuccess, !answer.data.isEmpty, !Task.isCancelled {
                await destination.store(answer.data, for: key)
            }
            return answer
        }
    }

    /// Streams the body and stops at the cap, so that a huge file never sits in memory. A redirect to a host
    /// outside the trusted list ends the request.
    static let network: Web.Fetch = { request in
        try await WikimediaPacer.shared.send(request, fetch: fetchPicture)
    }

    /// The pictures of the people lookup. They let the requests of an open page go first.
    private static let lookupNetwork: Web.Fetch = { request in
        try await WikimediaPacer.shared.send(request, order: .last, fetch: fetchPicture)
    }

    private static let fetchPicture: Web.Fetch = { request in
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard())
        guard response.expectedContentLength <= Int64(maxBytes) else { throw TooLarge() }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > maxBytes { throw TooLarge() }
        }
        let http = response as? HTTPURLResponse
        return .init(
            data: data, status: http?.statusCode ?? 0,
            retryAfter: Web.retryAfter(http?.value(forHTTPHeaderField: "Retry-After")))
    }

    /// The download of the app. A UI test that stubs the facts also stubs the picture.
    static var launchDownload: Web.Fetch { stubbed(download) }

    /// The network of the people lookup, past the store, because a lookup replaces the kept picture.
    static var launchNetwork: Web.Fetch { stubbed(lookupNetwork) }

    private static func stubbed(_ fetch: @escaping Web.Fetch) -> Web.Fetch {
        #if DEBUG
            if PersonLaunchStub.fetch != nil { return PersonLaunchStub.picture }
        #endif
        return fetch
    }

    /// The hero of this device before a page measures it: the screen width, at the specimen proportion.
    @MainActor static var deviceScreen: PortraitSize.Screen {
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        // Without a scene, as in a background launch, the largest iPhone stands in.
        let width = screen?.bounds.width ?? 440
        return PortraitSize.Screen(
            hero: CGSize(width: width, height: min(width * Layout.pictureRatio, Layout.pictureMaxHeight)),
            scale: screen?.scale ?? 3)
    }

    /// Keeps the picture that a people lookup found, before any page needs it (ADR 0059). Each later lookup
    /// fetches it again, and only a valid picture replaces the kept file. When the picture of the person changed,
    /// the files of the old one go.
    @MainActor @discardableResult static func keep(
        _ portrait: PersonPortrait, replacing old: PersonPortrait?, screen: PortraitSize.Screen,
        store: ImageStore, fetch: Web.Fetch = PortraitLoader.launchNetwork
    ) async -> PictureKeep {
        await store.loaded()
        let wanted = PortraitSize.candidates(portrait, screen: screen)
        for candidate in wanted {
            guard let request = Self.request(for: candidate) else { continue }
            let answer: Web.Response
            do {
                answer = try await fetch(request)
            } catch is TooLarge {
                continue
            } catch {
                // A lost request says nothing about the size. The next pass can try the same file.
                return .failed
            }
            if saysNothingAboutTheFile(answer.status) { return .failed }
            let data = answer.data
            // Commons refuses some sizes of a file and gives others.
            guard answer.isSuccess, !data.isEmpty, data.count <= maxBytes else { continue }
            guard let loaded = await decoding.decode(data, url: candidate, screen: screen) else {
                if Task.isCancelled { return .failed }
                continue
            }
            let key = candidate.absoluteString
            guard await store.store(data, for: key) else { return .failed }
            if let old, old != portrait {
                let kept = Set(wanted.map(\.absoluteString))
                for file in files(of: old) where !kept.contains(file.absoluteString) {
                    store.remove(named: ImageStore.name(file.absoluteString))
                }
                store.remove(named: ImageStore.name(smallKey(old)))
            }
            // A copy of the replaced bytes must not outlive them when the new copy fails.
            store.remove(named: ImageStore.name(smallKey(portrait)))
            _ = await keepSmall(of: data, for: portrait, store: store)
            prepare(loaded, for: portrait, store: store)
            return .kept
        }
        return .missing
    }

    /// True when the server is busy or broken, or gave no status. Any other answer is about the file at this size.
    private static func saysNothingAboutTheFile(_ status: Int) -> Bool {
        status == 0 || status == 429 || status >= 500
    }

    /// Every file of a picture that a page of any size can keep.
    static func files(of portrait: PersonPortrait) -> [URL] {
        PortraitSize.steps.compactMap { PortraitSize.file(portrait, width: $0) } + [portrait.url]
    }

    /// The picture at the size that the screen needs (`PortraitSize`), or nil when no candidate loads. A
    /// candidate that fails gives way to the next one. Network cost never reduces the requested quality.
    /// A file that the lookup kept for this device loads first, so a page never waits for the network then.
    @MainActor static func load(
        _ portrait: PersonPortrait, screen: PortraitSize.Screen,
        fetch: Web.Fetch = PortraitLoader.launchDownload, store: ImageStore = .pictures,
        kept device: PortraitSize.Screen = PortraitLoader.deviceScreen, opening: Bool = false
    ) async -> LoadedPortrait? {
        if let ready = ready(portrait, store: store) { return ready }
        await store.loaded()
        let wanted = PortraitSize.candidates(portrait, screen: screen)
        let stored = (wanted + PortraitSize.candidates(portrait, screen: device)).filter {
            store.contains($0.absoluteString)
        }
        var seen: Set<URL> = []
        for candidate in (stored + wanted).filter({ seen.insert($0).inserted }) {
            guard !Task.isCancelled else { return nil }
            let loaded = await load(candidate, screen: screen, fetch: fetch, opening: opening)
            if let loaded {
                prepare(loaded, for: portrait, store: store)
                return loaded
            }
        }
        return nil
    }

    /// The picture, or nil: for a URL outside the trusted list, a failed or oversize download, or bytes that
    /// are no image. With a screen, the copy keeps only the pixels that the screen needs.
    static func load(
        _ url: URL, screen: PortraitSize.Screen? = nil,
        fetch: Web.Fetch = PortraitLoader.launchDownload, opening: Bool = false
    ) async -> LoadedPortrait? {
        // A lost request leaves no picture, whatever its error.
        guard let request = Self.request(for: url), let answer = try? await fetch(request), answer.isSuccess,
            answer.data.count <= maxBytes
        else { return nil }
        return await decoding.decode(answer.data, url: url, screen: screen, opening: opening)
    }

    /// The request of a picture, or nil for a URL outside the trusted list. People pictures also load in Low Data
    /// Mode; album art has a separate policy.
    private static func request(for url: URL) -> URLRequest? {
        guard let url = PersonFactsService.trusted(url) else { return nil }
        var request = Web.request(url, timeout: PersonFactsService.timeout)
        request.allowsConstrainedNetworkAccess = true
        return request
    }

    /// Vision must run outside the cooperative pool (PortraitProgressTests). Serial decoding also bounds memory use.
    private static let decoding = Decoder()

    final class Decoder: @unchecked Sendable {
        typealias Completion = @Sendable (LoadedPortrait?) -> Void
        private struct Caller {
            let cancelled: Cancelled
            let completion: Completion
        }

        private final class Work {
            let data: Data
            let url: URL
            let screen: PortraitSize.Screen?
            var opening: Bool
            var callers: [Caller]
            var needed: Bool { callers.contains { !$0.cancelled.isSet } }

            init(data: Data, url: URL, screen: PortraitSize.Screen?, opening: Bool, caller: Caller) {
                self.data = data
                self.url = url
                self.screen = screen
                self.opening = opening
                callers = [caller]
            }
        }

        private let lock = NSLock()
        private let queue = DispatchQueue(label: "PortraitLoader.decoding", qos: .userInitiated)
        private let render: @Sendable (Data, PortraitSize.Screen?) -> LoadedPortrait?
        private var pending: [Work] = []
        private var running: Work?
        private var scheduled = false
        /// Consecutive opening decodes that passed older work. The limit keeps a stream of taps from starving a row.
        private var overtaken = 0
        static let burstLimit = 3

        init(render: @escaping @Sendable (Data, PortraitSize.Screen?) -> LoadedPortrait? = PortraitLoader.upright) {
            self.render = render
        }

        func decode(
            _ data: Data, url: URL, screen: PortraitSize.Screen?, opening: Bool = false
        ) async -> LoadedPortrait? {
            guard !Task.isCancelled else { return nil }
            let cancelled = Cancelled()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    enqueue(data, url: url, screen: screen, opening: opening, cancelled: cancelled) {
                        continuation.resume(returning: $0)
                    }
                }
            } onCancel: {
                cancelled.set()
            }
        }

        func enqueue(
            _ data: Data, url: URL, screen: PortraitSize.Screen?, opening: Bool = false,
            cancelled: Cancelled = Cancelled(), completion: @escaping Completion
        ) {
            lock.withLock {
                let caller = Caller(cancelled: cancelled, completion: completion)
                // Screen and bytes prevent sharing stale pixels or a copy with insufficient resolution.
                if let found = ([running].compactMap { $0 } + pending).first(where: {
                    $0.url == url && $0.screen == screen && $0.data == data
                }) {
                    found.callers.append(caller)
                    found.opening = found.opening || opening
                } else {
                    pending.append(Work(data: data, url: url, screen: screen, opening: opening, caller: caller))
                }
                guard !scheduled else { return }
                scheduled = true
                queue.async { self.drain() }
            }
        }

        private func drain() {
            while let (work, needed) = lock.withLock({ () -> (Work, Bool)? in
                guard !pending.isEmpty else {
                    scheduled = false
                    return nil
                }
                var index = 0
                if overtaken < Self.burstLimit,
                    let opening = pending.firstIndex(where: { $0.opening && $0.needed }), opening > 0
                {
                    index = opening
                    overtaken += 1
                } else {
                    overtaken = 0
                }
                let work = pending.remove(at: index)
                let needed = work.needed
                running = needed ? work : nil
                return (work, needed)
            }) {
                // A cancelled row skips its decode unless another caller still needs the same picture.
                let portrait = needed ? autoreleasepool { render(work.data, work.screen) } : nil
                let callers = lock.withLock {
                    running = nil
                    return work.callers
                }
                for caller in callers {
                    caller.completion(caller.cancelled.isSet ? nil : portrait)
                }
            }
        }
    }

    final class Cancelled: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            PersonFactsService.trusted(request.url) == nil ? nil : request
        }
    }

    static func upright(_ data: Data, screen: PortraitSize.Screen?) -> LoadedPortrait? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let pixelWidth = properties[kCGImagePropertyPixelWidth] as? NSNumber,
            let pixelHeight = properties[kCGImagePropertyPixelHeight] as? NSNumber,
            pixelWidth.doubleValue > 0, pixelHeight.doubleValue > 0
        else { return nil }
        let width = CGFloat(pixelWidth.doubleValue)
        let height = CGFloat(pixelHeight.doubleValue)
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let rotated = (5...8).contains(orientation)
        let aspect = rotated ? height / width : width / height
        let need = screen.map { PortraitSize.width(aspect: aspect, screen: $0) } ?? longestSide
        let longest = min(max(width, height), screen == nil ? longestSide : need * max(1, 1 / aspect))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(longest.rounded(.up)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let pixels = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: pixels)
        return LoadedPortrait(image: image, faces: faces(in: image))
    }

    private static func faces(in image: UIImage) -> [CGRect] {
        guard let cgImage = image.cgImage else { return [] }
        let request = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: cgImage).perform([request])
        return (request.results ?? []).map { face in
            // Vision counts from the bottom left.
            let box = face.boundingBox
            return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
        }.sorted { $0.width * $0.height > $1.width * $1.height }
    }
}
