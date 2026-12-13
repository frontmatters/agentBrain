// Vault isolation for the whole test process. Loaded twice over: preloaded by
// bunfig.toml when `bun test` runs from the add-on dir, AND imported as the first
// line of every *.test.ts so it also holds from any other cwd (bunfig.toml is only
// read from the cwd). Imports are hoisted, so the vault env is gone before a test
// file's own top-level code runs; the module cache makes the clearing run once.
//
// Deliberately no restore: imported from a test file, an afterAll here would belong
// to the first file that imported it and put the vault env back for every later
// file in the run. The env of a test process dies with it, so nothing is lost.
// Tests that set a vault var on purpose (brain.test.ts, hermetic.test.ts) unset it
// in a finally block.
import { isolateVaultEnv } from "./hermetic";

isolateVaultEnv();
