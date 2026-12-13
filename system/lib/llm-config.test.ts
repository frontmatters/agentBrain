#!/usr/bin/env bun
import { describe, test, expect } from "bun:test";
import { mkdtempSync, mkdirSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  isCloud,
  isCloudModel,
  isLocalOrTrusted,
  loadTrustedHosts,
  firstLocalModel,
  pickFirstValid,
  validateLlmConfig,
  resolveApiKey,
  type LlmConfig,
} from "./llm-config.ts";

const localCfg = (over: Partial<LlmConfig> = {}): LlmConfig => ({
  endpoint: "http://127.0.0.1:11434/v1",
  model: "qwen3.8:latest",
  ...over,
});

describe("isCloudModel", () => {
  test("flags ollama :cloud models", () => {
    expect(isCloudModel("glm-5.3:cloud")).toBe(true);
    expect(isCloudModel("GLM:Cloud")).toBe(true);
    // Ollama also names cloud models by a tag that ends in -cloud.
    expect(isCloudModel("gpt-oss:120b-cloud")).toBe(true);
    expect(isCloudModel("qwen3-coder:480b-cloud")).toBe(true);
    expect(isCloudModel("cloud-notes:7b")).toBe(false);
  });
  test("passes local models", () => {
    expect(isCloudModel("qwen3.8:27b-mlx")).toBe(false);
    expect(isCloudModel("llama3")).toBe(false);
  });
});

describe("isCloud", () => {
  test("localhost endpoint + local model is not cloud", () => {
    expect(isCloud(localCfg(), [])).toBe(false);
  });
  test("remote endpoint is cloud", () => {
    expect(isCloud(localCfg({ endpoint: "https://api.z.ai/api/v4" }), [])).toBe(true);
  });
  test("localhost endpoint with :cloud model is still cloud", () => {
    expect(isCloud(localCfg({ model: "glm-5.3:cloud" }), [])).toBe(true);
  });
});

describe("firstLocalModel", () => {
  test("skips :cloud models, picks the first local one", () => {
    expect(
      firstLocalModel([
        { name: "glm-5.3:cloud" },
        { name: "qwen3.8:27b-mlx" },
        { name: "llama3" },
      ]),
    ).toBe("qwen3.8:27b-mlx");
  });
  test("all-cloud list yields null", () => {
    expect(firstLocalModel([{ name: "a:cloud" }, { name: "b:cloud" }])).toBeNull();
  });
  test("undefined yields null", () => {
    expect(firstLocalModel(undefined)).toBeNull();
  });
});

describe("pickFirstValid", () => {
  test("skill config wins over user default", () => {
    const r = pickFirstValid(localCfg({ model: "skill-model" }), localCfg({ model: "user-model" }));
    expect(r?.source).toBe("skill");
    expect(r?.cfg.model).toBe("skill-model");
  });
  test("user default used when skill has none", () => {
    const r = pickFirstValid(undefined, localCfg({ model: "user-model" }));
    expect(r?.source).toBe("user");
  });
  test("invalid skill config falls through to user", () => {
    const r = pickFirstValid({ endpoint: "" }, localCfg());
    expect(r?.source).toBe("user");
  });
  test("nothing valid yields null", () => {
    expect(pickFirstValid(undefined, undefined)).toBeNull();
    expect(pickFirstValid({ endpoint: "nope" }, {})).toBeNull();
  });
});

describe("validateLlmConfig", () => {
  test("accepts a minimal valid config", () => {
    const r = validateLlmConfig({ endpoint: "http://lan-host.example:11434/v1", model: "glm-4.5-air:q4kxl" });
    expect(r.ok).toBe(true);
  });
  test("rejects raw secret fields", () => {
    for (const field of ["api_key", "apiKey", "token", "password"]) {
      const r = validateLlmConfig({ endpoint: "http://x/v1", model: "m", [field]: "sk-secret" });
      expect(r.ok).toBe(false);
      if (!r.ok) expect(r.error).toContain("api_key_env");
    }
  });
  test("rejects an unparseable endpoint", () => {
    expect(validateLlmConfig({ endpoint: "not a url", model: "m" }).ok).toBe(false);
  });
  test("rejects a missing model", () => {
    expect(validateLlmConfig({ endpoint: "http://x/v1" }).ok).toBe(false);
  });
  test("rejects non-objects", () => {
    expect(validateLlmConfig("http://x").ok).toBe(false);
    expect(validateLlmConfig(null).ok).toBe(false);
  });
});

describe("resolveApiKey", () => {
  test("env var wins", async () => {
    process.env.TEST_LLM_KEY_XYZ = "sk-test-123";
    const key = await resolveApiKey({ endpoint: "http://x/v1", model: "m", api_key_env: "TEST_LLM_KEY_XYZ" });
    expect(key).toBe("sk-test-123");
    delete process.env.TEST_LLM_KEY_XYZ;
  });
  test("nothing configured yields undefined", async () => {
    expect(await resolveApiKey({ endpoint: "http://x/v1", model: "m" })).toBeUndefined();
  });
});

describe("isLocalOrTrusted", () => {
  test("loopback is always local", () => {
    expect(isLocalOrTrusted("http://127.0.0.1:11434/v1", [])).toBe(true);
  });
  test("listed host is trusted, exact match only", () => {
    expect(isLocalOrTrusted("http://box-a:11434/v1", ["box-a"])).toBe(true);
    expect(isLocalOrTrusted("http://box-a.evil.com:11434/v1", ["box-a"])).toBe(false);
    expect(isLocalOrTrusted("http://BOX-A:11434", ["box-a"])).toBe(true);
  });
  test("unlisted host, credentials in URL and non-http are refused", () => {
    expect(isLocalOrTrusted("https://api.z.ai/api/v4", ["box-a"])).toBe(false);
    expect(isLocalOrTrusted("http://u:p@box-a:11434", ["box-a"])).toBe(false);
    expect(isLocalOrTrusted("ftp://box-a/", ["box-a"])).toBe(false);
    expect(isLocalOrTrusted("not a url", ["box-a"])).toBe(false);
  });
  test("a trailing-dot host does not match its bare entry", () => {
    expect(isLocalOrTrusted("http://box-a.:1", ["box-a"])).toBe(false);
  });
  test("a fragment is not authority: host is still the trusted one", () => {
    expect(isLocalOrTrusted("http://box-a#@evil.com", ["box-a"])).toBe(true);
  });
  test("an IPv6 literal never matches a trusted entry", () => {
    expect(isLocalOrTrusted("http://[fd7a::1]:1", ["fd7a::1"])).toBe(false);
  });
});

describe("isCloud with trusted hosts", () => {
  test("trusted endpoint is not cloud", () => {
    expect(isCloud(localCfg({ endpoint: "http://box-a:11434/v1" }), ["box-a"])).toBe(false);
  });
  test("trusted endpoint with :cloud model is still cloud", () => {
    expect(isCloud(localCfg({ endpoint: "http://box-a:11434/v1", model: "x:cloud" }), ["box-a"])).toBe(true);
  });
  test("remote endpoint stays cloud with an empty list", () => {
    expect(isCloud(localCfg({ endpoint: "https://api.z.ai/api/v4" }), [])).toBe(true);
  });
});

describe("loadTrustedHosts", () => {
  function trustedRoot(): { root: string; file: string } {
    const root = mkdtempSync(join(tmpdir(), "ab-trusted-"));
    mkdirSync(join(root, "vault", "config"), { recursive: true });
    return { root, file: join(root, "vault", "config", "trusted-endpoints.json") };
  }

  test("missing file yields []", () => {
    expect(loadTrustedHosts(mkdtempSync(join(tmpdir(), "ab-empty-")))).toEqual([]);
  });
  test("reads hosts, lowercases, drops wildcards and junk", () => {
    const { root, file } = trustedRoot();
    writeFileSync(file, JSON.stringify({ hosts: ["Box-A", "100.64.0.7", "*.ts.net", 42, "bad host"] }));
    expect(loadTrustedHosts(root)).toEqual(["box-a", "100.64.0.7"]);
  });
  test("malformed json yields []", () => {
    const { root, file } = trustedRoot();
    writeFileSync(file, "{nope");
    expect(loadTrustedHosts(root)).toEqual([]);
  });
  test("drops ambiguous entries instead of silently never matching", () => {
    const { root, file } = trustedRoot();
    writeFileSync(file, JSON.stringify({ hosts: ["box-a.", "100.064.0.7", ".", "-", "my-gpu-box.tailnet-x.ts.net"] }));
    expect(loadTrustedHosts(root)).toEqual(["my-gpu-box.tailnet-x.ts.net"]);
  });
});
