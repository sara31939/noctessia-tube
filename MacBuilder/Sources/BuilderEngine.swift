import Foundation

enum BuildError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): return message
        }
    }
}

struct BuildRequest: Sendable {
    let base: URL
    let packages: [URL]
    let output: URL
    var displayName = ""
    var bundleID = ""
}

struct BuilderEngine: Sendable {
    static let setupCommand = "brew install pipx"
    static let cyanSource = "https://github.com/asdfzxcvbn/pyzule-rw/archive/740d3716dcd98c20c000f12cdb88f1f0b2a533a4.zip"

    private var fileManager: FileManager { .default }
    private var searchPaths: [String] {
        let home = fileManager.homeDirectoryForCurrentUser
        let environment = ProcessInfo.processInfo.environment
        return [
            environment["PIPX_BIN_DIR"] ?? home.appendingPathComponent(".local/bin").path,
            home.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
        ] + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
    }

    func tool(_ name: String) -> URL? {
        searchPaths.lazy
            .map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { fileManager.isExecutableFile(atPath: $0.path) }
    }

    func installCyan() throws {
        guard let pipx = tool("pipx") else {
            throw BuildError.message("先に pipx をインストールしてください。")
        }
        let directory = try temporaryDirectory(in: fileManager.temporaryDirectory)
        defer { try? fileManager.removeItem(at: directory) }
        try run(pipx, ["install", Self.cyanSource], log: directory.appendingPathComponent("setup.log"))
        guard tool("cyan") != nil else {
            throw BuildError.message("Cyan が見つかりません。ターミナルで pipx list を確認してください。")
        }
    }

    func build(_ request: BuildRequest, using cyan: URL) throws {
        guard request.base.pathExtension.lowercased() == "ipa",
              !request.packages.isEmpty,
              request.packages.allSatisfy({ $0.pathExtension.lowercased() == "deb" }),
              request.output.pathExtension.lowercased() == "ipa" else {
            throw BuildError.message("ベース IPA、拡張 .deb、出力先の IPA を指定してください。")
        }
        let sources = [request.base] + request.packages
        let output = request.output
        guard !sources.contains(where: { sameFile($0, output) }) else {
            throw BuildError.message("入力ファイルとは別の保存先を選んでください。")
        }
        let bundleID = request.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard bundleID.isEmpty || bundleID.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil else {
            throw BuildError.message("Bundle ID は com.example.app のように入力してください。")
        }

        // Stage on the output volume so a failed build leaves any existing file intact.
        let directory = try temporaryDirectory(in: output.deletingLastPathComponent())
        defer { try? fileManager.removeItem(at: directory) }
        let log = directory.appendingPathComponent("build.log")
        let staged = directory.appendingPathComponent("output.ipa")
        let baseContainsYTLite = try verifyIPA(request.base, log: log, invalid: "ベース IPA を開けません。")
        guard !baseContainsYTLite else {
            throw BuildError.message("この IPA にはすでに YTLite が入っています。拡張を組み込む前のベース IPA を選んでください。")
        }
        let normalizedBase = try inputForCyan(request.base, in: directory)
        let normalizedPackages = try request.packages.map { try inputForCyan($0, in: directory) }
        guard Set(normalizedPackages.map(\.lastPathComponent)).count == normalizedPackages.count else {
            throw BuildError.message("同じファイル名の .deb が複数あります。ファイル名を区別してください。")
        }
        let privacy = directory.appendingPathComponent("download-privacy.plist")
        let descriptions = ["NSPhotoLibraryAddUsageDescription": "Save downloaded videos to Photos."]
        try PropertyListSerialization.data(fromPropertyList: descriptions, format: .xml, options: 0).write(to: privacy)
        var arguments = ["-i", normalizedBase.path, "-o", staged.path, "-u", "-w", "-e", "-l", privacy.path]
        let displayName = request.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !displayName.isEmpty { arguments += ["-n=\(displayName)"] }
        if !bundleID.isEmpty { arguments += ["-b", bundleID] }
        arguments.append("-f")
        arguments += normalizedPackages.map(\.path)
        try run(cyan, arguments, log: log)
        _ = try verifyIPA(staged, log: log, invalid: "有効な IPA が生成されませんでした。")

        // Recheck after the subprocess in case the output was replaced during the build.
        guard !sources.contains(where: { sameFile($0, output) }) else {
            throw BuildError.message("保存先が入力ファイルと同じになりました。")
        }
        if fileManager.fileExists(atPath: output.path) {
            _ = try fileManager.replaceItemAt(output, withItemAt: staged)
        } else {
            try fileManager.moveItem(at: staged, to: output)
        }
    }

    private func inputForCyan(_ original: URL, in directory: URL) throws -> URL {
        let ext = original.pathExtension.lowercased()
        let isPackage = ext == "deb"
        let hasDifferentTargetName = original.resolvingSymlinksInPath().lastPathComponent != original.lastPathComponent
        guard original.pathExtension != ext || (isPackage && hasDifferentTargetName) else { return original }
        let aliases = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: aliases, withIntermediateDirectories: false)
        let alias = aliases.appendingPathComponent(original.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(ext)
        if isPackage {
            // Cyan resolves package symlinks but still expects the name passed to -f.
            try fileManager.copyItem(at: original.resolvingSymlinksInPath(), to: alias)
        } else {
            try fileManager.createSymbolicLink(at: alias, withDestinationURL: original)
        }
        return alias
    }

    private func sameFile(_ first: URL, _ second: URL) -> Bool {
        if first.standardizedFileURL.resolvingSymlinksInPath().path ==
            second.standardizedFileURL.resolvingSymlinksInPath().path { return true }
        let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let firstID = try? first.resourceValues(forKeys: keys).fileResourceIdentifier as? NSObject,
              let secondID = try? second.resourceValues(forKeys: keys).fileResourceIdentifier as? NSObject else {
            return false
        }
        return firstID.isEqual(secondID)
    }

    private func temporaryDirectory(in parent: URL) throws -> URL {
        let folder = parent.appendingPathComponent(".noctessia-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
        return folder
    }

    private func verifyIPA(_ url: URL, log: URL, invalid: String) throws -> Bool {
        let unzip = URL(fileURLWithPath: "/usr/bin/unzip")
        do {
            try run(unzip, ["-Z1", url.path], log: log)
        } catch {
            throw BuildError.message("\(invalid)\n\n\(error.localizedDescription)")
        }
        let entries = String(decoding: try Data(contentsOf: log), as: UTF8.self).split(whereSeparator: \.isNewline)
        guard let infoPlist = entries.first(where: {
            $0.range(of: #"^Payload/[^/]+\.app/Info\.plist$"#, options: .regularExpression) != nil
        }) else {
            throw BuildError.message(invalid)
        }
        let bundlePath = infoPlist.dropLast("/Info.plist".count)
        return entries.contains("\(bundlePath)/Frameworks/YTLite.dylib"[...]) ||
            entries.contains("\(bundlePath)/YTLite.dylib"[...])
    }

    private func run(_ executable: URL, _ arguments: [String], log: URL) throws {
        try Data().write(to: log)
        let writer = try FileHandle(forWritingTo: log)
        defer { try? writer.close() }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = log.deletingLastPathComponent()
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPaths.joined(separator: ":")
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = writer
        process.standardError = writer
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let reader = try FileHandle(forReadingFrom: log)
            defer { try? reader.close() }
            let length = try reader.seekToEnd()
            try reader.seek(toOffset: length > 8192 ? length - 8192 : 0)
            let detail = String(decoding: try reader.readToEnd() ?? Data(), as: UTF8.self)
            throw BuildError.message(detail.isEmpty ? "処理に失敗しました (\(process.terminationStatus))。" : detail)
        }
    }
}
