import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct NoctessiaBuilderApp: App {
    var body: some Scene {
        Window("Noctessia Tube Builder", id: "builder") {
            BuilderView()
        }
        .defaultSize(width: 660, height: 560)
    }
}

@MainActor
struct BuilderView: View {
    @State private var base: URL?
    @State private var packages: [URL] = []
    @State private var cyan = BuilderEngine().tool("cyan")
    @State private var displayName = ""
    @State private var bundleID = ""
    @State private var busy: String?
    @State private var result: URL?
    @State private var failure: String?

    private let engine = BuilderEngine()
    private let buildURL = URL(string: "https://github.com/sara31939/noctessia-tube/actions/workflows/build.yml")!
    private let pipxURL = URL(string: "https://pipx.pypa.io/stable/installation/")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                VStack(alignment: .leading, spacing: 15) {
                    fileRow("ベース IPA", symbol: "shippingbox", names: base.map { [$0.lastPathComponent] } ?? [],
                            hint: "手元の .ipa ファイル", action: chooseBase)
                    Divider()
                    fileRow("拡張パッケージ", symbol: "puzzlepiece.extension", names: packages.map(\.lastPathComponent),
                            hint: "ytlite.deb と、必要な追加の .deb", action: choosePackages)
                    Link("GitHub Actions で拡張パッケージを入手", destination: buildURL)
                        .font(.callout)
                        .padding(.leading, 32)
                }
                .padding(18)
                .background(.background, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))

                DisclosureGroup("アプリ名・Bundle ID（任意）") {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("アプリ名", text: $displayName, prompt: Text("ベース IPA の設定を使用"))
                        TextField("Bundle ID", text: $bundleID, prompt: Text("ベース IPA の設定を使用"))
                    }
                    .textFieldStyle(.roundedBorder)
                    .padding(.top, 10)
                }
                .disabled(busy != nil)

                tools
                Divider()
                footer
            }
            .padding(24)
        }
        .frame(minWidth: 520, minHeight: 420)
        .tint(.purple)
    }

    private var header: some View {
        HStack(spacing: 13) {
            Image(systemName: "hammer.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(.purple.gradient, in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Noctessia Tube Builder").font(.title2.weight(.semibold))
                Text("選択したファイルを使い、この Mac に IPA を保存します。")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func fileRow(_ title: String, symbol: String, names: [String], hint: String,
                         action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(.purple)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.medium)
                Text(names.isEmpty ? hint : names.joined(separator: "\n"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }
            Spacer()
            Button("選択…", action: action)
                .accessibilityLabel("\(title)を選択")
                .disabled(busy != nil)
        }
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(cyan == nil ? "Cyan のセットアップが必要" : "Cyan を使用できます",
                      systemImage: cyan == nil ? "wrench.adjustable" : "checkmark.circle")
                    .foregroundStyle(cyan == nil ? Color.secondary : Color.green)
                Spacer()
                if cyan == nil {
                    if engine.tool("pipx") != nil {
                        Button("Cyan をインストール") { install() }
                    } else {
                        Link("pipx のインストール手順", destination: pipxURL)
                    }
                    Button("再検出") { cyan = engine.tool("cyan") }
                }
            }
            if cyan == nil && engine.tool("pipx") == nil {
                Text("Homebrew をお使いの場合は、ターミナルで \(BuilderEngine.setupCommand) を実行します。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(busy != nil)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let failure {
                if failure.contains("\n") {
                    DisclosureGroup("エラーの詳細") {
                        Text(failure)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    }
                    .foregroundStyle(.red)
                } else {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                }
            }
            HStack {
                if let busy {
                    ProgressView().controlSize(.small)
                    Text(busy).foregroundStyle(.secondary)
                } else if let result {
                    Label("保存しました", systemImage: "checkmark.circle").foregroundStyle(.green)
                    Button("Finder に表示") { NSWorkspace.shared.activateFileViewerSelecting([result]) }
                }
                Spacer()
                Button("IPA をビルド…", action: chooseOutput)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(base == nil || packages.isEmpty || cyan == nil || busy != nil)
            }
        }
    }

    private func chooseBase() {
        if let selection = openFiles("ベース IPA を選択", extension: "ipa", multiple: false).first {
            base = selection
            clearResult()
        }
    }

    private func choosePackages() {
        let selection = openFiles("拡張 .deb を選択", extension: "deb", multiple: true)
        if !selection.isEmpty {
            packages = selection
            clearResult()
        }
    }

    private func openFiles(_ title: String, extension ext: String, multiple: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = multiple
        return panel.runModal() == .OK ? panel.urls : []
    }

    private func clearResult() {
        result = nil
        failure = nil
    }

    private func install() {
        clearResult()
        busy = "Cyan をインストール中…"
        let engine = engine
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try engine.installCyan() }.value
                cyan = engine.tool("cyan")
            } catch {
                failure = error.localizedDescription
            }
            busy = nil
        }
    }

    private func chooseOutput() {
        guard let base, let cyan else { return }
        let panel = NSSavePanel()
        panel.title = "IPA の保存先"
        panel.nameFieldStringValue = "NoctessiaTube.ipa"
        panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        clearResult()
        busy = "IPA をビルド中…"
        let request = BuildRequest(base: base, packages: packages, output: destination,
                                   displayName: displayName, bundleID: bundleID)
        let engine = engine
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try engine.build(request, using: cyan)
                }.value
                result = destination
            } catch {
                failure = error.localizedDescription
            }
            busy = nil
        }
    }
}
