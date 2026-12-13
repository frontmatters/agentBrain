import { test, expect } from "bun:test";
import {
  cleanCopilot,
  cleanOllama,
  resolveOrder,
  detectSelfAgent,
  DEFAULT_ORDER,
  AGENTS,
  availableAgents,
  chooseOllamaModel,
} from "./host-agent";

test("cleanCopilot strips the stats footer, keeps the answer", () => {
  const raw = ["PONG", "", "", "Changes    +0 -0", "AI Credits 8.44 (16s)", "Tokens     ↑ 22.5k • ↓ 6"].join("\n");
  expect(cleanCopilot(raw)).toBe("PONG");
});

test("cleanCopilot is a no-op when there is no footer", () => {
  expect(cleanCopilot("just an answer\nsecond line")).toBe("just an answer\nsecond line");
});

test("cleanOllama strips ANSI/spinner noise", () => {
  const raw = "\x1b[?25lP\x1b[?25h\x1b[?25lONG\x1b[?25h\n";
  expect(cleanOllama(raw)).toBe("PONG");
});

test("resolveOrder keeps DEFAULT_ORDER when no self-agent env is set", () => {
  const saved: Record<string, string | undefined> = {};
  for (const e of ["CLAUDECODE", "PI_VERSION", "COPILOT_CLI", "GEMINI_CLI"]) {
    saved[e] = process.env[e];
    delete process.env[e];
  }
  try {
    expect(resolveOrder()).toEqual([...DEFAULT_ORDER]);
    expect(detectSelfAgent()).toBeNull();
  } finally {
    for (const [e, v] of Object.entries(saved)) if (v !== undefined) process.env[e] = v;
  }
});

test("resolveOrder moves the active agent to the front", () => {
  const envs = ["CLAUDECODE", "PI_VERSION", "COPILOT_CLI", "GEMINI_CLI"];
  const saved: Record<string, string | undefined> = {};
  for (const e of envs) {
    saved[e] = process.env[e];
    delete process.env[e];
  }
  process.env.COPILOT_CLI = "1"; // only copilot marked active
  try {
    const order = resolveOrder();
    expect(order[0]).toBe("copilot");
    expect(new Set(order)).toEqual(new Set(DEFAULT_ORDER));
    expect(order.length).toBe(DEFAULT_ORDER.length); // no duplicate
  } finally {
    for (const [e, v] of Object.entries(saved)) {
      if (v === undefined) delete process.env[e];
      else process.env[e] = v;
    }
  }
});

test("every DEFAULT_ORDER name has a registered adapter", () => {
  for (const name of DEFAULT_ORDER) {
    expect(AGENTS.find((a) => a.name === name)).toBeDefined();
  }
});

test("verified flags match the smoke-test record", () => {
  const byName = Object.fromEntries(AGENTS.map((a) => [a.name, a.verified]));
  expect(byName.pi).toBe(true);
  expect(byName.copilot).toBe(true);
  expect(byName.gemini).toBe(true);
  expect(byName.ollama).toBe(true);
  expect(byName.claude).toBe(false); // documented, not smoke-testable in shim env
  expect(byName.codex).toBe(false);
});

test("only tool-less adapters may run: prompts carry untrusted text", () => {
  const byName = Object.fromEntries(AGENTS.map((a) => [a.name, a.toolless]));
  expect(byName.pi).toBe(true);
  expect(byName.claude).toBe(true);
  expect(byName.ollama).toBe(true);
  expect(byName.copilot).toBe(false);
  expect(byName.gemini).toBe(false);
  expect(byName.codex).toBe(false);
});

test("claude runs with every tool disabled", async () => {
  const claude = AGENTS.find((a) => a.name === "claude")!;
  const built = await claude.build("x");
  const i = built!.cmd.indexOf("--tools");
  expect(i).toBeGreaterThan(0);
  expect(built!.cmd[i + 1]).toBe("");
});

// --tools "" turns off the built-in tools only; the user's MCP servers (agentbrain's
// brain_save_learning among them) still load. --strict-mcp-config without --mcp-config
// loads none, so an untrusted prompt has nothing to call (OWASP ASI02).
test("claude loads no MCP servers", async () => {
  const cmd = (await AGENTS.find((a) => a.name === "claude")!.build("x"))!.cmd;
  expect(cmd).toContain("--strict-mcp-config");
  expect(cmd).not.toContain("--mcp-config");
});

// The prompt is private text: a list with only :cloud models must not send it out (LLM02).
test("chooseOllamaModel never falls back to a cloud model", () => {
  const head = "NAME               ID      SIZE   MODIFIED";
  expect(chooseOllamaModel(`${head}\ngpt-oss:120b-cloud abc  -  1 day ago\nqwen3:cloud def - 2 days ago\n`)).toBeNull();
  expect(chooseOllamaModel(`${head}\nqwen3:cloud def - 2 days ago\n`)).toBeNull();
  expect(chooseOllamaModel(`${head}\nqwen3:cloud def - x\nllama3.2:3b ghi 2GB x\n`)).toBe("llama3.2:3b");
});

test("pi runs with no tools", async () => {
  const pi = AGENTS.find((a) => a.name === "pi")!;
  expect((await pi.build("x"))!.cmd).toContain("-nt");
});

test("availableAgents never lists an agent that keeps its tools", () => {
  for (const name of availableAgents()) {
    expect(AGENTS.find((a) => a.name === name)!.toolless).toBe(true);
  }
});
