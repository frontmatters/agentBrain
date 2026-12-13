---
name: pi-postinstall-patch
description: Apply and verify local compatibility patches after Pi updates. Use after `pi update` or when Node 18/Pi Copilot login fails with gzip JSON parsing, RegExp /v flag, or Undici File shim errors.
---

# Pi Postinstall Patch

This skill applies public-safe compatibility patches to the locally installed Pi packages.
It is intended as a temporary bridge until the fixes are upstreamed.

## When to use

Use this skill when:

- `pi update` or `pi` fails on Node 18 with RegExp `/v` flag errors.
- `/login github-copilot` fails with `Unexpected token '', "�` caused by raw gzip bytes.
- Undici fails with `ReferenceError: File is not defined` on Node 18.
- You just ran `pi update` and need to re-apply local compatibility patches.

## Apply patches

From the skill directory:

```bash
bash scripts/apply-pi-postinstall-patches.sh
```

The script is idempotent. It only patches files that exist and prints skipped targets.

## Verify gzip JSON helper

```bash
node --test tests/gzip-json.test.mjs
```

## After an update

Use `brain tool-update pi` for safe side-by-side upgrades. If compatibility patches are needed, run the patch script manually after `brain tool-update pi finish`. The Pi wrapper only notifies about newer versions; it does not update or patch automatically.

## Notes

- These patches modify local package-manager output under global `node_modules`.
- A future Pi update can overwrite them; rerun this skill after finishing the update.
