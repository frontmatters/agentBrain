---
date: 2026-05-31
type: addon-template
tags: [addon, template, agentbrain]
status: active
id: 79a1d90e-43a6-5d2b-b9e9-ba38c4fa9802
---

# Your Addon Name

Short summary of what the addon does.

## Install

```bash
bash scripts/addons.sh install your-addon-id
```

Or manually:

```bash
bash system/addons/your-addon-id/install.sh
```

## Quick use

```bash
your-command --help
```

## Good fits

- use case one
- use case two
- use case three

## Privacy

Explain why the manifest privacy tier is `local`, `sends-docs`, or `sends-all`.

## Finding the brain from a script

An addon runs from the framework (`system/addons/<id>`), from the vault
(`vault/addons/<id>`) or from its own repository. Never walk up alone; the
runner hands you the brain root:

```bash
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BRAIN_ROOT="${AGENTBRAIN_DIR:-$(cd "$HERE/../../.." && pwd)}"
# shellcheck source=scripts/lib/vault.sh
. "$BRAIN_ROOT/scripts/lib/vault.sh"
```

In a source checkout, `check-addon-brain-root.sh` fails a script that
references `scripts/lib/` without reading `AGENTBRAIN_DIR`.
