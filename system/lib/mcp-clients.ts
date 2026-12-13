import { execFileSync } from "node:child_process";
import { existsSync, readdirSync } from "node:fs";
import { copyFile, mkdir, readFile, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join, dirname } from "node:path";

// wslDistro: the client is a Windows app reached from WSL; its server entry must
// start the WSL-side server through wsl.exe in this distro.
export interface ClientTarget { id: string; configPath: string; detectPath?: string; wslDistro?: string; }

// The one place that maps the Windows profile to a WSL path is the shell helper
// scripts/lib/windows.sh; asking it keeps a second copy of that logic out of here.
const WINDOWS_SH = join(import.meta.dir, "..", "..", "scripts", "lib", "windows.sh");

function windowsHelper(...args: string[]): string | null {
  if (!existsSync(WINDOWS_SH)) return null;
  try {
    // env passed explicitly: Bun hands a child the environment the process
    // started with, not later changes to process.env.
    const out = execFileSync("bash", [WINDOWS_SH, ...args], {
      encoding: "utf8", stdio: ["ignore", "pipe", "ignore"], timeout: 15000, env: { ...process.env },
    }).trim();
    return out || null;
  } catch { return null; }
}

// The distro wsl.exe must start. WSL_DISTRO_NAME is absent in a session that came
// in over ssh, so fall back to the share name in the Windows form of "/".
function wslDistro(): string | null {
  if (process.env.WSL_DISTRO_NAME) return process.env.WSL_DISTRO_NAME;
  const root = windowsHelper("to-windows", "/");
  const m = root?.match(/^\\\\[^\\]+\\([^\\]+)/);
  return m ? m[1] : null;
}

// Windows Claude Desktop, seen from WSL. agentBrain runs inside WSL, where
// process.platform is "linux", so the win32 arm above never runs for a Windows
// user. Two builds exist: the classic installer reads %APPDATA%\Claude, the
// Microsoft Store (MSIX) build a virtualised copy under
// %LOCALAPPDATA%\Packages\Claude_<publisher>\LocalCache\Roaming\Claude.
// Each one present becomes a target; nothing is created for a build that is absent.
function windowsClaudeDesktopTargets(): ClientTarget[] {
  // Only Linux can be WSL; WSL_DISTRO_NAME lets a test say "WSL" on another OS.
  if (process.platform !== "linux" && !process.env.WSL_DISTRO_NAME) return [];
  const appdata = windowsHelper("appdata");
  if (!appdata) return [];
  const distro = wslDistro();
  if (!distro) return [];
  const ts: ClientTarget[] = [
    { id: "claude-desktop-windows", configPath: join(appdata, "Claude", "claude_desktop_config.json"), wslDistro: distro },
  ];
  const local = windowsHelper("localappdata");
  if (local) {
    let pkgs: string[] = [];
    try { pkgs = readdirSync(join(local, "Packages")); } catch { /* no Store apps */ }
    for (const d of pkgs) {
      if (!d.startsWith("Claude_")) continue;
      const dir = join(local, "Packages", d, "LocalCache", "Roaming", "Claude");
      if (existsSync(dir)) ts.push({ id: "claude-desktop-windows-store", configPath: join(dir, "claude_desktop_config.json"), wslDistro: distro });
    }
  }
  return ts;
}

// The server entry a client should store. A Windows client cannot start a Linux
// binary, so it starts wsl.exe, which runs the server inside the distro without a
// shell (--exec): no profile scripts, so bun is named by absolute path.
export function entryFor(t: ClientTarget, entry: { command: string; args: string[] }): { command: string; args: string[] } {
  if (!t.wslDistro) return entry;
  const cmd = entry.command === "bun" ? (process.env.AGENTBRAIN_BUN || process.execPath) : entry.command;
  return { command: "wsl.exe", args: ["-d", t.wslDistro, "--exec", cmd, ...entry.args] };
}

// Parse a client config. A file saved by Notepad starts with a UTF-8 BOM, which
// JSON.parse rejects; that is not a malformed file.
export function parseConfig(raw: string): any {
  return JSON.parse(raw.replace(/^\uFEFF/, ""));
}

// Write a client config only when it changes. A Windows-side file is copied to
// <file>.bak-<timestamp> first: it lives outside WSL, holds servers the user set
// up by hand, and Claude Desktop has been seen to rewrite it.
export async function writeConfig(t: ClientTarget, cfg: unknown): Promise<void> {
  const next = `${JSON.stringify(cfg, null, 2)}\n`;
  if (existsSync(t.configPath)) {
    const prev = await readFile(t.configPath, "utf8");
    if (prev === next) return;
    if (t.wslDistro) {
      const stamp = new Date().toISOString().replace(/[-:]/g, "").replace(/\..*/, "");
      await copyFile(t.configPath, `${t.configPath}.bak-${stamp}`);
    }
  }
  await mkdir(dirname(t.configPath), { recursive: true });
  await writeFile(t.configPath, next);
}

// Claude Desktop's config path differs by OS (the GUI app, not the Claude Code
// CLI). On Windows we need APPDATA; if it's missing, treat the client as
// unsupported rather than guessing.
function claudeDesktopConfigPath(home: string): string | null {
  switch (process.platform) {
    case "darwin":
      return join(home, "Library", "Application Support", "Claude", "claude_desktop_config.json");
    case "linux":
      return join(home, ".config", "Claude", "claude_desktop_config.json");
    case "win32":
      return process.env.APPDATA
        ? join(process.env.APPDATA, "Claude", "claude_desktop_config.json")
        : null;
    default:
      return null;
  }
}

// MCP clients whose config path is verified (Cursor and Devin Desktop docs;
// Claude Code user-scope mcpServers in ~/.claude.json, detected via ~/.claude/;
// Claude Desktop GUI per `claude_desktop_config.json` docs).
// The install base: AGENTBRAIN_HOME when set (sandbox, tests), else the real home.
export function agentHome(): string {
  return process.env.AGENTBRAIN_HOME || homedir();
}

export function targets(home = agentHome(), uninstall = false): ClientTarget[] {
  // Agent config dirs, resolved like scripts/lib/agent-dirs.sh: the agent's own
  // override first, then the install base (AGENTBRAIN_HOME) handed in as `home`.
  const claudeDir = process.env.CLAUDE_CONFIG_DIR || join(home, ".claude");
  const piDir = process.env.PI_CONFIG_DIR || join(home, ".pi", "agent");
  const ts: ClientTarget[] = [
    { id: "claude-code", configPath: join(home, ".claude.json"), detectPath: claudeDir },
    { id: "cursor", configPath: join(home, ".cursor", "mcp.json") },
    { id: "devin", configPath: join(home, ".config", "devin", "mcp_config.json") },
    // Pi/Gemini/Kiro all use the same `mcpServers` config shape; detect via the
    // install-marker dir so a machine counts as "installed" before its config exists.
    { id: "pi", configPath: join(piDir, "mcp.json"), detectPath: join(piDir, "..") },
    { id: "gemini", configPath: join(home, ".gemini", "settings.json") },
    { id: "kiro", configPath: join(home, ".kiro", "settings", "mcp.json"), detectPath: join(home, ".kiro") },
  ];
  // Historical Windsurf entry is cleanup-only: never create an old config.
  if (uninstall) ts.push({ id: "windsurf-legacy", configPath: join(home, ".codeium", "windsurf", "mcp_config.json") });
  const cdPath = claudeDesktopConfigPath(home);
  if (cdPath) ts.push({ id: "claude-desktop", configPath: cdPath });
  ts.push(...windowsClaudeDesktopTargets());
  return ts;
}

// "Detected" = the client's install marker exists: detectPath when set
// (configPath may live directly in $HOME), else the config dir.
export function detected(t: ClientTarget): boolean {
  return existsSync(t.detectPath ?? dirname(t.configPath));
}
