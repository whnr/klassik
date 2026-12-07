import SwiftUI
import UniformTypeIdentifiers

/// The bytes of a data file, for the system file dialogs.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [BackupCoding.contentType] }

    let data: Data

    init(_ file: Backup) throws {
        data = try file.encoded()
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The state of the system dialogs that write and read one data file, and the notice of their result.
struct DataFileTransfer {
    struct Notice {
        let title: String
        let message: String
    }

    var document: BackupDocument?
    var filename = ""
    var isExporting = false
    var isImporting = false
    var notice: Notice?

    mutating func export(_ file: Backup) {
        do {
            document = try BackupDocument(file)
            filename = file.filename
            isExporting = true
        } catch {
            fail(L("Export Failed"), error)
        }
    }

    mutating func fail(_ title: String, _ error: any Error) {
        notice = Notice(title: title, message: error.localizedDescription)
    }
}

extension View {
    /// The system dialogs of a data file. `opened` reads the picked file and returns the notice of its result. When
    /// it throws, the notice says why, under `failure`.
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
            .fileExporter(
                isPresented: $transfer.isExporting, document: transfer.document,
                contentType: BackupCoding.contentType, defaultFilename: transfer.filename
            ) { result in
                if case .failure(let error) = result, !Self.isCancel(error) {
                    transfer.fail(L("Export Failed"), error)
                }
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

extension Backup {
    /// "Notes – Ludwig van Beethoven – Symphony No. 5 – Kleiber conducts Beethoven", or "Klassik Backup 2026-12-03".
    /// The file name extension comes from the content type.
    var filename: String {
        let parts: [String]
        switch scope {
        case .notes:
            let recording = recordings?.first
            parts = [L("Notes"), recording?.work?.composer, recording?.work?.title, recording?.album]
                .compactMap { $0 }.filter { !$0.isEmpty }
        case .device:
            parts = [L("Klassik Backup"), exported.formatted(.iso8601.year().month().day())]
        }
        // A slash or a colon would end the name early in the Files app.
        return parts.joined(separator: " – ").map { "/:".contains($0) ? "-" : String($0) }.joined()
    }
}

extension Backup.Report {
    /// The result of an import, one plain sentence for each kind of note.
    var lines: String {
        var lines = [L("%lld notes added.", count: added)]
        if updated > 0 { lines.append(L("%lld notes updated.", count: updated)) }
        if skipped > 0 { lines.append(L("%lld notes were already here.", count: skipped)) }
        if unplaced > 0 {
            lines.append(L("%lld notes wait until their recording is on this server.", count: unplaced))
        }
        if dropped > 0 {
            lines.append(L("%lld notes were left out: their movement is not on the recording.", count: dropped))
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
                "The backup from \(file.exported.localized(date: .long, time: .shortened)) adds its listening notes, favourite works and recent searches, and replaces the Library rows and the settings."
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
