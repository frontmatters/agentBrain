import { homedir } from "node:os";
import { existsSync, realpathSync } from "node:fs";
import { join, relative, resolve, sep } from "node:path";

// Brain root, resolved LAZILY on each call: explicit env (tests / sandboxes) wins, else the
// switchable ~/agentBrain alias. Lazy rather than a load-time const so that within one process
// — e.g. `bun test` evaluating several test files that each set AGENTBRAIN_DIR — every call
// reads the current env instead of whichever value happened to be cached at first import.
//
// Checkout and vault env vars mirror the bash side (scripts/lib/vault.sh) so the MCP server,
// Pi guard and shell tooling never resolve to different stores (notably the incognito flag).
//   - AGENTBRAIN_DIR  — the brain checkout root DIRECTLY (no suffix); used by tests/sandboxes,
//     wins. The vault is NOT this path: see vaultDir() (AGENTBRAIN_VAULT, else <root>/vault).
//   - AGENTBRAIN_HOME — a HOME dir; the checkout root is then <home>/agentBrain.
export function brainRoot(): string {
  if (process.env.AGENTBRAIN_DIR) return process.env.AGENTBRAIN_DIR;
  return join(process.env.AGENTBRAIN_HOME ?? homedir(), "agentBrain");
}

function within(root: string, full: string): boolean {
  return full === root || full.startsWith(root + sep);
}

// The vault's link in a checkout is vault/; local/ is the older name, kept as an
// alias. Every id, skip list and access-index key inside this server is spelled
// local/, the same rule uuid5-gen.sh applies, so a path handed in as vault/...
// is folded to local/... at the boundary and the two spellings name one note.
export function canonRel(p: string): string {
  return p.replace(/^\.?\/?vault(\/|$)/, "local$1");
}

// Where the vault sits on disk: vault/ in a current checkout, local/ in an
// older one. Only disk access goes through here; ids and index keys keep the
// local/ spelling, see brainRel().
export function vaultDir(): string {
  const configured = process.env.AGENTBRAIN_VAULT
    ?? process.env.AGENTBRAIN_VAULT_DIR
    ?? process.env.AGENTBRAIN_LOCAL_DIR;
  if (configured) {
    const expanded = configured.replace(/^~(?=\/|$)/, homedir());
    return resolve(expanded);
  }
  const root = brainRoot();
  const v = join(root, "vault");
  return existsSync(v) ? v : join(root, "local");
}

/** @deprecated Use vaultDir(). */
export function localDisk(): string {
  return vaultDir();
}

// The identity of a file under the vault: local/<path>, whatever directory it
// was read from. Search keys, access records and ids all use this form.
export function brainRel(full: string): string {
  const disk = vaultDir();
  if (within(disk, full)) return "local" + full.slice(disk.length).split(sep).join("/");
  return relative(brainRoot(), full);
}

// Resolve a brain-relative path, refusing anything that escapes the checkout or vault root.
// A local/... or vault/... path is a vault path and lands where the vault is on disk.
export function brainPath(...parts: string[]): string {
  const root = brainRoot();
  const rel = parts.join("/");
  const isVaultPath = rel === "local" || rel.startsWith("local/")
    || rel === "vault" || rel.startsWith("vault/");
  const full = isVaultPath
    ? resolve(vaultDir(), rel.replace(/^(local|vault)\/?/, ""))
    : resolve(root, ...parts);
  const allowedRoot = isVaultPath ? vaultDir() : root;
  if (!within(allowedRoot, full)) {
    throw new Error(`Path escapes agentBrain root: ${parts.join("/")}`);
  }
  return full;
}

// The identity of the file a path really opens: brainRel() after every symlink is followed,
// or null when it lands outside both the vault and the checkout. brainPath() is lexical, so a
// symlink inside the vault passes it whatever it points at; a scope check that must hold
// runs on this. The vault is tried first: in a checkout it is itself a symlink to elsewhere.
export function realBrainRel(full: string): string | null {
  const real = realpathSync(full);
  const disk = realpathSync(vaultDir());
  if (within(disk, real)) return "local" + real.slice(disk.length).split(sep).join("/");
  const root = realpathSync(brainRoot());
  if (within(root, real)) return relative(root, real).split(sep).join("/");
  return null;
}

// Resolve a write target, refusing anything outside the active vault.
export function localPath(...parts: string[]): string {
  const localRoot = vaultDir();
  const full = resolve(localRoot, ...parts);
  if (!within(localRoot, full)) {
    throw new Error(`Write target must be under local/: ${parts.join("/")}`);
  }
  return full;
}
