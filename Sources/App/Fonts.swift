// <module id="App.Fonts" version="1.1.0" domain="DOM-UI" layer="LAY-UI">
//   <purpose>Registers and vends the bundled Doto and JetBrains Mono fonts.</purpose>
//   <context>Fonts are copied into Contents/Resources by the build script; in development they are found next to the sources.</context>
//   <map>
//     <symbol name="AppFonts">The app's typefaces, and where they come from</symbol>
//   </map>
//   <changes>[v1.0.0 — GRACE 7 port 2026-12-15: header added] [v1.1.0 — dev font lookup walks up from the executable instead of #filePath]</changes>
// </module>

import SwiftUI
import CoreText

/// The app's typefaces, and where they come from.
///
/// Two roles, following the design notes the redesign was built on:
/// - **Dot-matrix (Doto)** for titles, numbers and display readouts — never for running text,
///   which a dot face makes hard to read.
/// - **JetBrains Mono** for everything else — labels, fields, part markings — as in probe 03.
///
/// Both ship under the SIL Open Font License (`Resources/Fonts/*-OFL.txt`, bundled alongside).
enum AppFonts {

    /// Registers the bundled fonts for this process. Safe to call more than once.
    ///
    /// Looks in the app bundle first, then next to the source tree. The second location is what
    /// makes `swift run` and the `--render-mockup` / `--render-window` diagnostics pick the font
    /// up: SwiftPM-processed resources would land in a sidecar bundle at the `.app` root, which
    /// code signing rejects, so fonts are copied into `Contents/Resources` by the build script
    /// instead and found this way during development.
    static func register() {
        guard !registered else { return }
        registered = true
        dotAvailable = registerFirst("Doto.ttf")
        monoAvailable = registerFirst("JetBrainsMono.ttf")
        if !dotAvailable || !monoAvailable {
            print("[AppFonts] bundled fonts missing — falling back to system monospaced")
        }
    }

    private static func registerFirst(_ file: String) -> Bool {
        for url in candidateURLs(for: file) where FileManager.default.fileExists(atPath: url.path) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            return true
        }
        return false
    }

    /// Dot-matrix face at `size`, falling back to monospaced so the layout holds without it.
    static func dot(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        dotAvailable
            ? .custom("Doto", size: size).weight(weight)
            : .system(size: size, weight: weight, design: .monospaced)
    }

    /// Monospaced label face — use with capitals and a little tracking.
    static func label(_ size: CGFloat = 10, weight: Font.Weight = .semibold) -> Font {
        monoAvailable
            ? .custom("JetBrains Mono", size: size).weight(weight)
            : .system(size: size, weight: weight, design: .monospaced)
    }

    /// Body text in fields and descriptions: the label face, not capitalised.
    static func mono(_ size: CGFloat = 11, weight: Font.Weight = .regular) -> Font {
        label(size, weight: weight)
    }

    private static var registered = false
    private static var monoAvailable = false
    private static var dotAvailable = false

    private static func candidateURLs(for file: String) -> [URL] {
        var urls: [URL] = []
        if let bundled = Bundle.main.url(forResource: (file as NSString).deletingPathExtension,
                                         withExtension: (file as NSString).pathExtension) {
            urls.append(bundled)
        }
        // Development (swift run, the --render-* diagnostics): walk up from the executable in
        // .build/<triple>/<config>/ and from the working directory to the repo's Resources/Fonts.
        // Not #filePath: that baked the builder's absolute source path, user name included, into
        // every release binary.
        var dirs = [URL(fileURLWithPath: FileManager.default.currentDirectoryPath)]
        var dir = Bundle.main.executableURL?.deletingLastPathComponent()
        for _ in 0..<5 {
            guard let d = dir else { break }
            dirs.append(d)
            dir = d.deletingLastPathComponent()
        }
        urls += dirs.map { $0.appendingPathComponent("Resources/Fonts/\(file)") }
        return urls
    }
}
