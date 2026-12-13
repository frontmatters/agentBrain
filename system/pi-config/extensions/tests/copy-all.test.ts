import assert from "node:assert/strict";
import test from "node:test";

// copy-all used to spawn pbcopy on every OS, so /copy-all failed on Linux and
// WSL. The clipboard tool is now picked per OS from what is installed.
type Env = { platform: NodeJS.Platform; wsl?: boolean; wayland?: boolean; x11?: boolean; tools: string[] };

async function pick(env: Env) {
	const mod = await import("../copy-all");
	const has = (cmd: string) => env.tools.includes(cmd);
	return mod.clipboardCommand({
		platform: env.platform,
		wsl: env.wsl ?? false,
		wayland: env.wayland ?? false,
		x11: env.x11 ?? false,
		has,
	});
}

test("macOS copies with pbcopy", async () => {
	assert.deepEqual((await pick({ platform: "darwin", tools: ["pbcopy"] }))?.argv, ["pbcopy"]);
});

test("WSL copies with clip.exe, as UTF-16 so non-ASCII text survives", async () => {
	const c = await pick({ platform: "linux", wsl: true, tools: ["clip.exe", "xclip"] });
	assert.deepEqual(c?.argv, ["clip.exe"]);
	assert.equal(c?.utf16, true);
});

test("Wayland prefers wl-copy", async () => {
	const c = await pick({ platform: "linux", wayland: true, x11: true, tools: ["wl-copy", "xclip", "xsel"] });
	assert.deepEqual(c?.argv, ["wl-copy"]);
});

test("X11 uses xclip, then xsel", async () => {
	assert.deepEqual(
		(await pick({ platform: "linux", x11: true, tools: ["xclip", "xsel"] }))?.argv,
		["xclip", "-selection", "clipboard"],
	);
	assert.deepEqual(
		(await pick({ platform: "linux", x11: true, tools: ["xsel"] }))?.argv,
		["xsel", "--clipboard", "--input"],
	);
});

test("no clipboard tool: null, and a message that names what to install", async () => {
	assert.equal(await pick({ platform: "linux", x11: true, tools: [] }), null);
	const mod = await import("../copy-all");
	assert.match(mod.NO_CLIPBOARD_MESSAGE, /wl-clipboard/);
	assert.match(mod.NO_CLIPBOARD_MESSAGE, /xclip/);
});

test("pbcopy is never chosen off macOS", async () => {
	assert.equal(await pick({ platform: "linux", x11: true, tools: ["pbcopy"] }), null);
});

test("the encoded text for clip.exe starts with a UTF-16LE byte order mark", async () => {
	const mod = await import("../copy-all");
	const b = mod.encodeFor({ argv: ["clip.exe"], utf16: true }, "é");
	assert.deepEqual([...b], [0xff, 0xfe, 0xe9, 0x00]);
});
