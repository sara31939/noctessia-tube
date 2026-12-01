import AppKit

let appPath = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    .resolvingSymlinksInPath().standardizedFileURL
guard let bundleID = Bundle(url: appPath)?.bundleIdentifier else {
    fatalError("Cannot read the built app's bundle identifier: \(appPath.path)")
}

let deadline = Date().addingTimeInterval(15)
while Date() < deadline {
    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: {
        $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path == appPath.path &&
            $0.isFinishedLaunching && !$0.isTerminated
    }) {
        print("Noctessia Tube Builder started on \(ProcessInfo.processInfo.operatingSystemVersionString).")
        _ = app.terminate()
        exit(0)
    }
    RunLoop.current.run(until: Date().addingTimeInterval(0.25))
}
fatalError("The built app did not finish launching within 15 seconds.")
