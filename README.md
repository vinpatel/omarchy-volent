# Volent

**An operating system for AI agents: run thousands of them in one sealed VM, where every outbound call passes one gate and every run ends with a signed record.**

Free to start, nothing to set up. Click the VOLENT icon in the Omarchy bar and sign in:
your agents run in a sealed volary we host for you, and the bar shows when one is waiting
for your OK.

<!-- TODO: docs/demo.gif — bar click -> sign in -> status -> an approval (about 20 s) -->

Instead of containers on a cluster, Volent gives agents a whole OS. A **volary** is one
Volent VM: hardened Linux with its own PID 1, no shell, no SSH, no package manager, a
read-only dm-verity root, A/B signed updates, and Secure Boot + TPM attestation. Inside,
a runtime runs the agents you declare.

This repo is the Omarchy plugin: the bar icon and the `volent` command.

## Try it

```sh
omarchy plugin add https://github.com/vinpatel/omarchy-volent --enable
```

Click the VOLENT icon in the bar. The first time it asks how you want it:

- **Hosted** (the default): a terminal shows a code and opens your browser; create your free
  account (or log in), check the code, press Sign in. Nothing is installed on this computer
  and nothing runs in the background.
- **On this computer** (no account): it adds QEMU and UEFI firmware if they are missing
  (Omarchy asks for your password), gets the image from VOLENT, verifies it, and boots it.
  See [On this computer](#on-this-computer).

After that, a click opens the VOLENT menu: status, open VOLENT, approvals waiting, agent steps.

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
| `volent login` | sign in (free): shows a code, opens your browser, waits for you to approve it |
| `volent status [--json]` | your account, your volaries, and how many steps wait for your OK |
| `volent use NAME` | pick the volary the other commands use |
| `volent approvals [--all]` | what is waiting for your OK (decide in the browser: `volent open approvals`) |
| `volent logs [AGENT] [-n N]` | an agent's recent steps |
| `volent open [approvals]` | open VOLENT in your browser |
| `volent menu` | the bar menu |
| `volent logout` | revoke this computer's sign-in and forget it |

The sign-in is a token in `~/.config/volent/token` (mode 600), shared with the `volent`
command for macOS, Windows and other Linux. It expires, you can revoke it under Settings in
VOLENT, and it is only ever sent to the address it was issued by, over HTTPS. It is never
printed and never put in a program's arguments. `VOLENT_CONTROL_URL` points the command at
another VOLENT address (https only; `http://localhost` for development).

## On this computer

No account needed. `volent help --local` lists the commands:

| command | what it does |
|---|---|
| `volent up [--image PATH\|DIR]` | verifies the image, boots it under QEMU/KVM as you, waits until it reports healthy |
| `volent fetch [--yes]` | gets the current image from VOLENT and verifies it before keeping it |
| `volent status --local` | whether the volary here is running, its port, and its health |
| `volent logs --local [-f] [-n N]` | its serial console |
| `volent down` | stops it and deletes its scratch disk and credential |
| `volent verify [--image PATH\|DIR]` | the verification step alone; boots nothing |
| `volent link` / `volent unlink` | show this machine's volary in your VOLENT account, or stop (optional) |

Before booting, `volent up` checks that the image manifest's ed25519 signature verifies
against a public key pinned in `bin/volent` (never downloaded), and that the disk's sha256
matches the signed manifest. If either check fails, it boots nothing. Each `up` runs on a
throwaway overlay with a new random API credential, and the control API is forwarded to
`127.0.0.1` only (first free port from 47800):

```sh
curl -H @"$HOME/.local/state/volent/node/auth-header" http://127.0.0.1:47800/v1/system/health
```

**The image** comes from VOLENT (`volent fetch`, or `volent up` in a terminal when there is
none yet). VOLENT only says where it is; nothing downloaded is trusted until it checks out:

- The manifest's ed25519 signature must verify against the pinned key before any field of it is read.
- The disk must hash to the sha256 in that signed manifest.
- An image older than one this machine already had is refused (`VOLENT_ALLOW_OLDER=1` overrides).
- HTTPS only; when you are signed in, the sign-in goes to VOLENT and never to the file store it
  redirects to. A failed or refused download leaves the previous image in place.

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
| left | the VOLENT menu (the first time: sign in, or run it on this computer) |
| middle | the current volary's recent agent steps |
| right | open VOLENT in the browser |

The first time it runs in a terminal, `volent` adds itself to `~/.local/bin` so you can type
`volent` anywhere (never over an existing file; `VOLENT_NO_LINK=1` turns this off). It uses
`curl` and `jq`, which Omarchy already has. Only "On this computer" adds packages
(`qemu-base`, `edk2-ovmf`) and needs KVM.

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

The image contains open-source software: the Linux kernel, GRUB, glibc, Erlang/OTP,
Elixir, wasmtime and more. Every component's licence text is in
`volent-<version>-THIRD-PARTY-NOTICES.txt`, and the corresponding source (with the
patches applied and the kernel configuration used) is in `volent-<version>-sources.tar`.
Both are published next to the image in the same release.
