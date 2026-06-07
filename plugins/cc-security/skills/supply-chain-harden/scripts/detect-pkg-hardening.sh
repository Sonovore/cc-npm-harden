#!/usr/bin/env bash
# detect-pkg-hardening.sh — inspect ONE project directory and emit the correct
# supply-chain hardening config for its package manager.
#
# The whole point of this script: the right config DIFFERS by ecosystem and, for
# pnpm, by MAJOR VERSION:
#   • npm   → .npmrc  `min-release-age=7`        (unit: DAYS)    + engine-strict
#   • pnpm 11+ → pnpm-workspace.yaml `minimumReleaseAge: 10080`  (unit: MINUTES)
#   • pnpm 10  → .npmrc `minimum-release-age=10080`              (unit: MINUTES)
#   • pnpm <10 → cooldown unsupported → upgrade pnpm or rely on Renovate
#   • uv/py → pyproject [tool.uv] `exclude-newer = <today-7d>`  (absolute date)
# Getting the file, the key name, AND the unit wrong silently disables the
# cooldown — which is exactly the failure this script exists to prevent.
#
# Usage:
#   detect-pkg-hardening.sh [--write] [PROJECT_DIR]
#
# Report mode (default): detect and PRINT the target file(s) + exact snippet(s).
# Modifies nothing. This is the mode the guided skill uses — Claude/the human
# then applies with judgment (merging into existing configs, native-module loop).
#
#   --write: create config files ONLY when ABSENT. If a target already exists it
#   refuses and tells you to merge by hand (never clobbers auth/registry/policy
#   lines). pyproject/engines edits are ALWAYS left to the caller (structural
#   merge). renovate.json5 and a fresh .npmrc/pnpm-workspace.yaml are safe creates.
#
# Exit: 0 handled · 2 nothing to harden · 3 unsupported (manual action needed).

set -uo pipefail

NPM_MIN="11.10.0"          # below this, npm silently ignores min-release-age
PNPM_COOLDOWN_MIN=10080    # 7 days in MINUTES (pnpm unit)
NPM_COOLDOWN_DAYS=7        # 7 days in DAYS (npm unit)

WRITE=0
DIR="."
for a in "$@"; do
  case "$a" in
    --write) WRITE=1 ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) DIR="$a" ;;
  esac
done

[ -d "$DIR" ] || { echo "error: not a directory: $DIR" >&2; exit 3; }
DIR="$(cd "$DIR" && pwd)"
say() { printf '%s\n' "$*"; }
hr()  { printf '%s\n' "────────────────────────────────────────────────────────"; }

# 7-days-ago cutoff, portable across BSD (macOS) and GNU date.
CUTOFF="$(date -u -v-7d +%Y-%m-%dT00:00:00Z 2>/dev/null \
       || date -u -d '7 days ago' +%Y-%m-%dT00:00:00Z 2>/dev/null \
       || echo 'REPLACE_WITH_TODAY_MINUS_7_DAYS')"

ver_ge() { # ver_ge A B  → true if A >= B  (dotted numeric)
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" = "$2" ]
}

say "PROJECT: $DIR"; hr

# ── Detect Node package manager ─────────────────────────────────────────────
PM=""
[ -f "$DIR/package.json" ] && PM="npm"
[ -f "$DIR/pnpm-lock.yaml" ] && PM="pnpm"
[ -f "$DIR/yarn.lock" ] && PM="yarn"
[ -f "$DIR/bun.lockb" ] && PM="bun"

HANDLED=0
RC=0

if [ -n "$PM" ]; then
  HANDLED=1
  case "$PM" in
  npm)
    say "package manager : npm"
    NPMV="$(npm -v 2>/dev/null || echo 0.0.0)"
    if ver_ge "$NPMV" "$NPM_MIN"; then
      say "npm version     : $NPMV  (>= $NPM_MIN ✓ cooldown will be honored)"
    else
      say "npm version     : $NPMV  ⚠ BELOW $NPM_MIN — min-release-age is SILENTLY"
      say "                  IGNORED. Upgrade (npm i -g npm@latest) or the cooldown"
      say "                  is a no-op. engine-strict below makes it fail loudly."
    fi
    say ""
    say "APPLY → $DIR/.npmrc   (merge; never clobber existing auth/registry lines)"
    say "APPLY → package.json  engines: { \"npm\": \">=$NPM_MIN\" }  (merge)"
    hr
    cat <<EOF
engine-strict=true
ignore-scripts=true
save-exact=true
min-release-age=$NPM_COOLDOWN_DAYS
EOF
    hr
    say "After applying: rm -rf node_modules && npm ci  (then native-module loop:"
    say "  npm rebuild <pkg> for sharp/bcrypt/sqlite3/canvas/node-gyp builds)."
    if [ "$WRITE" = 1 ]; then
      if [ -e "$DIR/.npmrc" ]; then
        say "[--write] .npmrc EXISTS → not touching it; merge the keys above by hand."
        RC=3
      else
        { echo "engine-strict=true"; echo "ignore-scripts=true"; \
          echo "save-exact=true"; echo "min-release-age=$NPM_COOLDOWN_DAYS"; \
        } > "$DIR/.npmrc"
        say "[--write] wrote $DIR/.npmrc  (you still must merge engines into package.json)"
      fi
    fi
    ;;
  pnpm)
    PNPMV="$(grep -o '"packageManager"[^,}]*' "$DIR/package.json" 2>/dev/null \
             | grep -o 'pnpm@[0-9][0-9.]*' | sed 's/pnpm@//' | head -1)"
    [ -z "$PNPMV" ] && PNPMV="$(pnpm --version 2>/dev/null || echo '')"
    MAJOR="${PNPMV%%.*}"; [ -z "$MAJOR" ] && MAJOR=0
    say "package manager : pnpm  (version: ${PNPMV:-unknown}, major: $MAJOR)"
    say "note            : pnpm 10+ disables dependency build scripts by DEFAULT;"
    say "                  allowlist real native builders in pnpm-workspace.yaml"
    say "                  'onlyBuiltDependencies' instead of npm rebuild."
    say ""
    if [ "$MAJOR" -ge 11 ] 2>/dev/null; then
      say "APPLY → $DIR/pnpm-workspace.yaml   (cooldown lives here on pnpm 11+)"
      hr; say "minimumReleaseAge: $PNPM_COOLDOWN_MIN   # 7 days, in MINUTES"; hr
      say "APPLY → $DIR/.npmrc                save-exact=true   (merge)"
      if [ "$WRITE" = 1 ]; then
        if [ -e "$DIR/pnpm-workspace.yaml" ]; then
          say "[--write] pnpm-workspace.yaml EXISTS → add the line above by hand."
          RC=3
        else
          echo "minimumReleaseAge: $PNPM_COOLDOWN_MIN" > "$DIR/pnpm-workspace.yaml"
          say "[--write] wrote $DIR/pnpm-workspace.yaml"
        fi
      fi
    elif [ "$MAJOR" -eq 10 ] 2>/dev/null; then
      say "APPLY → $DIR/.npmrc   (cooldown lives in .npmrc on pnpm 10.x)"
      hr; say "minimum-release-age=$PNPM_COOLDOWN_MIN   # 7 days, in MINUTES"; \
          say "save-exact=true"; hr
      if [ "$WRITE" = 1 ]; then
        if [ -e "$DIR/.npmrc" ]; then
          say "[--write] .npmrc EXISTS → merge the keys above by hand."
          RC=3
        else
          { echo "minimum-release-age=$PNPM_COOLDOWN_MIN"; echo "save-exact=true"; } \
            > "$DIR/.npmrc"
          say "[--write] wrote $DIR/.npmrc"
        fi
      fi
    else
      say "⚠ pnpm <10 (or unknown): minimumReleaseAge is NOT supported."
      say "  → upgrade pnpm, or rely on Renovate's minimumReleaseAge for the cooldown."
      RC=3
    fi
    ;;
  yarn|bun)
    say "package manager : $PM"
    say "⚠ $PM cooldown is not covered by this helper. Harden via Renovate's"
    say "  minimumReleaseAge (below) and set the $PM equivalent by hand."
    RC=3
    ;;
  esac
  say ""
  say "Renovate (any host): drop templates/renovate.json5 at the REPO ROOT,"
  say "validate: npx --yes --package renovate renovate-config-validator"
fi

# ── Detect Python / uv ──────────────────────────────────────────────────────
if [ -f "$DIR/pyproject.toml" ]; then
  HANDLED=1
  hr
  say "python project  : pyproject.toml found"
  say "Phase 0: uv lock && uv sync --locked   (commit uv.lock)"
  if grep -q '^\[tool.uv\]' "$DIR/pyproject.toml" 2>/dev/null; then
    say "Phase 1: [tool.uv] EXISTS → add only the exclude-newer line (no dup table):"
    hr; say "exclude-newer = \"$CUTOFF\""; hr
  else
    say "Phase 1: append this table to pyproject.toml, then uv lock && uv sync:"
    hr; say "[tool.uv]"; say "exclude-newer = \"$CUTOFF\""; hr
  fi
  say "(exclude-newer is an ABSOLUTE cutoff — bump it, or prefer Renovate's"
  say " rolling minimumReleaseAge for PyPI.)"
fi

if [ "$HANDLED" = 0 ]; then
  say "No package.json / pyproject.toml here — nothing to harden (note & skip)."
  exit 2
fi
exit "$RC"
