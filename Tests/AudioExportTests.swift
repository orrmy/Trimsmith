import Foundation

/// Checks unchanged audio payloads and independently anchored joins in frame-exact video exports.
@main
struct AudioExportTests {
    /// Reads one encoded stream's packet payloads without decoding or re-encoding them.
    static func payload(_ url: URL, audio: Int, tools: Toolchain) async throws -> Data {
        try await Command().run(tools.ffmpeg, ["-v", "error", "-i", url.path, "-map", "0:a:\(audio)", "-c", "copy", "-f", "data", "pipe:1"])
    }
    /// Reads packet presentation timestamps to detect accumulated gaps or offsets at joins.
    static func times(_ url: URL, audio: Int, tools: Toolchain) async throws -> [Double] {
        let data = try await Command().run(tools.ffprobe, ["-v", "error", "-select_streams", "a:\(audio)", "-show_packets",
            "-show_entries", "packet=pts_time", "-of", "json", url.path])
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return (json["packets"] as? [[String: Any]] ?? []).compactMap { Double($0["pts_time"] as? String ?? "") }
    }
    /// Reads audio codec identities after muxing, independently of the export implementation.
    static func codecs(_ url: URL, tools: Toolchain) async throws -> [String] {
        let data = try await Command().run(tools.ffprobe, ["-v", "error", "-show_streams", "-of", "json", url.path])
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return AudioTrack.all(in: json["streams"] as? [[String: Any]] ?? []).map(\.codec)
    }
    /// Exercises common preserved codecs, many non-keyframe cuts, explicit re-encoding, and old projects.
    static func main() async throws {
        let tools = try Toolchain.testing()
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let source = root.appendingPathComponent("copy-audio-source.mov")
        let expectedCodecs = ["aac", "ac3", "eac3", "alac", "pcm_s24le"]
        var args = ["-v", "error", "-y", "-i", root.appendingPathComponent("fixture.mp4").path, "-map", "0:v:0"]
        for _ in expectedCodecs { args += ["-map", "0:a:0"] }
        args += ["-c:v", "copy"]
        for (index, codec) in expectedCodecs.enumerated() { args += ["-c:a:\(index)", codec] }
        _ = try await Command().run(tools.ffmpeg, args + [source.path])
        let clips = (0..<24).map { index -> Clip in
            let start = Double(index) * 0.28 + 0.003
            return Clip(start: start, end: start + 0.121)
        }
        let work = root.appendingPathComponent("audio-copy-check-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let output = work.appendingPathComponent("encoded.mov")
        let settings = ExportSettings.defaults(for: ExportCodec.h264)
        precondition(!settings.exactAudio)
        try await MediaEngine.exportEncoded(source: source, clips: clips, staged: output, work: work, tools: tools, settings: settings) { _, _ in }
        let outputCodecs = try await codecs(output, tools: tools)
        precondition(outputCodecs == expectedCodecs, "All original audio codecs must survive exact-video export")
        let manifest = try String(contentsOf: work.appendingPathComponent("audio.ffconcat"), encoding: .utf8)
        let durations = manifest.components(separatedBy: .newlines).filter { $0.hasPrefix("duration ") }.map { Double($0.dropFirst(9))! }
        /// Verifies actual encoded frame timestamps against the same independently anchored edit timeline.
        func checkVideoTimeline(source: URL, output: URL, clips: [Clip], durations: [Double]) async throws {
            let sourceIndex = try await MediaEngine.index(source: source, tools: tools)
            let outputIndex = try await MediaEngine.index(source: output, tools: tools)
            var expected: [Double] = []
            var offset = 0.0
            for (index, clip) in clips.enumerated() {
                let frames = sourceIndex.packetTimes.filter { $0 >= clip.start && $0 < clip.end }
                if let first = frames.first { expected += frames.map { $0 - first + offset } }
                offset += durations[index]
            }
            precondition(expected.count == outputIndex.packetTimes.count, "Audio copying must not change the selected video frames")
            precondition(zip(expected, outputIndex.packetTimes).allSatisfy { abs($0 - $1) < 0.002 },
                         "Video and copied audio must share the same segment anchors without accumulated drift")
        }
        try await checkVideoTimeline(source: source, output: output, clips: clips, durations: durations)
        for track in expectedCodecs.indices {
            var expectedBytes = Data()
            var expectedTimes: [Double] = []
            var offset = 0.0
            for segment in clips.indices {
                let part = work.appendingPathComponent("audio-\(segment).mov")
                let bytes = try await payload(part, audio: track, tools: tools)
                expectedBytes.append(bytes)
                if track == 0 {
                    let pts = try await times(part, audio: track, tools: tools)
                    expectedTimes += pts.map { $0 + offset }
                }
                offset += durations[segment]
            }
            let actualBytes = try await payload(output, audio: track, tools: tools)
            precondition(actualBytes == expectedBytes, "Copied \(expectedCodecs[track]) payloads must remain byte-identical across muxing")
            if track == 0 {
                let actualTimes = try await times(output, audio: track, tools: tools)
                precondition(actualTimes.count == expectedTimes.count)
                precondition(zip(actualTimes, expectedTimes).allSatisfy { abs($0 - $1) < 0.002 },
                             "Audio packet timing must remain anchored after 24 cuts, without accumulated drift")
            }
        }
        let mp4Work = work.appendingPathComponent("mp4", isDirectory: true)
        try FileManager.default.createDirectory(at: mp4Work, withIntermediateDirectories: true)
        do {
            try await MediaEngine.exportEncoded(source: source, clips: [clips[0]], staged: mp4Work.appendingPathComponent("refused.mp4"),
                work: mp4Work, tools: tools, settings: settings) { _, _ in }
            fatalError("An incompatible PCM/MP4 copy must require an explicit choice")
        } catch let error as MediaError { precondition(error.message.contains("Choose MOV")) }
        let variable = work.appendingPathComponent("variable.mov")
        _ = try await Command().run(tools.ffmpeg, ["-v", "error", "-y", "-i", source.path,
            "-map", "0:v:0", "-map", "0:a:0", "-vf", "select=not(mod(n\\,4))+not(mod(n\\,11))", "-fps_mode", "vfr",
            "-c:v", "libx264", "-c:a", "copy", variable.path])
        let variableWork = work.appendingPathComponent("variable", isDirectory: true)
        try FileManager.default.createDirectory(at: variableWork, withIntermediateDirectories: true)
        let variableClips = [Clip(start: 0.03, end: 1.31), Clip(start: 2.12, end: 3.83), Clip(start: 5.01, end: 6.51)]
        let variableOutput = variableWork.appendingPathComponent("encoded.mov")
        try await MediaEngine.exportEncoded(source: variable, clips: variableClips, staged: variableOutput,
            work: variableWork, tools: tools, settings: settings) { _, _ in }
        let variableManifest = try String(contentsOf: variableWork.appendingPathComponent("audio.ffconcat"), encoding: .utf8)
        let variableDurations = variableManifest.components(separatedBy: .newlines).filter { $0.hasPrefix("duration ") }.map { Double($0.dropFirst(9))! }
        try await checkVideoTimeline(source: variable, output: variableOutput, clips: variableClips, durations: variableDurations)
        for codec in [ExportCodec.h264, .prores] {
            var exact = ExportSettings.defaults(for: codec)
            exact.exactAudio = true
            let exactWork = work.appendingPathComponent(codec == .h264 ? "exact-h264" : "exact-prores", isDirectory: true)
            try FileManager.default.createDirectory(at: exactWork, withIntermediateDirectories: true)
            let destination = exactWork.appendingPathComponent("exact.mov")
            try await MediaEngine.exportEncoded(source: source, clips: [clips[0]], staged: destination,
                work: exactWork, tools: tools, settings: exact) { _, _ in }
            let result = try await codecs(destination, tools: tools)
            precondition(result == Array(repeating: codec == .prores ? "pcm_s24le" : "aac", count: expectedCodecs.count),
                         "Explicit exact-audio mode must still support its advertised encoder policy")
        }
        let oldJSON = Data(#"{"codec":"H.264","crf":18,"tune":"","proResProfile":2}"#.utf8)
        let legacy = try JSONDecoder().decode(ExportSettings.self, from: oldJSON)
        precondition(!legacy.exactAudio, "Old projects must open with the new unchanged-audio default")
        print("PASS: AAC/AC-3/E-AC-3/ALAC/PCM copied payloads, 24 independently anchored audio joins, explicit AAC/PCM exact audio, early incompatible-container refusal, old project compatibility")
    }
}
