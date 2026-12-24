# VOLENT

VOLENT runs AI agents in a sealed VM where nothing leaves except to sites you allowed, risky steps wait for a person's OK, and every run ends with a signed record you can verify. Free on your own machine, no sign-up; hosted for teams from $29/month.

This repo is the Omarchy plugin: a VOLENT icon in the bar that sets up, verifies and starts a volary (one VOLENT VM) on your machine under KVM, as your user.

<!-- TODO: docs/demo.gif — terminal recording: volent up -> healthy -> status -> down (about 20 s) -->
<!-- ![volent up, status and down in a terminal](docs/demo.gif) -->

## What you get

- **A sealed VM on this machine.** Agents work inside it, and the only way out is a gate that refuses every site you haven't allowed.
- **A person's OK before risky steps.** Actions you mark as risky, such as payments, wait until someone approves them.
- **A signed record of every run.** Each run ends with a record anyone can verify offline. The image itself is signature-checked before every start.

## Quick start

```sh
omarchy plugin add https://github.com/vinpatel/omarchy-volent --enable
```

Then click the VOLENT icon in the bar. The first click:

1. adds QEMU and UEFI firmware if this machine lacks them (Omarchy asks for your password once);
2. adds the `volent` command to `~/.local/bin`;
3. downloads the public preview image, checks its signature and hash, starts it, and waits until it is healthy.

Right-click stops it; middle-click follows its console log. From a terminal: `volent up`, `volent status`, `volent down`.
If something stops it, the icon shows **needs attention**: click it and VOLENT fixes what it can (see [Troubleshooting](#troubleshooting)).

Learn more at [volent.dev](https://volent.dev). Proof: every run is signed; see [volent.dev](https://volent.dev/benchmarks/).
Hosted for teams: [volent.dev/pricing](https://volent.dev/pricing/). On a Mac or another Linux, use [volent-cli](https://github.com/vinpatel/volent-cli).

## What happens when an agent misbehaves

- **It tries to reach somewhere it shouldn't.** Every outbound call goes through one
  deny-by-default gate. Anything not allowed is refused inside the VM.
- **The VM dies mid-task.** Every side effect is journaled. On restart the run resumes
  and a finished step is never done twice.
- **It wants to do something risky.** Actions you list under `approval.required_for`
  (payments, for example) wait for a person to approve them.
- **You need to know what it did.** Each run ends with a signed record that anyone can
  verify offline.

## Proof

Each figure names the image and the date it was measured on.

1. **Gate refusals, measured inside the VM.** A scripted agent tried 28 places a volary must
   never reach: all 28 refused in 3 of 3 runs, and a packet capture saw none leave.
   (image dee0f9d0, 2026-10-29) [evidence](https://volent.dev/benchmarks/#refusal-inguest)
2. **Crash recovery.** The VM was killed with kill -9 at five points: 6,000 of 6,000 steps
   recovered, 0 repeated. (image ea577b4a, 2026-11-09) [evidence](https://volent.dev/benchmarks/#release-image)
3. **Density.** 150,000 idle agents in one VM at about 4.9 KB each (729.7 MB total).
   (phase-7 image, 2026-10-18) [evidence](https://volent.dev/benchmarks/#idle-100k)
4. **Cold start.** About 4 s to first heartbeat (4.135 s) on a 2014 test server.
   (image ea577b4a, 2026-11-09) [evidence](https://volent.dev/benchmarks/#release-image)
5. **Release checks.** The 1.0.0 image passed 47 of 47 release checks.
   (image afd190a7, 2026-11-17) [evidence](https://volent.dev/benchmarks/#v1-release)

Figures 1 to 4 come from images built before 1.0.0. They have not been re-run on 1.0.0 yet.

## Models

Anthropic, OpenAI, and any OpenAI-compatible endpoint: Gemini, Groq, OpenRouter, Together,
vLLM, Ollama. A mock model is built in for tests that need no key.

## Commands

| command | what it does |
|---|---|
| `volent fetch [--yes]` | downloads the public preview image, verifies it, keeps it in `~/.local/share/volent/images/preview` |
| `volent up [--image PATH\|DIR]` | verifies the image, boots it under QEMU/KVM as you, waits until the volary reports healthy, prints where its control API is |
| `volent status [--short]` | whether a volary is running, its port, and its health document |
| `volent logs [-f] [-n N]` | the volary's serial console |
| `volent down` | stops it and deletes its scratch disk and credential |
| `volent verify [--image PATH\|DIR]` | the verification step alone; boots nothing |
| `volent request` | opens the contact form for getting the image |
| `volent doctor [--fix]` | checks everything that can stop a start; `--fix` repairs it (see Troubleshooting) |
| `volent report` | shows what `volent doctor` sees and saves it to a file, then opens this README's troubleshooting section and a GitHub issue; the doctor output goes into the issue only if you say yes; sends nothing |

Before booting, `volent up` checks that the image manifest's ed25519 signature verifies
against a public key pinned in `bin/volent` (never downloaded), and that the disk's sha256
matches the signed manifest. If either check fails, it boots nothing. Each `up` runs on a
throwaway overlay with a new random API credential, and the control API is forwarded to
`127.0.0.1` only (first free port from 47800):

```sh
curl -H @"$HOME/.local/state/volent/node/auth-header" http://127.0.0.1:47800/v1/system/health
```

## Getting the image

**The public preview.** In a terminal, `volent up` (and the bar icon) downloads it when no image is here yet; `volent fetch`
gets it on its own. The preview is the 1.0.0 image signed with development keys (see Limits), so treat it
as a local trial, not a production trust anchor. It is about 130 MB. `VOLENT_NO_FETCH=1` stops `up` from
downloading it, and `volent fetch` on its own asks first (`--yes` skips the question in scripts).

Nothing downloaded is trusted until it checks out:

- The manifest's ed25519 signature must verify against the key pinned in `bin/volent`, before any
  field of it is read.
- The disk must hash to the sha256 in that signed manifest.
- The label (`channel`, `sb_key_provenance`) is read from the signed text and shown before the
  download and on every `up`.
- A preview older than one this machine has already had is refused, so a stale mirror cannot roll it
  back. `VOLENT_ALLOW_OLDER=1` overrides this on purpose.
- Downloads are HTTPS only. A failed or refused download leaves the previous preview in place.

**A production image** comes after sign-up at <https://app.volent.dev/signup> and a short call.
Put the three files you receive in `~/.local/share/volent/images/`, or anywhere and pass `--image DIR`:

    volent-<version>-x86_64.qcow2        (or .raw)
    volent-<version>-x86_64.manifest
    volent-<version>-x86_64.manifest.sig

## Limits

- **x86_64 Linux with KVM only.** `/dev/kvm` must be usable by your user. No ARM, no macOS
  or Windows hosts.
- **No GPU** passthrough.
- **No clustering.** One volary per machine; there is no multi-host scheduler.
- **1.0.0 is signed with development Secure Boot keys.** Those keys are public and protect
  nothing. `volent up` boots it with plain UEFI firmware, says so every time, and the
  volary reports that boot profile in its attestation.

## Install

On Omarchy, one command:

```sh
omarchy plugin add https://github.com/vinpatel/omarchy-volent --enable
```

A VOLENT icon appears in the bar:

| click | what happens |
|---|---|
| left | starts a node (first time: sets everything up, see Quick start), or shows its status; when it needs attention, fixes it |
| right | stops the node; when none is running, opens help (troubleshooting and a prefilled issue to review) |
| middle | follows the node's console log |

The first time it runs in a terminal, `volent` adds itself to `~/.local/bin` so you can type
`volent` anywhere (never over an existing file; `VOLENT_NO_LINK=1` turns this off).

It needs KVM and QEMU. If QEMU or its UEFI firmware is missing, `volent up` adds the Arch
packages `qemu-base` and `edk2-ovmf` with Omarchy's own package helper, which asks for your
password. Outside a terminal, or with `VOLENT_NO_INSTALL=1`, it prints what to install instead. It also uses `openssl`,
`curl` and coreutils, which Omarchy already has. Everything it writes lives under
`~/.local/state/volent`.

Optional settings: `VOLENT_IMAGES_DIR`, `VOLENT_PORT`, `VOLENT_MEM_MB` (default 2048),
`VOLENT_CPUS` (default 2), `VOLENT_TIMEOUT` (seconds, default 180), `VOLENT_NO_BROWSER=1`,
`VOLENT_NO_LINK=1` (no `~/.local/bin` link), `VOLENT_NO_FETCH=1`, `VOLENT_NO_INSTALL=1`,
`VOLENT_PREVIEW_URL` (where `fetch` looks; the signature check does not depend on it).

## Troubleshooting

Run `volent doctor` (or `volent help`). It checks, in order, everything that can stop a
start, and prints ✓ or one line with the exact fix. `volent doctor --fix` repairs what it can.
When `volent up` (or a click on the icon) fails, it runs the same checks by itself, fixes
what is safe, and starts again; if that is not enough, the icon shows **needs attention**,
and a click on it runs `volent doctor --fix` in a terminal.

| check | if it fails |
|---|---|
| Omarchy desktop | Only the bar icon needs Omarchy; the `volent` command works on any Linux with KVM. |
| QEMU and UEFI firmware | Missing on a fresh Omarchy. `volent doctor --fix` offers to add the Arch packages `qemu-base` and `edk2-ovmf` (asks for your password). |
| CPU virtualization | Turn on Intel VT-x or AMD-V (SVM) in the firmware (BIOS/UEFI) setup and reboot. Inside a VM, turn on nested virtualization. |
| `/dev/kvm` usable by you | Missing: as above. Not usable: `volent doctor --fix` offers to add you to the `kvm` group (password); then log out and back in once. |
| Disk space and folders | About 1 GB free is needed. A folder left owned by root (from running volent as root) is offered back to you (password). |
| Leftovers of a crashed run | A stale pid file, scratch disk or console-log reader, a half-finished download: removed automatically. |
| Image source reachable | Needed only for the first download. Check your connection, proxy or firewall; a failed download is retried. |
| Image signature and sha256 | A damaged or half-downloaded preview is downloaded again and checked. An image you supplied yourself is never changed: get a fresh copy. |
| Control port | If 47800 is taken, the next free port is used; if a whole range is taken, one above 49152. |
| Why the last start stopped | The last error, in plain words (for example: another VM program such as VirtualBox holds the CPU's virtualization; not enough memory, try `VOLENT_MEM_MB=1024 volent up`), and the console's last complaint (`volent logs`). |

Things that need your password are never done silently: in a terminal you get one
question; without one, a notification whose button opens a terminal running the fix.

Still stuck? `volent report`, or right-click the icon while it is stopped. In a terminal it
shows what `volent doctor` sees (your home folder, user and host names taken out) and saves
it to `~/.local/state/volent/report.md`. Then it opens this section and a
[GitHub issue](https://github.com/vinpatel/omarchy-volent/issues/new); the doctor output is
put in the issue only if you answer yes. Read it, change anything, and submit it only if you
want to. Nothing is sent by the plugin, and it has no telemetry or trackers.

## Remove

```sh
volent unlink        # only if you linked it to your account: stops the background connection
volent down
omarchy plugin remove dev.volent.omarchy
rm -f ~/.local/bin/volent
```

Images in `~/.local/share/volent/images/` are left alone; delete that folder to free the space.

## Licence

MIT (see `LICENSE`) for this CLI and plugin. The Volent image is not part of this
repository and is licensed separately.

The image contains open-source software: the Linux kernel, GRUB, glibc, Erlang/OTP,
Elixir, wasmtime and more. Every component's licence text is in
`volent-<version>-THIRD-PARTY-NOTICES.txt`, and the corresponding source (with the
patches applied and the kernel configuration used) is in `volent-<version>-sources.tar`.
Both are published next to the image in the same release.
