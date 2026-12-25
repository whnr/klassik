import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The state of the share sheet that sends one data file and of the system dialog that reads one, and the notice of
/// their result.
struct DataFileTransfer {
    struct Notice {
        let title: String
        let message: String
    }

    var isImporting = false
    var notice: Notice?
    /// The written file that the share sheet sends.
    private(set) var shared: URL?

    /// Writes `file` when the listener shares, so it holds the state of that moment. The share sheet then sends it.
    /// A failed write opens the alert instead.
    mutating func export(_ file: Backup, named name: String? = nil, into folder: URL = .temporaryDirectory) {
        finishShare()
        do {
            shared = try file.write(into: folder, named: name)
        } catch {
            fail(L("Export Failed"), error)
        }
    }

    /// The share sheet closed. The file goes with its own folder, so no copy of the listener data stays behind.
    mutating func finishShare() {
        if let shared { try? FileManager.default.removeItem(at: shared.deletingLastPathComponent()) }
        shared = nil
    }

    mutating func fail(_ title: String, _ error: any Error) {
        notice = Notice(title: title, message: error.localizedDescription)
    }
}

extension View {
    /// The share sheet of an exported data file and the system dialog that picks one. `opened` reads the picked file
    /// and returns the notice of its result. When it throws, the notice says why, under `failure`.
    func dataFileTransfer(
        _ transfer: Binding<DataFileTransfer>, failure: String,
        opened: @escaping @MainActor (Data) throws -> DataFileTransfer.Notice?
    ) -> some View {
        modifier(DataFileDialogs(transfer: transfer, failure: failure, opened: opened))
    }
}

private struct DataFileDialogs: ViewModifier {
    @Binding var transfer: DataFileTransfer
    let failure: String
    let opened: @MainActor (Data) throws -> DataFileTransfer.Notice?

    func body(content: Content) -> some View {
        content
            .onChange(of: transfer.shared) { _, url in
                if let url { ShareSheet.present(url) { transfer.finishShare() } }
            }
            .fileImporter(isPresented: $transfer.isImporting, allowedContentTypes: [BackupCoding.contentType]) {
                open($0)
            }
            .alert(
                transfer.notice?.title ?? "",
                isPresented: Binding(get: { transfer.notice != nil }, set: { if !$0 { transfer.notice = nil } }),
                presenting: transfer.notice
            ) { _ in
                Button("OK") { transfer.notice = nil }
            } message: { notice in
                Text(notice.message)
            }
    }

    private func open(_ picked: Result<URL, any Error>) {
        do {
            transfer.notice = try opened(Self.read(picked.get()))
        } catch {
            if !Self.isCancel(error) { transfer.fail(failure, error) }
        }
    }

    /// A file from the Files app lies outside the app's own folder, so the read needs the access that the dialog
    /// grants.
    private static func read(_ url: URL) throws -> Data {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url)
    }

    private static func isCancel(_ error: any Error) -> Bool {
        (error as? CocoaError)?.code == .userCancelled
    }
}

/// The system share sheet of one file. A ShareLink does not tell when its sheet closes, and the file must go then.
/// The sheet opens from the key window, because a page menu button in a bar hosts no view to open it from.
@MainActor private enum ShareSheet {
    static func present(_ url: URL, finished: @escaping @MainActor () -> Void) {
        var top = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        guard let top else { return finished() }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, _, _, _ in MainActor.assumeIsolated { finished() } }
        top.present(sheet, animated: true)
    }
}

extension Backup {
    /// "Notes – Ludwig van Beethoven – Symphony No. 5 – Kleiber conducts Beethoven", or "Klassik Backup 2026-12-03".
    /// The file name extension comes from the content type.
    var filename: String {
        switch scope {
        case .notes: Self.filename([L("Notes"), work?.composer, work?.title, recordings?.first?.album])
        case .device: Self.filename([L("Klassik Backup"), exported.formatted(.iso8601.year().month().day())])
        }
    }

    /// "Notes – Ludwig van Beethoven – Symphony No. 5": the notes file of the work page. The file of a work with one
    /// recording looks like the file of that recording, so the page chooses the name.
    var workFilename: String { Self.filename([L("Notes"), work?.composer, work?.title]) }

    /// A notes file names one work.
    private var work: Recording.Work? { recordings?.first?.work }

    /// A slash or a colon would end the name early in the Files app.
    private static func filename(_ parts: [String?]) -> String {
        parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " – ")
            .map { "/:".contains($0) ? "-" : String($0) }.joined()
    }

    /// Writes the file under `name`, or under its own name, into a new folder inside `folder`, and returns its
    /// address. The share sheet shows that name, and the own folder keeps two exports with one name apart.
    func write(into folder: URL, named name: String? = nil) throws -> URL {
        let own = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let url = own.appending(path: name ?? filename).appendingPathExtension(for: BackupCoding.contentType)
        try encoded().write(to: url)
        return url
    }
}

extension Backup.Report {
    /// The result of an import, one plain sentence for each kind of note.
    var lines: String {
        var lines = [L("\(added) notes added.")]
        if updated > 0 { lines.append(L("\(updated) notes updated.")) }
        if skipped > 0 { lines.append(L("\(skipped) notes were already here.")) }
        if unplaced > 0 {
            lines.append(L("\(unplaced) notes wait until their track is on this server."))
        }
        if unclear > 0 { lines.append(L("\(unclear) notes wait: more than one recording here fits.")) }
        if dropped > 0 {
            lines.append(L("\(dropped) notes were left out: their movement is not on the recording."))
        }
        return lines.joined(separator: "\n")
    }
}

/// Export Backup and Restore Backup in Settings: a placeholder until a later version keeps the backup by itself.
/// The confirmation hangs on the button, so iOS points its popover at the row that the listener tapped.
struct BackupRows: View {
    @Environment(AppModel.self) private var model
    @State private var transfer = DataFileTransfer()
    /// The backup that the listener picked and has not confirmed yet.
    @State private var picked: Backup?

    var body: some View {
        Button {
            transfer.export(model.backupFile())
        } label: {
            InkLabel("Export Backup", systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier("export-backup")
        Button {
            transfer.isImporting = true
        } label: {
            InkLabel("Restore Backup", systemImage: "square.and.arrow.down")
        }
        .accessibilityIdentifier("restore-backup")
        .confirmationDialog(
            "Restore Backup?",
            isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
            titleVisibility: .visible, presenting: picked
        ) { file in
            Button("Restore Backup", role: .destructive) { restore(file) }
        } message: { file in
            Text(
                "The backup from \(file.exported.localized(date: .long, time: .shortened)) adds its listening notes, favourite works and recent searches. It replaces the settings, and the Library rows if it holds any. Its version of a note, and its match for a person or work, replace yours."
            )
        }
        .dataFileTransfer($transfer, failure: L("Backup Not Restored")) { data in
            picked = try model.readBackup(data)
            return nil
        }
    }

    private func restore(_ file: Backup) {
        picked = nil
        do {
            let report = try model.restore(file)
            transfer.notice = DataFileTransfer.Notice(title: L("Backup Restored"), message: report.lines)
        } catch {
            transfer.fail(L("Backup Not Restored"), error)
        }
    }
}
