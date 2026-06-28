import Foundation

/// Agent-facing capability for explicit, agent-initiated holds that outlive the current turn.
/// For some agents this is an MCP server registration; for others (OpenCode) it is native plugin
/// tooling. The installer/UI only care that the capability can be installed, removed, and inspected.
struct SelfHoldShape {
    let installImpl: (_ dryRun: Bool) throws -> HookInstaller.InstallResult
    let uninstallImpl: (_ dryRun: Bool) throws -> HookInstaller.InstallResult
    let stateImpl: () -> HookInstallState

    func install(dryRun: Bool) throws -> HookInstaller.InstallResult {
        try installImpl(dryRun)
    }

    func uninstall(dryRun: Bool) throws -> HookInstaller.InstallResult {
        try uninstallImpl(dryRun)
    }

    func installState() -> HookInstallState {
        stateImpl()
    }
}

extension SelfHoldShape {
    init(_ mcp: MCPServerShape) {
        installImpl = { try mcp.install(dryRun: $0) }
        uninstallImpl = { try mcp.uninstall(dryRun: $0) }
        stateImpl = { mcp.installState() }
    }
}
