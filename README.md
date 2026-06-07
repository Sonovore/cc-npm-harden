# cc-npm-harden

Supply-chain hardening for [Claude Code](https://claude.com/claude-code), packaged
as a single-plugin marketplace. It's **maintenance you run across repositories** —
not a skill you load into one project. It adds:

- **Execution hardening** — stop dependency install scripts from running (npm
  `ignore-scripts`; pnpm's built-in `onlyBuiltDependencies` allowlist).
- **Update cooldowns** — refuse to install any version published in the last 7
  days, so the smash-and-grab malicious releases (usually yanked within hours)
  never reach you. The catch this plugin solves: **the config differs by
  ecosystem and pnpm major version** — different file, key, and unit.
- **Renovate two-lane policy** — slow lane (7-day cooldown on every ecosystem) +
  fast lane (security CVEs bypass the cooldown), one config per repo.

## The version trap it handles for you

Same intent, different config — get any cell wrong and the cooldown silently does nothing:

| Ecosystem | Cooldown file | Key | Unit | Value (7 days) |
|-----------|---------------|-----|------|----------------|
| npm (≥ 11.10.0) | `.npmrc` | `min-release-age` | **days** | `7` |
| pnpm **11+** | `pnpm-workspace.yaml` | `minimumReleaseAge` | **minutes** | `10080` |
| pnpm **10.x** | `.npmrc` | `minimum-release-age` | **minutes** | `10080` |
| pnpm **< 10** | — | unsupported → upgrade pnpm or use Renovate | — | — |
| uv / Python | `pyproject.toml` `[tool.uv]` | `exclude-newer` | absolute date | `today − 7d` |

A helper script (`detect-pkg-hardening.sh`) detects the package manager and pnpm
major version and prints the exact file, key, unit, and snippet to apply — plus a
freshly computed `today − 7d` cutoff for uv.

## Install

```text
/plugin marketplace add Sonovore/cc-npm-harden
/plugin install cc-security@cc-npm-harden
```

Then restart Claude Code. The `supply-chain-harden` skill activates when you ask
Claude to "harden", "lock down dependencies", "add a dependency cooldown", "set up
Renovate", or audit npm/pnpm/uv projects.

## Use the detector standalone (no plugin needed)

```bash
# report mode — prints the right config for this project, changes nothing
plugins/cc-security/skills/supply-chain-harden/scripts/detect-pkg-hardening.sh <project-dir>

# create configs only when ABSENT (refuses to clobber existing config)
plugins/cc-security/skills/supply-chain-harden/scripts/detect-pkg-hardening.sh --write <project-dir>
```

## What's inside

```
plugins/cc-security/skills/supply-chain-harden/
├── SKILL.md                          guided runbook + guardrails
├── scripts/detect-pkg-hardening.sh   version-aware config detector
├── references/runbook.md             rationale, appendices, monorepo/submodule edge cases
└── templates/                        npm · pnpm 11 · pnpm 10 · uv · Renovate
```

## Guardrails (the skill enforces these)

Works on a `chore/supply-chain-hardening` branch, commits locally, and **never**
pushes, opens PRs, enables the Renovate bot, or touches secrets without explicit
human confirmation. Bot enablement is human-only by design.

## License

MIT — see [LICENSE](LICENSE).
