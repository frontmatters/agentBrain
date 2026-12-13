// Third-party text that enters a prompt or the vault: a transcript, a fetched page, a coding
// session that relayed one. Shared by youtube-digest and extract-learnings (OWASP LLM01/ASI06).

// Invisible characters go first: zero-width, bidi controls and Unicode tag
// characters can hide an instruction a reader cannot see. Then the text is
// fenced, and any fence marker inside it is defused so it cannot close the fence.
const INVISIBLE = /[\u00AD\u061C\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u2069\uFEFF]|[\u{E0000}-\u{E007F}]/gu;
export function untrusted(text: string): string {
  return text.replace(INVISIBLE, "").replace(/<\s*\/?\s*untrusted\s*>/gi, "");
}

// Secret values, not secret words: "token budget" is a learning, ghp_... is a leak. The
// patterns follow secret-guard (system/addons/secret-guard), which guards the shell side.
const SECRET_VALUES: RegExp[] = [
  /(?<![\w])(?:gh[posu]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9]{22}_[A-Za-z0-9]{59})(?![\w])/,
  // Split like secret-guard's, so the privacy scan does not read the pattern as a key.
  new RegExp("(?<![\\w])(?:sk-" + "ant-[A-Za-z0-9_-]{40,}|sk-proj-[A-Za-z0-9_-]{40,}|sk-[A-Za-z0-9]{48,})(?![\\w])"),
  /(?<![\w])xox[baprs]-[A-Za-z0-9-]{30,}(?![\w])/,
  /(?<![\w])AKIA[0-9A-Z]{16}(?![\w])/,
  new RegExp("-----BEGIN (?:[A-Z0-9 ]+ )?PRIVATE" + " KEY-----"),
  /\bbearer\s+[a-z0-9._~+/-]{20,}/i,
  /\b(?:[a-z][a-z0-9]*_)*(?:TOKEN|SECRET|PASSWORD|PASSWD|API_KEY|APIKEY)\s*[:=]\s*['"]?[A-Za-z0-9_.~-]{16,}/i,
  /https?:\/\/[^\s'"/?:@]+:[^\s'"@]{8,}@/i,
];
export function looksLikeSecret(text: string): boolean {
  return SECRET_VALUES.some((re) => re.test(text));
}
