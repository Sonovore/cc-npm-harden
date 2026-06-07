---
name: supply-chain-harden
description: Run supply-chain hardening as cross-project MAINTENANCE — execution hardening (npm ignore-scripts / pnpm onlyBuiltDependencies) plus update cooldowns (npm min-release-age, pnpm minimumReleaseAge, uv exclude-newer) and a Renovate two-lane policy, across one or many repos. Use when the user asks to "harden", "supply-chain", "lock down dependencies", "add a dependency cooldown", "set up Renovate", or audit npm/pnpm/uv projects for install-time attack surface. NOT a per-project skill — it operates on repos from the outside.
---

# Supply-Chain Hardening (cross-project maintenance)

This is **maintenance you run across repositories**, not a skill loaded into one
project. Goal: automate **Phase 0–1** hardening (execution hardening + update
cooldowns) with verification after each step, stopping at human-gated boundaries.

The hard part this skill exists to get right: **the correct config differs by
ecosystem and, for pnpm, by major version.** Same intent, different file, key,
and unit. Use the helper — don't hand-pick from memory.

| Ecosystem | Cooldown file | Key | Unit | Value (7d) |
|-----------|---------------|-----|------|-----------|
| npm (≥11.10.0) | `.npmrc` | `min-release-age` | **days** | `7` |
| pnpm **11+** | `pnpm-workspace.yaml` | `minimumReleaseAge` | **minutes** | `10080` |
| pnpm **10.x** | `.npmrc` | `minimum-release-age` | **minutes** | `10080` |
| pnpm **<10** | — | unsupported → upgrade or use Renovate | — | — |
| uv / Python | `pyproject.toml` `[tool.uv]` | `exclude-newer` | absolute date | `today−7d` |

## The helper does the version detection for you

```bash
scripts/detect-pkg-hardening.sh <project-dir>          # report: prints exact file+snippet
scripts/detect-pkg-hardening.sh --write <project-dir>  # create configs only when ABSENT
```

It detects npm vs pnpm vs yarn/bun vs uv, reads the pnpm **major version**
(`packageManager` field first, else `pnpm --version`), checks npm ≥ 11.10.0, and
emits the right target file, key, and unit — plus a freshly computed
`today−7d` cutoff for uv. Run it per repo; apply with judgment (see guardrails).

## Guardrails (read before doing anything)

1. **Branch, don't touch main.** Work on `chore/supply-chain-hardening`, commit locally.
2. **Never push / open PRs / enable the Renovate bot without explicit confirmation.**
   Committing the config is fine; publishing and bot authorization are human-only.
3. **Never touch secrets** — no `.env`, tokens, SSH keys, `~/.npmrc` auth lines.
4. **Don't change the policy dials** (7-day cooldown, the flag set). If tempted, STOP and ask.
5. **Installs execute third-party code by design** (`npm ci`, `uv sync`). Expected.
   But unexpected network/credential access → stop and report.
6. **Dirty tree → stash or report first.** Never mix unrelated WIP into the hardening commit.
7. **When the fix isn't obvious, flag — don't force.** Failed acceptance → report, not a hack.

## Prerequisites (report; don't silently upgrade)

- `node -v`, `npm -v` — npm must be **≥ 11.10.0** (below it, `min-release-age` is
  silently ignored). If older, report; upgrade only with the user's approval.
- `uv --version` for Python repos. `pnpm --version` for pnpm repos.

## Procedure (per repo — treat each independently; one failing must not block others)

1. **Discover & classify.** Find `package.json` / `pyproject.toml` (exclude
   `node_modules`, `.venv`, vendored `build/_deps`/`*-src` build artifacts).
   A repo can be both npm/pnpm and uv. Submodules are independent repos —
   harden them in their own tree, and don't auto-commit the parent's pointer bump.
2. **Branch.** `git checkout -b chore/supply-chain-hardening` (stash unrelated dirty WIP first).
3. **Get the config.** Run the helper on the repo dir.
4. **Apply (merge, don't clobber).**
   - **npm:** write/merge `.npmrc` (`templates/npmrc`), add `engines.npm>=11.10.0`,
     then `rm -rf node_modules && npm ci`. Run build + tests. **Native-module loop:**
     `ignore-scripts` blocks native builds — `npm rebuild <pkg>` the ones that
     legitimately need it (sharp/bcrypt/sqlite3/canvas/fsevents/node-gyp). Record
     the list (your de-facto native allowlist). Don't disable ignore-scripts to "fix" it.
   - **pnpm:** apply the version-correct cooldown (helper says which file). Script
     hardening is built in on pnpm 10+ — allowlist real native builders in
     `pnpm-workspace.yaml` `onlyBuiltDependencies` (see `templates/pnpm-workspace.snippet.yaml`).
     Verify with `pnpm install --frozen-lockfile`. (esbuild ships its binary via
     optionalDependencies — usually no rebuild needed.)
   - **uv:** `uv lock && uv sync --locked` (Phase 0, commit `uv.lock`). Add
     `[tool.uv] exclude-newer` (Phase 1, `templates/pyproject-uv.snippet.toml`,
     date from the helper), re-lock, re-sync.
5. **Renovate (Task 2, partially human-gated).** Drop `templates/renovate.json5`
   at the **repo root** (one per git repo — Renovate doesn't recurse into
   submodules or monorepo subdirs for config). If a Renovate config already
   exists, **STOP and report** (merging needs human eyes). Validate:
   `npx --yes --package renovate renovate-config-validator`. **Bot enablement is
   human-only** — emit the checklist (GitHub: install `github.com/apps/renovate`;
   Bitbucket: add the Mend app to the workspace, grant the Renovate user).
6. **Baseline audit (Task 4, read-only).** `npm audit` / `pnpm audit` (report
   only — never `--fix`, it fights the cooldown). `uv pip list --outdated`.
7. **Commit** the config files on the branch (stage explicitly — never `node_modules/`).
   Match pre-change pass/fail state; **do not claim you fixed pre-existing failures.**

## Acceptance criteria

- npm: `npm config get ignore-scripts`→`true`, `min-release-age`→`7`,
  `save-exact`→`true`; build/test match pre-change state; native-rebuild list reported.
- pnpm: cooldown key present in the version-correct file; `pnpm install --frozen-lockfile` clean.
- uv: `uv lock` + `uv sync --locked` succeed; `exclude-newer` ≈ today−7d present; `uv.lock` committed.
- Renovate: validator passes; `renovate.json5` committed; human bot-enablement checklist in the report.

## Out of scope (do not attempt)

Enabling/authorizing the Renovate bot · anything touching secrets/vaults · changing
the cooldown or flag set · pushing/PRs/publish · setting npm config `--location=global`.

## Final report

Per-repo table (Repo · Type · T1 · T2 · T3 · T4 · rebuilt native pkgs · flags/STOPs),
plus the consolidated human bot-enablement checklist, prerequisite findings, anything
flagged-not-forced, and confirmation nothing was pushed and no secrets were touched.

See `references/runbook.md` for the full appendices and rationale.
