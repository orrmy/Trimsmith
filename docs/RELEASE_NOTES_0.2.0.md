Trimsmith 0.2.0 adds saved projects and safer exports, with more control over audio conversion.

- **Resume editing later:** Save Project (Command-S) stores your working video, cut points, export settings, playback position, and speed in a `.trimsmith` project. The original recording is not needed to reopen it. Opening another file, closing the window, or quitting asks about unsaved edits.
- **Recover completed exports:** If a network connection drops, a volume fills up, or saving is cancelled, the finished video stays on your Mac. Use File → Recover Completed Exports to retry or choose another destination, even after restarting Trimsmith, without encoding again.
- **Preserve audio by default:** Compatible audio tracks stay in their original format on import. Optional per-track AAC conversion is available in the import review. Frame-exact exports now copy audio by default; enable Exact audio cuts to re-encode for precise audio boundaries. Copied audio can have brief gaps, clicks, or small timing differences at joins.
- **Broader import support:** MPEG-2 video can be copied into the working MOV when Apple's player supports it. Files whose basic video specifications cannot be determined are reported as probably corrupted and rejected.
- **Mac interface fixes:** More reliable Dock/Finder file opening, close and quit confirmation, correctly aligned playback-speed labels, and export controls visible immediately when the save dialog opens.

Requires macOS 14 or later. The universal app supports Apple Silicon and Intel, is Developer ID-signed and notarized, and includes FFmpeg and ffprobe. Open the DMG and drag Trimsmith into Applications.

Projects include a copy of the prepared video and may be large. Trimsmith uses one editing window and exports selections in source order. Subtitles, EPG data, chapters, and extra video tracks are not preserved. Playback still depends on Apple's media frameworks, and damaged recordings may not play correctly.

The matching `tool-sources.tar.xz` asset contains sources and build materials for the bundled GPL tools. Original Trimsmith files are licensed under 0BSD. Verify downloads with `SHA256SUMS.txt`.
