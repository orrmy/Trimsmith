import Foundation

/// The edits whose changes require saving; routine playback and selection do not dirty a project.
struct ProjectEdits: Codable, Equatable {
    var cutPoints: [CutPoint]
    var mode: ExportMode
    var exportSettings: [String: ExportSettings]
}

/// Versioned metadata stored beside an exact copy of the prepared video in a project package.
struct EditingProject: Codable {
    var version = 1
    let originalSource: URL
    let duration: Double
    let edits: ProjectEdits
    let position: Double
    let speedIndex: Int
    let selectedCutID: UUID?
    let selectedSegmentID: UUID?
    let importDescription: String

    /// Reads only the known metadata filename and rejects invalid edits before touching the session.
    static func read(from url: URL) throws -> EditingProject {
        let project = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url.appendingPathComponent("Project.json")))
        guard project.version == 1 else {
            throw MediaError(message: "This project uses a newer or unsupported Trimsmith project format.")
        }
        guard project.originalSource.isFileURL, project.duration.isFinite, project.duration > 0,
              project.position.isFinite, (0...project.duration).contains(project.position),
              (0..<5).contains(project.speedIndex),
              Set(project.edits.cutPoints.map(\.id)).count == project.edits.cutPoints.count,
              project.edits.cutPoints.allSatisfy({ $0.time.isFinite && (0...project.duration).contains($0.time) }),
              project.edits.exportSettings.allSatisfy({ key, value in
                  ExportMode(rawValue: key) != nil && (0...51).contains(value.crf) &&
                  (value.codec.tunes.isEmpty || value.codec.tunes.contains(value.tune))
              }) else {
            throw MediaError(message: "This project contains invalid editing settings and cannot be opened.")
        }
        return project
    }

    /// Stages both files beside the destination, publishing only a complete project after copying.
    func write(to destination: URL, media: URL) throws {
        let manager = FileManager.default
        let stage = destination.deletingLastPathComponent().appendingPathComponent(".Trimsmith-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        try manager.copyItem(at: media, to: stage.appendingPathComponent("Media.mov"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: stage.appendingPathComponent("Project.json"), options: .atomic)
        if manager.fileExists(atPath: destination.path) {
            // Never replace an arbitrary directory simply because it has our extension.
            _ = try Self.read(from: destination)
            _ = try manager.replaceItemAt(destination, withItemAt: stage)
        } else {
            try manager.moveItem(at: stage, to: destination)
        }
    }
}
