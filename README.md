# mac-nix-bootstrapper

> **⚠️ WARNING — EXPERIMENTAL & PARTIALLY UNTESTED**
>
> This bootstrapper is not yet fully tested. Use with caution: review the scripts before running, test in a disposable or non-production environment (VM or spare machine), and ensure you have backups. The author and maintainers accept no responsibility for unintended system changes.

> Bootstrap a modern macOS machine into a nix-darwin + Home Manager setup with an idempotent, confirm-before-apply workflow.

## Quick Start

```sh
curl -fsSL https://raw.githubusercontent.com/pRizz/mac-nix-bootstrapper/main/bootstrap.sh | bash -s -- --config-repo <config-repo-url>
```

## What This Does

1. Verifies modern macOS prerequisites.
2. Installs upstream Nix (multi-user) when missing.
3. Enables `nix-command` and `flakes` when needed.
4. Installs Homebrew when missing.
5. Clones or reuses a config repo.
6. Detects values (username, home, host name, flake key slug) and asks for confirmation.
7. Saves a run snapshot and detailed logs for debugging/repeatability.
8. Runs a root activation safely, including first-run fallback behavior.

## Modes

### Interactive (default)

```sh
./bootstrap.sh --config-repo <config-repo-url>
```

Interactive mode prompts for key values and requires explicit confirmation before writing files or activating.

### Non-Interactive

```sh
./bootstrap.sh \
  --mode non-interactive \
  --config-repo <config-repo-url> \
  --config-dir <config-repo-dir> \
  --flake-key <flake-key> \
  --host-name <host-name> \
  --host-dir <host-dir> \
  --username <username> \
  --user-home <absolute-home-path> \
  --system-arch <aarch64-darwin|x86_64-darwin> \
  --yes
```

Precedence for values is:

1. CLI flags
2. Environment variables
3. Auto-detection
4. Defaults

In non-interactive mode, `--config-repo` (or `BOOTSTRAP_CONFIG_REPO`) is required unless `--config-dir` already points to an existing git repo.

## Optional SSH Setup

The wizard can optionally:

1. Generate an `ed25519` SSH key.
2. Configure `~/.ssh/config` for GitHub + macOS Keychain.
3. Add key to agent with `ssh-add --apple-use-keychain`.
4. Copy the public key to clipboard (if `pbcopy` is available).

## Artifacts And Logs

Each run writes:

- Repo-local answers snapshot: `.bootstrapper/last-run.json`
- Repo-local log: `.bootstrapper/logs/<timestamp>.log`
- User log: `~/Library/Logs/mac-nix-bootstrapper/<timestamp>.log`

All artifact paths are printed during execution.

## Known First-Run Remediations

The bootstrapper includes handling/guidance for common first-run failures:

- root activation requirement for initial switch
- flakes feature gate not enabled
- lockfile ownership mismatches
- `/etc/bashrc` and `/etc/zshrc` conflict with nix-darwin takeover
- missing `system.primaryUser` or user home definitions
- flake key vs display host name mismatches

## Public Neutrality Rule

This repository must remain host-agnostic and user-agnostic:

- no hardcoded machine names
- no personal usernames
- no personal config repo URLs

Run the neutrality check before publishing changes:

```sh
./scripts/check-neutrality.sh
```

## Local Development Checks

```sh
bash -n bootstrap.sh
./scripts/check-neutrality.sh
./tests/smoke.sh
```
