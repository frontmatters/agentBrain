---
date: 2026-10-15
type: system
tags: [ssh, devices, tooling]
id: 8183c4c0-0c66-5cdd-b5b8-1b305eae5736
---

# SSH host aliases

The public mechanism is `brain ssh-hosts show|check|apply [--dry-run]`. Host data is **never shipped**: each user supplies `vault/config/ssh-hosts.json` and device notes under `vault/devices/` (both private). See `ssh-hosts.example.json` for the source format.

Each source row selects an `alias`, a device note filename (without `.md`), and a route: `tailscale` reads `tailscale_ip`, `lan` reads `lan_ip`, `mdns` reads `mdns`. The note must also have `ssh_user` in its frontmatter. Only simple scalar values are read; missing or unverified values fail closed. There is no default username or key. Add a host once to the device inventory, then reference its slug in this private routing list; addresses are never duplicated in the list.

`apply` writes only `~/.ssh/config.d/agentbrain-hosts.conf` and adds a single `Include` line at the top of `~/.ssh/config`. It refuses aliases already claimed by a manually maintained `Host` stanza (including local Include files); migrate those stanzas consciously before applying. Run `show` or `apply --dry-run` to preview. `check` is read-only and reports local drift; it is opt-in, not part of the default doctor because other machines may not use SSH.

The generated snippet contains only `Host`, `HostName`, and `User` plus a closing `Host *` to reset the parser for the caller's remaining config. SSH key pairs, known_hosts and authorized_keys stay machine-local. Each machine must have its own public key authorized on the destination. Syncing the private vault distributes *information*, not access. The script never SSHes to a host, installs keys, or modifies the remote machine. It validates a candidate config via `ssh -G` and atomically replaces the generated snippet. Back up/manual migration of pre-existing aliases is the operator's responsibility.

On each machine: sync the private vault, run `brain ssh-hosts apply --dry-run`, resolve any collisions, run `brain ssh-hosts apply`, then `brain ssh-hosts check` and test each connection. This workflow deliberately does not run automatically during setup or a vault pull.

## Host lifecycle policy

This resource-specific contract follows [`system/cli-lifecycle-policy.md`](../cli-lifecycle-policy.md). It does not claim that all lifecycle actions below are automated.

**Boundary:** `brain ssh-hosts` owns only its private route list (`vault/config/ssh-hosts.json`) and the generated local Include. Device notes are the source of truth for host identity, verified addresses and SSH user; each machine owns its keys, `known_hosts` and other SSH settings. No action may change remote `authorized_keys`, Tailscale enrollment, system services, firewall settings or other hosts' configs implicitly.

| Event | Required action | Must not happen implicitly |
|---|---|---|
| Add | Verify the device and SSH user, create/update its private device note, opt its alias into the private route list, preview/apply locally, test login. | Invent a missing address/user, copy a private key or distribute access. |
| Edit address/user | Update the device note; preview and apply on each opted-in machine, test that the resolved destination is the intended host. | Silently change a host key trust decision or assume an old IP still belongs to it. |
| Edit alias/route | Change only the private route row; check for collisions before apply. | Replace a manually maintained `Host` stanza. |
| Remove alias | Remove its row and re-apply locally. The device note stays if the device still exists. | Delete the note or revoke an SSH key without a separate authorization. |
| Retire device | Mark the device note retired, remove its SSH route rows, apply on each machine; review remote key removal separately. | Delete history or remotely wipe the host. |

An `apply` is **local and explicit**, never a network-wide push. `check` is read-only. A change to the private vault becomes available elsewhere only after vault sync **and** `apply` on that machine. Failed validation or an alias collision leaves the existing config intact. Device notes are not renamed just to rename an SSH alias: note paths carry stable IDs and links.

**Current implementation:** `show`, `check`, `apply` and `apply --dry-run` implement the render and collision/validation gates; a device with `status: retired` is rejected until its routes are removed. Add/edit/remove currently mean editing the private route list and device note by hand; dedicated CRUD subcommands are not yet implemented. Do not present this policy as automation that already exists.
