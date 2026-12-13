import { test, expect, afterEach } from "bun:test";
import { chmodSync, mkdtempSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";

// model-call.ts carried its own copy of the key lookup, macOS-only: off macOS a
// keychain-configured key was never found, because the secret-tool branch that
// llm-config.ts has was missing. These tests pin the lookup to the one shared
// implementation (llm-config resolveApiKey) on both OSes.

const dirs: string[] = [];

afterEach(() => {
  for (const d of dirs.splice(0)) rmSync(d, { recursive: true, force: true });
});

/** A dir with fake security and secret-tool; each prints what identifies it. */
function fakeKeyTools(): string {
  const d = mkdtempSync(join(tmpdir(), "model-call-keys-"));
  dirs.push(d);
  writeFileSync(join(d, "security"), '#!/bin/sh\necho "key-from-security $*"\n');
  writeFileSync(join(d, "secret-tool"), '#!/bin/sh\necho "key-from-secret-tool $*"\n');
  chmodSync(join(d, "security"), 0o755);
  chmodSync(join(d, "secret-tool"), 0o755);
  return d;
}

/** Run callConfigured in a child bun (Bun's shell resolves commands against the
 *  PATH it started with, so the fakes must be on PATH from the start), against a
 *  local endpoint that records the Authorization header. */
async function authHeaderSent(platform: NodeJS.Platform, env: Record<string, string> = {}): Promise<string | null> {
  let seen: string | null = null;
  const server = Bun.serve({
    port: 0,
    hostname: "127.0.0.1",
    fetch(req) {
      seen = req.headers.get("authorization");
      return Response.json({ choices: [{ message: { content: "ok" } }] });
    },
  });
  const script = `
    Object.defineProperty(process, "platform", { value: ${JSON.stringify(platform)} });
    const { callConfigured } = await import(${JSON.stringify(join(import.meta.dir, "model-call.ts"))});
    await callConfigured({ endpoint: "http://127.0.0.1:${server.port}/v1/chat/completions", model: "m", api_key_keychain: "svc-test" }, "hi");
  `;
  try {
    const child = Bun.spawn(["bun", "-e", script], {
      env: { ...process.env, PATH: `${fakeKeyTools()}:${process.env.PATH}`, ...env },
      stdout: "ignore",
      stderr: "ignore",
    });
    await child.exited;
  } finally {
    server.stop(true);
  }
  return seen;
}

test("Linux: the keychain key comes from secret-tool", async () => {
  expect(await authHeaderSent("linux")).toBe("Bearer key-from-secret-tool lookup service svc-test");
});

test("macOS: the keychain key comes from security", async () => {
  expect(await authHeaderSent("darwin")).toBe("Bearer key-from-security find-generic-password -s svc-test -w");
});

test("macOS: $AGENTBRAIN_KEYCHAIN limits the lookup to that keychain", async () => {
  expect(await authHeaderSent("darwin", { AGENTBRAIN_KEYCHAIN: "/tmp/agentbrain-test.keychain-db" })).toBe(
    "Bearer key-from-security find-generic-password -s svc-test -w /tmp/agentbrain-test.keychain-db",
  );
});
