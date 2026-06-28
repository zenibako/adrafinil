import AdrafinilShared
import AppKit
import Foundation

/// Hook install/inspect operations for the Agents settings tab and the installer's agent list.
/// Live wraps `HookInstaller` + `CLISymlinker`; previews inject canned install states.
@MainActor
protocol AgentHooksProviding {
    func detectedAgents() -> [AgentKind]
    func installState(for kind: AgentKind) -> HookInstallState
    func install(for kind: AgentKind) throws
    func uninstall(for kind: AgentKind) throws
    /// Reveals the agent's hook config (or its parent dir) in Finder.
    func revealConfig(for kind: AgentKind)

    // Explicit self-hold tools — a separate capability from hooks. Hooks track when an agent works;
    // self-hold tools let it deliberately keep sleep blocked past its turn, whether via MCP or a
    // native agent plugin surface.
    func selfHoldSupported(for kind: AgentKind) -> Bool
    func selfHoldState(for kind: AgentKind) -> HookInstallState
    func installSelfHold(for kind: AgentKind) throws
    func uninstallSelfHold(for kind: AgentKind) throws
}

@MainActor
struct LiveAgentHooksProvider: AgentHooksProviding {
    private var installer: HookInstaller {
        HookInstaller(cliPath: CLISymlinker.hookCLIPath)
    }

    func detectedAgents() -> [AgentKind] {
        HookInstaller.detectedAgents()
    }
    func installState(for kind: AgentKind) -> HookInstallState {
        installer.installState(for: kind)
    }
    func install(for kind: AgentKind) throws {
        _ = try installer.install(for: kind, dryRun: false)
    }
    func uninstall(for kind: AgentKind) throws {
        try installer.uninstall(for: kind)
    }

    func selfHoldSupported(for kind: AgentKind) -> Bool {
        installer.supportsSelfHoldTools(for: kind)
    }
    func selfHoldState(for kind: AgentKind) -> HookInstallState {
        installer.selfHoldToolsState(for: kind)
    }
    func installSelfHold(for kind: AgentKind) throws {
        try installer.installSelfHoldTools(for: kind)
    }
    func uninstallSelfHold(for kind: AgentKind) throws {
        try installer.uninstallSelfHoldTools(for: kind)
    }

    func revealConfig(for kind: AgentKind) {
        // The path comes from the integration itself, so this can't drift from where the
        // installer actually writes.
        let fm = FileManager.default
        let path = installer.configPath(for: kind)
        if fm.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return
        }
        let dir = (path as NSString).deletingLastPathComponent
        if fm.fileExists(atPath: dir) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: dir)])
        }
    }
}

#if DEBUG
    /// A canned `AgentHooksProviding` for previews/gallery. Toggling install just flips the in-memory
    /// state so the row's chip updates live.
    @MainActor
    final class PreviewAgentHooksProvider: AgentHooksProviding {
        private var states: [(kind: AgentKind, state: HookInstallState)]
        /// Self-hold tool state per agent, mirroring the live installer's separate capability.
        private var selfHoldStates: [AgentKind: HookInstallState] = [
            .claudeCode: .installed,
            .openCode: .installed,
            .geminiCLI: .notInstalled,
        ]
        /// Agents the preview reports as self-hold capable.
        private let selfHoldCapable: Set<AgentKind> = [.claudeCode, .openCode]

        init(_ states: [(AgentKind, HookInstallState)] = PreviewAgentHooksProvider.defaultStates) {
            self.states = states.map { (kind: $0.0, state: $0.1) }
        }

        static let defaultStates: [(AgentKind, HookInstallState)] = [
            (.claudeCode, .installed),
            (.codex, .installed),
            (.cursor, .notInstalled),
            (.geminiCLI, .modifiedExternally),
            (.aider, .notInstalled),
        ]

        func detectedAgents() -> [AgentKind] {
            states.map(\.kind)
        }
        func installState(for kind: AgentKind) -> HookInstallState {
            states.first { $0.kind == kind }?.state ?? .notInstalled
        }
        func install(for kind: AgentKind) throws {
            setState(.installed, for: kind)
        }
        func uninstall(for kind: AgentKind) throws {
            setState(.notInstalled, for: kind)
        }
        func revealConfig(for _: AgentKind) {}

        func selfHoldSupported(for kind: AgentKind) -> Bool {
            selfHoldCapable.contains(kind)
        }
        func selfHoldState(for kind: AgentKind) -> HookInstallState {
            selfHoldStates[kind] ?? .notInstalled
        }
        func installSelfHold(for kind: AgentKind) throws {
            selfHoldStates[kind] = .installed
        }
        func uninstallSelfHold(for kind: AgentKind) throws {
            selfHoldStates[kind] = .notInstalled
        }

        private func setState(_ state: HookInstallState, for kind: AgentKind) {
            if let i = states.firstIndex(where: { $0.kind == kind }) { states[i].state = state }
        }
    }
#endif
