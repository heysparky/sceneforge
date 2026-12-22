#!/usr/bin/env bash
# Mechanical checks for the hard rules in CLAUDE.md. Run locally with
#   bash scripts/check.sh
# CI runs the same script on every push and pull request.
# Needs: bash, git, grep, awk, jq, node (only for the syntax check).
set -uo pipefail
cd "$(dirname "$0")/.."

fail=0
err() { echo "FAIL: $*"; fail=1; }

# Tracked files plus new files not yet committed (ignored files excluded).
files() { git ls-files --cached --others --exclude-standard -- "$@"; }

# No npm, no build step, no external dependencies.
for f in package.json package-lock.json yarn.lock pnpm-lock.yaml node_modules \
         webpack.config.js rollup.config.js rollup.config.mjs vite.config.js \
         vite.config.mjs esbuild.config.js tsconfig.json; do
  if [ -n "$(files "$f")" ]; then err "$f found: SceneForge has no npm or build step"; fi
done
bad_imports=$(files '*.js' | xargs -r grep -nE "(from|import\()\s*['\"\`]" \
  | grep -vE "(from|import\()\s*['\"\`]\.{1,2}/")
if [ -n "$bad_imports" ]; then
  err "non-relative imports (vanilla JS + Foundry APIs only):"; echo "$bad_imports"
fi

# No polling.
polls=$(files '*.js' | xargs -r grep -n "setInterval")
if [ -n "$polls" ]; then err "setInterval found (no polling; use hooks and sockets):"; echo "$polls"; fi

# Every JS file parses.
while IFS= read -r f; do
  node --input-type=module --check < "$f" 2>&1 || err "syntax error in $f"
done < <(files '*.js')

# module.json: socket on; download URL version matches version.
jq -e '.socket == true' module.json >/dev/null || err 'module.json must declare "socket": true'
version=$(jq -r '.version' module.json)
download=$(jq -r '.download' module.json)
case "$download" in
  */download/"$version"/*) ;;
  *) err "download URL ($download) does not contain version $version" ;;
esac
case "$version" in v*) err "version must not start with v ($version)";; esac

# Every literal SCENEFORGE.* i18n key used in code or templates exists in lang/en.json.
jq -e 'type == "object"' lang/en.json >/dev/null || err "lang/en.json is not valid JSON"
while IFS= read -r key; do
  jq -e --arg k "$key" 'has($k)' lang/en.json >/dev/null || err "i18n key missing from lang/en.json: $key"
done < <(files '*.js' '*.html' | xargs -r grep -ohE "['\"\`]SCENEFORGE\.[A-Za-z0-9_.]*[A-Za-z0-9_]['\"\`]" \
  | tr -d "'\"\`" | sort -u)

# Nothing that isn't built.
soon=$(files '*.js' '*.html' 'lang/*.json' | xargs -r grep -niE "coming soon")
if [ -n "$soon" ]; then err '"Coming Soon" found (hide what is not built):'; echo "$soon"; fi

# Roster styles use --sf-* tokens: no raw colours or px font sizes outside the
# token declarations (lines starting with --) in the Roster section of sceneforge.css.
raw=$(awk '/\/\* ── Roster ── \*\//{f=1; next} /\/\* ── /{f=0} f {print FNR": "$0}' sceneforge.css \
  | grep -vE '^[0-9]+:\s*--' \
  | grep -E '#[0-9a-fA-F]{3,8}\b|rgba?\(|hsla?\(|font-size:\s*[0-9.]+px')
if [ -n "$raw" ]; then err "raw colour or px font size in roster rules (use --sf-* tokens):"; echo "$raw"; fi

# Motion respects prefers-reduced-motion.
if grep -qE '\b(animation|transition)\s*:' sceneforge.css && ! grep -q 'prefers-reduced-motion' sceneforge.css; then
  err "sceneforge.css animates but has no prefers-reduced-motion block"
fi

if [ "$fail" -eq 0 ]; then echo "All checks passed."; fi
exit "$fail"
