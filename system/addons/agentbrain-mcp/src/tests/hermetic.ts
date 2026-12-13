// Test isolation from the user's vault env.
//
// vaultDir() in ../brain.ts lets AGENTBRAIN_VAULT, then AGENTBRAIN_VAULT_DIR, then
// AGENTBRAIN_LOCAL_DIR win over the brain root. That is intended for users, but a
// test builds a temp brain via AGENTBRAIN_DIR, so any of these left in the shell
// sends its fixture writes into that real vault. Every test run starts without them
// (see setup.ts, preloaded by bunfig.toml and imported by every test file); a test
// that sets one does so on purpose.
export const VAULT_ENV = ["AGENTBRAIN_VAULT", "AGENTBRAIN_VAULT_DIR", "AGENTBRAIN_LOCAL_DIR"] as const;

/** Unset the vault env vars; returns a function that puts the previous values back. */
export function isolateVaultEnv(): () => void {
  const saved = VAULT_ENV.map((k) => [k, process.env[k]] as const);
  for (const k of VAULT_ENV) delete process.env[k];
  return () => {
    for (const [k, v] of saved) {
      if (v === undefined) delete process.env[k];
      else process.env[k] = v;
    }
  };
}

/** A copy of process.env for a child process, without the vault env vars. */
export function vaultFreeEnv(extra: Record<string, string> = {}): Record<string, string> {
  const env: Record<string, string> = {};
  for (const [k, v] of Object.entries(process.env)) if (v !== undefined) env[k] = v;
  for (const k of VAULT_ENV) delete env[k];
  return { ...env, ...extra };
}
