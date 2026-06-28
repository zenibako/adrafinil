import Foundation

/// OpenCode: a TS plugin at `~/.config/opencode/plugins/adrafinil.ts`. Detected by the `opencode`
/// binary on PATH.
struct OpenCodeIntegration: AgentIntegration {
    let agent = AgentKind.openCode

    private func pluginRoot(_ ctx: HookContext) -> String {
        "\(ctx.homeRoot)/.config/opencode/plugins"
    }

    func isDetected(_: HookContext) -> Bool {
        binaryOnPath("opencode")
    }
    func primaryConfigPath(_ ctx: HookContext) -> String {
        "\(ctx.homeRoot)/.config/opencode/plugins/adrafinil.ts"
    }

    func install(_ ctx: HookContext, dryRun: Bool) throws -> HookInstaller.InstallResult {
        try plugin(ctx, includeSelfHoldTools: false).install(dryRun: dryRun)
    }

    func uninstall(_ ctx: HookContext, dryRun: Bool) throws -> HookInstaller.InstallResult {
        try plugin(ctx, includeSelfHoldTools: false).uninstall(dryRun: dryRun)
    }

    func installState(_ ctx: HookContext) -> HookInstallState {
        switch readPluginState(ctx) {
        case .missing:
            .notInstalled
        case .plain, .withSelfHold:
            .installed
        case .modified:
            .modifiedExternally
        }
    }

    func selfHoldShape(_ ctx: HookContext) -> SelfHoldShape? {
        SelfHoldShape(
            installImpl: { dryRun in
                try self.plugin(ctx, includeSelfHoldTools: true).install(dryRun: dryRun)
            },
            uninstallImpl: { dryRun in
                switch self.readPluginState(ctx) {
                case .missing, .plain:
                    return HookInstaller.InstallResult(summary: "nothing to remove", diff: "(unchanged)")
                case .withSelfHold, .modified:
                    return try self.plugin(ctx, includeSelfHoldTools: false).install(dryRun: dryRun)
                }
            },
            stateImpl: {
                switch self.readPluginState(ctx) {
                case .missing, .plain:
                    .notInstalled
                case .withSelfHold:
                    .installed
                case .modified:
                    .modifiedExternally
                }
            },
        )
    }

    private func plugin(_ ctx: HookContext, includeSelfHoldTools: Bool) -> FilePlugin {
        FilePlugin(
            pluginRoot: pluginRoot(ctx),
            fileName: "adrafinil.ts",
            content: { Self.pluginTS(cliPath: ctx.cliPath, includeSelfHoldTools: includeSelfHoldTools) },
            installSummary: "wrote OpenCode plugin",
        )
    }

    private enum PluginState {
        case missing
        case plain
        case withSelfHold
        case modified
    }

    private func readPluginState(_ ctx: HookContext) -> PluginState {
        let path = primaryConfigPath(ctx)
        guard FileManager.default.fileExists(atPath: path),
              let actual = try? String(contentsOfFile: path, encoding: .utf8) else { return .missing }
        let normalized = actual.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized == Self.pluginTS(cliPath: ctx.cliPath, includeSelfHoldTools: false).trimmingCharacters(in: .whitespacesAndNewlines) {
            return .plain
        }
        if normalized == Self.pluginTS(cliPath: ctx.cliPath, includeSelfHoldTools: true).trimmingCharacters(in: .whitespacesAndNewlines) {
            return .withSelfHold
        }
        return actual.contains("adrafinil") ? .modified : .missing
    }

    /// Canonical OpenCode plugin. Acquire on `session.created` only — `session.idle` fires per-turn
    /// (every time the agent finishes responding, not at session end), so releasing on it would
    /// drop the assertion mid-session (the same trap as Codex's per-turn `Stop`). Release instead
    /// rides the daemon's process-exit watcher when the `opencode` process exits. The session id is
    /// `event.properties.info.id` for `session.created` (the `Session` object). The same plugin also
    /// exposes Adrafinil's hold/status actions as native OpenCode tools, since OpenCode can surface
    /// custom plugin tools directly without going through its MCP config.
    ///
    /// Device-verified against opencode 1.2.17: plugins load from `~/.config/opencode/plugins/`
    /// (plural), `({ $ })` and `({ event })` destructuring work, and this exact plugin fired
    /// `acquire ses_… --tool opencode` on `session.created`.
    private static func pluginTS(cliPath: String, includeSelfHoldTools: Bool) -> String {
        // The path lands inside a JS string literal, so only backslashes and quotes need escaping.
        let escaped = cliPath
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let toolBlock = includeSelfHoldTools ? """
            ,
            tool: {
              keep_awake: tool({
                description: "Keep this Mac fully awake for a background task that will outlive the current turn, including with the lid closed. Returns a hold id you can later release.",
                args: {
                  reason: tool.schema.string().describe("Short human-readable reason, shown to the user."),
                  minutes: tool.schema.number().positive().optional().describe("Optional hold duration in minutes. Defaults to 60 and is capped by the user's setting."),
                  pid: tool.schema.number().int().positive().optional().describe("Optional background process id. When given, the hold releases automatically when that process exits."),
                },
                async execute(args) {
                  const command = ["hold", "--tool", "opencode", "--reason", args.reason]
                  if (args.minutes !== undefined) command.push("--for", `${args.minutes}m`)
                  if (args.pid !== undefined) command.push("--pid", `${args.pid}`)
                  const result = await run(command)
                  if (result.exitCode !== 0 || !result.stdout) {
                    throw new Error(result.stderr || result.stdout || "The Adrafinil daemon isn't reachable, so the hold was not placed.")
                  }
                  let text = `Keeping the Mac awake, including with the lid closed (hold id: ${result.stdout}).`
                  if (result.stderr) text += ` ${result.stderr}`
                  return text.trim()
                },
              }),
              release_awake: tool({
                description: "Release a hold placed by keep_awake, letting the Mac sleep normally again once nothing else is holding it awake.",
                args: {
                  hold_id: tool.schema.string().describe("The hold id returned by keep_awake (looks like 'hold:abc12345')."),
                },
                async execute(args) {
                  const result = await run(["release", args.hold_id])
                  let text = `Released ${args.hold_id}. The Mac can sleep normally once nothing else is holding it awake.`
                  if (result.stderr) text += ` ${result.stderr}`
                  return text.trim()
                },
              }),
              awake_status: tool({
                description: "Report whether the Mac is currently being kept awake, and by what.",
                args: {},
                async execute() {
                  const result = await run(["status", "--json"])
                  if (result.stdout) return result.stdout
                  throw new Error(result.stderr || "Could not read status from the Adrafinil daemon.")
                },
              }),
            }
        """ : ""
        return """
        import { tool } from "@opencode-ai/plugin"

        const cli = "\(escaped)"

        const run = async (args: string[]) => {
          const proc = Bun.spawn({
            cmd: [cli, ...args],
            stdout: "pipe",
            stderr: "pipe",
          })
          const [stdout, stderr, exitCode] = await Promise.all([
            new Response(proc.stdout).text(),
            new Response(proc.stderr).text(),
            proc.exited,
          ])
          return {
            stdout: stdout.trim(),
            stderr: stderr.trim(),
            exitCode,
          }
        }

        export const Adrafinil = async ({ $ }) => {
          return {
            event: async ({ event }) => {
              if (event.type === "session.created") await $`${cli} acquire ${event.properties.info.id} --tool opencode`
            }\(toolBlock)
          }
        }
        """
    }
}
