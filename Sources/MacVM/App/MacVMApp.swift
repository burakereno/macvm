import SwiftUI
import MacVMCore
import MacVMUI
import MacVMUpdate

@main
struct MacVMApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var library = LibraryStore()
    @State private var updater = UpdateChecker(currentVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.0")
    @State private var updateInstaller = UpdateInstaller()
    @AppStorage("automaticallyCheckForUpdates") private var automaticallyCheckForUpdates = true
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.findMachine) private var findMachine

    var body: some Scene {
        Window("MacVM", id: "library") {
            LibraryView(library: library, updater: updater)
                .tint(.orange)
                .onOpenURL { library.importMachine(at: $0) }
                .task {
                    confirmUpdateLaunch()
                    while !Task.isCancelled {
                        if automaticallyCheckForUpdates { await updater.check(manual: false) }
                        try? await Task.sleep(for: .seconds(21_600))
                    }
                }
        }
        .defaultSize(width: 900, height: 650)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(after: .textEditing) {
                Button("Find a Machine") { findMachine?() }
                    .keyboardShortcut("f")
                    .disabled(findMachine == nil)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { openWindow(id: "updates"); Task { await updater.check(manual: true) } }
                    .disabled(updater.isChecking || updateInstaller.isWorking)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Virtual Machine…") { library.showCreate = true }.keyboardShortcut("n")
                Button("Add Existing Machine…") { library.importMachine() }.keyboardShortcut("o")
            }
            CommandMenu("Virtual Machine") {
                Button("Start / Pause / Resume") {
                    if let entry = library.entries.first(where: { $0.id == library.selectedID }) { library.primaryAction(entry) }
                }.keyboardShortcut("r").disabled(library.selectedID == nil)
                Button("Show Machine") {
                    if let entry = library.entries.first(where: { $0.id == library.selectedID }) { library.start(entry) }
                }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(library.selectedID == nil)
                Divider()
                Button("Guest Tools…") { openWindow(id: "guest-tools") }
                Button("Refresh Library") { library.refresh() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
        Settings {
            SettingsView(library: library).tint(.orange)
        }
        Window("MacVM Updates", id: "updates") {
            UpdateView(checker: updater, installer: updateInstaller, library: library)
                .padding(28).tint(.orange)
        }.defaultSize(width: 460, height: 320)
        Window("Guest Tools", id: "guest-tools") {
            ScrollView { GuestToolsView().padding(28) }
                .frame(minWidth: 540, minHeight: 500).tint(.orange)
        }.defaultSize(width: 600, height: 720)
    }
    // Older installers pass the receipt path. Only accept our own temporary directory.
    private static func updateID(_ argument: String) -> UUID? {
        if let id = UUID(uuidString: argument) { return id }
        let marker = URL(fileURLWithPath: argument).standardizedFileURL
        let directory = marker.deletingLastPathComponent()
        let prefix = "MacVM-update-"
        guard marker.lastPathComponent == "started", directory.lastPathComponent.hasPrefix(prefix),
              directory.deletingLastPathComponent().resolvingSymlinksInPath().path ==
              FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path else { return nil }
        return UUID(uuidString: String(directory.lastPathComponent.dropFirst(prefix.count)))
    }

    private func confirmUpdateLaunch() {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--macvm-update-confirm"), args.indices.contains(index + 1),
              let nonce = Self.updateID(args[index + 1]),
              let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacVM-update-" + nonce.uuidString)
        let fields = [nonce.uuidString, version, Bundle.main.bundleURL.resolvingSymlinksInPath().path, String(getpid())]
        let receipt = Data((fields.joined(separator: "\n") + "\n").utf8)
        try? receipt.write(to: directory.appendingPathComponent("started"), options: .withoutOverwriting)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
