import { spawn } from "node:child_process";
import { accessSync, constants, readFileSync } from "node:fs";
import { delimiter, join } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

/** A clipboard command: argv, and whether it wants UTF-16LE input (clip.exe). */
export interface ClipboardCommand {
	argv: string[];
	utf16?: boolean;
}

export interface ClipboardEnv {
	platform: NodeJS.Platform;
	wsl: boolean;
	wayland: boolean;
	x11: boolean;
	has: (cmd: string) => boolean;
}

export const NO_CLIPBOARD_MESSAGE =
	"No clipboard tool found. Install wl-clipboard (Wayland), xclip or xsel (X11); on WSL clip.exe comes with Windows.";

/** Pick the clipboard tool for this OS from what is installed; null when none.
 *  Mirrors platform.sh: WSL is a Linux flavor whose clipboard is Windows'. */
export function clipboardCommand(env: ClipboardEnv): ClipboardCommand | null {
	const candidates: ClipboardCommand[] = [];
	if (env.platform === "darwin") {
		candidates.push({ argv: ["pbcopy"] });
	} else {
		// clip.exe reads the console code page unless the input carries a UTF-16 BOM.
		if (env.wsl) candidates.push({ argv: ["clip.exe"], utf16: true });
		const wl = { argv: ["wl-copy"] };
		if (env.wayland) candidates.push(wl);
		candidates.push({ argv: ["xclip", "-selection", "clipboard"] });
		candidates.push({ argv: ["xsel", "--clipboard", "--input"] });
		if (!env.wayland) candidates.push(wl);
	}
	return candidates.find((c) => env.has(c.argv[0])) ?? null;
}

export function encodeFor(cmd: ClipboardCommand, text: string): Buffer {
	return cmd.utf16
		? Buffer.concat([Buffer.from([0xff, 0xfe]), Buffer.from(text, "utf16le")])
		: Buffer.from(text, "utf8");
}

function onPath(cmd: string): boolean {
	for (const dir of (process.env.PATH ?? "").split(delimiter)) {
		if (!dir) continue;
		try {
			accessSync(join(dir, cmd), constants.X_OK);
			return true;
		} catch {
			// not in this directory
		}
	}
	return false;
}

function isWsl(): boolean {
	if (process.env.WSL_DISTRO_NAME) return true;
	try {
		return /microsoft/i.test(readFileSync("/proc/version", "utf8"));
	} catch {
		return false;
	}
}

function currentClipboardEnv(): ClipboardEnv {
	return {
		platform: process.platform,
		wsl: process.platform === "linux" && isWsl(),
		wayland: !!process.env.WAYLAND_DISPLAY,
		x11: !!process.env.DISPLAY,
		has: onPath,
	};
}

function textFromContent(content: unknown) {
	if (typeof content === "string") return content;
	if (!Array.isArray(content)) return "";

	return content
		.map((block) => {
			if (!block || typeof block !== "object") return "";
			if (!("type" in block)) return "";

			if (
				block.type === "text" &&
				"text" in block &&
				typeof block.text === "string"
			) {
				return block.text;
			}

			if (block.type === "image") return "[image]";

			return "";
		})
		.filter(Boolean)
		.join("\n");
}

function copyToClipboard(cmd: ClipboardCommand, text: string) {
	return new Promise<void>((resolve, reject) => {
		const [bin, ...args] = cmd.argv;
		const child = spawn(bin, args);
		let stderr = "";

		child.stderr.on("data", (chunk) => {
			stderr += String(chunk);
		});

		child.on("error", reject);
		child.on("close", (code) => {
			if (code === 0) {
				resolve();
			} else {
				reject(new Error(stderr.trim() || `${bin} exited with code ${code}`));
			}
		});

		child.stdin.end(encodeFor(cmd, text));
	});
}

export default function (pi: ExtensionAPI) {
	pi.registerCommand("copy-all", {
		description:
			"Copy all previous user and assistant messages in this thread to the clipboard",
		handler: async (_args, ctx) => {
			await ctx.waitForIdle();

			const messages = ctx.sessionManager
				.getBranch()
				.filter((entry) => entry.type === "message")
				.map((entry) => entry.message)
				.filter(
					(message) => message.role === "user" || message.role === "assistant",
				);

			const text = messages
				.map((message) => {
					const content = textFromContent(message.content).trim();
					return `${message.role.toUpperCase()}:\n${content}`;
				})
				.filter((section) => !section.endsWith(":\n"))
				.join("\n\n---\n\n");

			if (!text) {
				ctx.ui.notify("No user or assistant messages to copy", "info");
				return;
			}

			const cmd = clipboardCommand(currentClipboardEnv());
			if (!cmd) {
				ctx.ui.notify(NO_CLIPBOARD_MESSAGE, "error");
				return;
			}
			await copyToClipboard(cmd, text);
			ctx.ui.notify(`Copied ${messages.length} messages to clipboard`, "info");
		},
	});
}
