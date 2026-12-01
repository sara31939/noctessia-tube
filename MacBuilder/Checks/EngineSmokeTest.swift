import Foundation

@main
struct EngineSmokeTest {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let base = folder.appendingPathComponent("Base with spaces.ipa")
        let original = try Data(contentsOf: base)
        let package = folder.appendingPathComponent("ytlite.deb")
        let output = folder.appendingPathComponent("Noctessia Tube.ipa")
        let request = BuildRequest(base: base, packages: [package], output: output,
                                   displayName: "テスト アプリ", bundleID: "space.noctessia.test")
        let engine = BuilderEngine()
        try engine.build(request, using: folder.appendingPathComponent("mock-cyan"))
        let built = try Data(contentsOf: output)
        precondition(built == original)
        let alreadyPatched = BuildRequest(base: folder.appendingPathComponent("Patched.ipa"),
                                          packages: [package], output: output)
        do {
            try engine.build(alreadyPatched, using: folder.appendingPathComponent("failing-cyan"))
            preconditionFailure("Builder must reject a base that already contains YTLite")
        } catch {
            precondition(error.localizedDescription.contains("すでに YTLite が入っています"))
        }
        do {
            try engine.build(request, using: folder.appendingPathComponent("failing-cyan"))
            preconditionFailure("A failed subprocess must not report success")
        } catch {
            precondition(error.localizedDescription.contains("fixture failure"))
        }
        let preserved = try Data(contentsOf: output)
        precondition(preserved == built)
        let sameFile = BuildRequest(base: base, packages: [package], output: base)
        do {
            try engine.build(sameFile, using: folder.appendingPathComponent("mock-cyan"))
            preconditionFailure("Output must never replace the input")
        } catch {
            precondition(error.localizedDescription.contains("別の保存先"))
        }
        let input = try Data(contentsOf: base)
        precondition(input == original)
        print("Verified arguments, local IPA output, and input/output protection.")
    }
}
