# VOLENT

Your AI agents in the bar: see which volaries are running, with a count when a payment or other risky step is waiting for your OK. Run one free on this computer with no account, or sign in for hosted from $29/month.

![VOLENT in the Omarchy bar: the shield with a count of steps waiting for your OK, its tooltip, and `volent status` / `volent approvals` in a floating terminal](preview.png)

This repo is the Omarchy plugin: a VOLENT icon in the bar and the `volent` command. Run a volary on this computer under KVM, as your user, with no account; or sign in and see the volaries VOLENT hosts for you. Click the icon for the menu, middle-click for recent agent steps, right-click to open VOLENT in the browser.

<!-- TODO: docs/demo.gif — bar click -> sign in -> status -> an approval (about 20 s) -->

## What you get

- **A sealed VM, on this machine or hosted.** Agents work inside it, and the only way out is a gate that refuses every site you haven't allowed.
- **A person's OK before risky steps.** Actions you mark as risky, such as payments, wait until someone approves them.
- **A signed record of every run.** Each run ends with a record anyone can verify offline. The image itself is signature-checked before every start.

## Quick start

```sh
omarchy plugin add https://github.com/vinpatel/omarchy-volent --enable
```

Then click the VOLENT icon in the bar. The first time it asks how you want it:

- **On this computer** (free, no account): it adds QEMU and UEFI firmware if this machine
  lacks them (Omarchy asks for your password once), adds the `volent` command to
  `~/.local/bin`, gets the image, checks its signature and hash, starts it, and waits until
  it is healthy. See [On this computer](#on-this-computer).
- **Hosted** (from $29/month): a terminal shows a code and opens your browser; create your
  account (or log in), check the code, press Sign in. Nothing is installed on this computer
  and nothing runs in the background. Sizes and prices: `volent hosted`.

After that, a click opens the VOLENT menu: status, open VOLENT, approvals waiting, agent steps,
and the volary on this computer. If a start on this computer fails, the icon shows
**needs attention**: click it and VOLENT fixes what it can (see [Troubleshooting](#troubleshooting)).

Learn more at [volent.dev](https://volent.dev). Proof: every run is signed; see [volent.dev](https://volent.dev/benchmarks/).
On a Mac or another Linux, use [volent-cli](https://github.com/vinpatel/volent-cli).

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
| `volent login` | sign in (hosted volaries from $29/month): shows a code, opens your browser, waits for you to approve it |
| `volent status [--json]` | your account, your volaries, and how many steps wait for your OK |
| `volent use NAME` | pick the volary the other commands use |
| `volent approvals [--all]` | what is waiting for your OK (decide in the browser: `volent open approvals`) |
| `volent logs [AGENT] [-n N]` | an agent's recent steps |
| `volent open [approvals]` | open VOLENT in your browser |
| `volent menu` | the bar menu |
| `volent logout` | revoke this computer's sign-in and forget it |
| `volent hosted` | sizes and prices of hosted volaries (from $29/month); opens the page, sends nothing |

The sign-in is a token in `~/.config/volent/token` (mode 600), shared with the `volent`
command for macOS, Windows and other Linux. It expires, you can revoke it under Settings in
VOLENT, and it is only ever sent to the address it was issued by, over HTTPS. It is never
printed and never put in a program's arguments. `VOLENT_CONTROL_URL` points the command at
another VOLENT address (https only; `http://localhost` for development).

## On this computer

Free, no account needed. `volent help --local` lists the commands:

| command | what it does |
|---|---|
| `volent up [--image PATH\|DIR]` | verifies the image, boots it under QEMU/KVM as you, waits until it reports healthy |
| `volent fetch [--yes]` | gets the current image (from VOLENT, or the public signed release) and verifies it before keeping it |
| `volent status --local` | whether the volary here is running, its port, and its health |
| `volent logs --local [-f] [-n N]` | its serial console |
| `volent down` | stops it and deletes its scratch disk and credential |
| `volent verify [--image PATH\|DIR]` | the verification step alone; boots nothing |
| `volent request` | opens the contact form for getting the image |
| `volent link` / `volent unlink` | show this machine's volary in your VOLENT account, or stop (optional) |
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

**The image** comes from VOLENT (`volent fetch`, or `volent up` in a terminal when there is
none yet). When VOLENT has no image to offer (or does not answer), the same command asks the
public signed release on this repo instead, the same source the `volent` command for macOS
and other Linux falls back to. Neither source is trusted until the image checks out:

- The manifest's ed25519 signature must verify against the pinned key before any field of it is read.
- The disk must hash to the sha256 in that signed manifest.
- An image older than one this machine already had is refused (`VOLENT_ALLOW_OLDER=1` overrides).
- HTTPS only; when you are signed in, the sign-in goes to VOLENT and never to the file store it
  redirects to, nor to the public release. A failed or refused download leaves the previous image in place.
- An image signed with development keys is labelled **PREVIEW, dev-signed** every time it is
  fetched, verified or started; it is never presented as a production image.

Linking is optional: `volent link` shows this machine's volary in your account (with a
sign-in, no second code). The connection runs in the background of your login session and
only ever dials out; `volent up` starts it again after a new login.

## Limits

- **On this computer: x86_64 Linux with KVM only.** `/dev/kvm` must be usable by your user. No ARM, no macOS
  or Windows hosts.
- **No GPU** passthrough.
- **No clustering.** One volary per machine; there is no multi-host scheduler.
- **1.0.0 is signed with development Secure Boot keys.** Those keys are public and protect
  nothing. `volent up` boots it with plain UEFI firmware, says so every time, and the
  volary reports that boot profile in its attestation.

## Install

```sh
omarchy plugin add https://github.com/vinpatel/omarchy-volent --enable
```

| click | what happens |
|---|---|
| left | the VOLENT menu (the first time: on this computer, or sign in for hosted); when the volary on this computer needs attention, fixes it |
| middle | the current volary's recent agent steps; signed out, the console log of the volary on this computer |
| right | open VOLENT in the browser; when this computer needs attention, opens help (troubleshooting and a prefilled issue to review) |

The first time it runs in a terminal, `volent` adds itself to `~/.local/bin` so you can type
`volent` anywhere (never over an existing file; `VOLENT_NO_LINK=1` turns this off). It uses
`curl` and `jq`, which Omarchy already has. Only "On this computer" adds packages
(`qemu-base`, `edk2-ovmf`) and needs KVM.

## Troubleshooting

Run `volent doctor`. It checks, in order, everything that can stop a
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
| Disk space and folders | About 1 GB free is needed. A dedicated VOLENT folder left owned by root (from running volent as root) is offered back to you (password). Ownership of `$HOME`, `/`, or any other shared folder is never changed. |
| Leftovers of a crashed run | A stale pid file, scratch disk or console-log reader, a half-finished download: removed automatically. |
| Image source reachable | Needed only for the first download (VOLENT, or else the public signed release). Check your connection, proxy or firewall; a failed download is retried. |
| Image signature and sha256 | A damaged or half-downloaded image is downloaded again and checked. An image you supplied yourself is never changed: get a fresh copy. |
| Control port | If 47800 is taken, the next free port is used; if a whole range is taken, one above 49152. |
| Why the last start stopped | The last error, in plain words (for example: another VM program such as VirtualBox holds the CPU's virtualization; not enough memory, try `VOLENT_MEM_MB=1024 volent up`), and the console's last complaint (`volent logs --local`). |

Things that need your password are never done silently: in a terminal you get one
question; without one, a notification whose button opens a terminal running the fix.

Still stuck? `volent report`, or right-click the icon while it is stopped. In a terminal it
shows what `volent doctor` sees (your home folder, user and host names taken out) and saves
it to `~/.local/state/volent/report.md`. Then it opens this section and a
[GitHub issue](https://github.com/vinpatel/omarchy-volent/issues/new); the doctor output is
put in the issue only if you answer yes. If you decline, or there is no terminal, the issue
opens with a generic title and without the doctor output. Read it, change anything, and
submit it only if you want to. Nothing is sent by the plugin, and it has no telemetry or trackers.

## Remove

```sh
volent logout        # if you signed in
volent unlink        # if you linked a volary on this computer
volent down          # if one runs on this computer
omarchy plugin remove dev.volent.omarchy
rm -f ~/.local/bin/volent
```

## Licence

MIT (see `LICENSE`) for this CLI and plugin. The Volent image is not part of this
repository and is licensed separately.

The image contains open-source software: the Linux kernel, GRUB, glibc and more. Every component's licence text is in
`volent-<version>-THIRD-PARTY-NOTICES.txt`, and the corresponding source (with the
patches applied and the kernel configuration used) is in `volent-<version>-sources.tar`.
Both are published next to the image in the same release.
