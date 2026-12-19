import Foundation

/// A completed local export, with enough durable metadata to retry saving after restarting the app.
struct RecoverableExport: Identifiable {
    /// Only metadata is serialized; the enclosing directory is supplied by the recovery store.
    struct Details: Codable {
        let id: UUID
        let created: Date
        let fileExtension: String
        var destination: URL
        var reviewNotes: [String]
        let protectedURLs: [URL]
    }
    let directory: URL
    var details: Details
    var id: UUID { details.id }
    var destination: URL { details.destination }
    var url: URL { directory.appendingPathComponent("Completed." + details.fileExtension) }
    var preparingURL: URL { directory.appendingPathComponent("Preparing." + details.fileExtension) }
    var result: ExportResult { ExportResult(reviewNotes: details.reviewNotes) }

    /// Uses durable local storage; the explicit test override isolates generated exports from users.
    static func root() throws -> URL {
        if let path = ProcessInfo.processInfo.environment["TRIMSMITH_TEST_RECOVERY_DIRECTORY"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
            appropriateFor: nil, create: true).appendingPathComponent("Trimsmith/Completed Exports", isDirectory: true)
    }

    /// Reserves metadata before encoding, so a nearly full local disk cannot erase recovery information.
    static func create(destination: URL, protectedURLs: [URL]) throws -> Self {
        let id = UUID()
        let directory = try root().appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let item = Self(directory: directory, details: Details(id: id, created: Date(),
            fileExtension: destination.pathExtension.lowercased(), destination: destination,
            reviewNotes: ["The export was recovered after an interrupted save. Check playback, cuts, and audio sync before relying on it."],
            protectedURLs: protectedURLs))
        do { try item.writeMetadata() }
        catch { try? FileManager.default.removeItem(at: directory); throw error }
        return item
    }

    /// Atomically updates the small manifest without touching the completed video.
    func writeMetadata() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(details).write(to: directory.appendingPathComponent("Export.json"), options: .atomic)
    }

    /// Lists completed exports only, ignoring unfinished encodes and malformed manifests.
    static func pending() throws -> [Self] {
        let root = try root()
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).compactMap { directory in
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("Export.json")),
                  let details = try? JSONDecoder().decode(Details.self, from: data),
                  directory.lastPathComponent == details.id.uuidString,
                  ["mov", "mp4"].contains(details.fileExtension), details.destination.isFileURL else { return nil }
            let item = Self(directory: directory, details: details)
            guard let size = try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { return nil }
            return item
        }.sorted { $0.details.created < $1.details.created }
    }

    /// Protects original media, project packages, and the recovery copy from accidental replacement.
    func validateDestination(_ destination: URL) throws {
        guard destination.isFileURL, destination.pathExtension.lowercased() == details.fileExtension else {
            throw MediaError(message: "Keep the .\(details.fileExtension) format when saving this completed export. No encoding is needed.")
        }
        let target = destination.standardizedFileURL.resolvingSymlinksInPath().path
        for protected in details.protectedURLs + [directory] {
            let path = protected.standardizedFileURL.resolvingSymlinksInPath().path
            guard target != path, !target.hasPrefix(path + "/"), !path.hasPrefix(target + "/") else {
                throw MediaError(message: "Choose a location outside your original video, project package, and recovery folder.")
            }
        }
    }

    /// Deletes only this store-owned directory after a successful save or explicit user discard.
    func discard() throws {
        let expected = try Self.root().appendingPathComponent(id.uuidString, isDirectory: true)
        guard directory.standardizedFileURL == expected.standardizedFileURL else {
            throw MediaError(message: "The export recovery location is invalid. No files were removed.")
        }
        try FileManager.default.removeItem(at: directory)
    }
}

/// A failed or cancelled destination save whose completed local video remains available.
struct ExportSaveFailure: LocalizedError {
    let recovery: RecoverableExport
    let reason: String
    var errorDescription: String? {
        "The completed video could not be saved to the chosen location.\n\n" + reason +
        "\n\nTrimsmith kept the completed export locally. Use Recover Exports to retry or choose another location without encoding again. It will remain available after restarting Trimsmith."
    }
}
