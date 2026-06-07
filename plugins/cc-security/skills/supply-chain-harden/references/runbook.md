# Supply-Chain Hardening — Reference Runbook

Detailed rationale and appendices for the `supply-chain-harden` skill. The
SKILL.md is the procedure; this is the "why" and the per-ecosystem detail.
Templates live in `../templates/`; the version detector is
`../scripts/detect-pkg-hardening.sh`.

All config was verified against the canonical docs (npmjs.com,
docs.renovatebot.com, docs.astral.sh, pnpm.io) at authoring time.

---

## Why two layers (package-manager config AND Renovate)

The package-manager cooldown (`.npmrc` `min-release-age`, pnpm
`minimumReleaseAge`, uv `exclude-newer`) is the **real backstop**: it applies
during resolution, including transitive deps pulled in at lockfile-generation
time. Renovate's `minimumReleaseAge` gates the updates Renovate **proposes** but
does **not** reliably cover transitive deps (Renovate disables release-age on
lockfile-maintenance/pin updates and delegates to the package manager).
Renovate's own docs recommend setting the cooldown in **both** places. So:
package-manager config = the floor; Renovate = the PR policy + fast lane for CVEs.

---

## The pnpm version trap (the reason the helper exists)

pnpm's cooldown is **not** npm's. Three differences, each silent if wrong:

1. **Key**: `minimumReleaseAge` (camelCase), not `min-release-age`.
2. **Unit**: MINUTES, not days. 7 days = **10080**.
3. **Location by major version**:
   - **pnpm 11+** → `pnpm-workspace.yaml` (npmrc support for pnpm-only settings
     is being retired). Use `../templates/pnpm-workspace.snippet.yaml`.
   - **pnpm 10.x** → `.npmrc` as `minimum-release-age=10080`. Use
     `../templates/npmrc-pnpm10.snippet`.
   - **pnpm <10** → not supported. Upgrade pnpm, or rely on Renovate's cooldown.

**Script execution**: pnpm 10+ does **not** run dependency build scripts by
default — so there is no `ignore-scripts` to set. Instead you ALLOWLIST the few
packages that legitimately build (native modules) via `onlyBuiltDependencies` in
`pnpm-workspace.yaml`. `strict-dep-builds=true` makes pnpm error on
non-allowlisted build scripts; `false` silently skips them.

The detector reads the version from the `packageManager` field first (e.g.
`"packageManager": "pnpm@10.4.1"`), falling back to `pnpm --version`.

---

## Appendix A — npm `.npmrc`

`../templates/npmrc`. Requires npm ≥ 11.10.0 (`engine-strict=true` +
`engines.npm>=11.10.0` makes an old npm fail loudly instead of silently ignoring
the cooldown). Keys: `engine-strict`, `ignore-scripts`, `save-exact`,
`min-release-age=7` (DAYS). Known npm/cli#9005: a `~` range can trip a spurious
age error — pin that dep exactly (you have `save-exact` anyway).

**Native-module loop** (after `ignore-scripts`): `npm ci`, run build/tests, then
`npm rebuild <pkg>` for each native module that broke (sharp, bcrypt, sqlite3,
canvas, fsevents, node-gyp-based). If rebuild is still suppressed:
`npm rebuild <pkg> --ignore-scripts=false --foreground-scripts`. Never disable
`ignore-scripts` globally to "fix" a build. esbuild needs no rebuild (binary
ships via optionalDependencies).

**ETARGET on `npm ci`**: the known `min-release-age` × existing-lockfile
interaction. Run a one-time `npm install` to let the lockfile settle on aged
versions, then re-run `npm ci`. Record that it happened.

## Appendix B — Renovate `renovate.json5`

`../templates/renovate.json5`. Works on GitHub and Bitbucket. `config:best-practices`
+ `minimumReleaseAge: "7 days"` + `internalChecksFilter: "strict"` (slow lane);
`osvVulnerabilityAlerts` + `vulnerabilityAlerts` (fast lane); `dependencyDashboard`
(break-glass). One config per **git repo root** (not per monorepo subdir, not
inside submodules — those are separate repos needing their own config).

**Bot enablement is human-only.** GitHub: install `github.com/apps/renovate`,
grant the repo, enable native vulnerability alerts (covers transitive CVEs).
Bitbucket: add the Mend app to the workspace, grant the Renovate user access.
Because the config is committed to the default branch, Renovate onboards directly
(no "Configure Renovate" PR); first run creates the Dependency Dashboard issue.

## Appendix C — uv `[tool.uv]`

`../templates/pyproject-uv.snippet.toml`. Phase 0 (always): `uv lock` +
`uv sync --locked`, commit `uv.lock`. Phase 1 (cooldown): merge
`exclude-newer = "<today−7d>"` into `[tool.uv]` (do not create a duplicate table).
`exclude-newer` is an **absolute** cutoff, not a rolling window — bump it
periodically, or prefer Renovate's rolling `minimumReleaseAge` for PyPI and keep
`exclude-newer` only for reproducible "resolve as of date X" builds. The detector
computes the date; CLI equivalent `uv lock --exclude-newer <date>` /
`UV_EXCLUDE_NEWER`. Works on any PEP 621 project (setuptools, hatchling, etc.) —
uv reads static metadata, no uv-native build backend required.

## Appendix D — pnpm

See "The pnpm version trap" above. Templates:
`../templates/pnpm-workspace.snippet.yaml` (pnpm 11+) and
`../templates/npmrc-pnpm10.snippet` (pnpm 10.x). Verify with
`pnpm install --frozen-lockfile` (the cooldown affects future resolutions, not
the already-locked install, so a frozen install stays green).

---

## Edge cases worth remembering

- **Monorepos**: `.npmrc` is per package dir (sibling of each `package.json`);
  `renovate.json5` is ONE per git-repo root and auto-discovers all manifests.
- **Submodules** are independent repos (own remote): harden in their own tree on
  their own branch, give them their own `renovate.json5`, and do **not** commit
  the parent's submodule-pointer bump (it couples the parent to an unpushed branch).
- **Untracked package files**: hardening may be the first commit of a previously
  untracked `package.json` — flag it; the user may not have intended to track it.
- **`node_modules` not gitignored**: stage config files explicitly; never `git add -A`.
- **Pre-existing test failures**: prove they're pre-existing (config-only change,
  lockfile untouched) and report as such — never claim a fix you didn't make.
