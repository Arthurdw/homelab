#!/usr/bin/env bash
# Local repository checks. Mirrors the static checks CI runs, where tools are available.
# Never touches live infrastructure. Safe to run anytime.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
fail=0
have() { command -v "$1" >/dev/null 2>&1; }

# --- secrets ---
if have gitleaks; then
  echo "== gitleaks =="
  gitleaks detect --no-banner --redact || { echo "FAILED: gitleaks"; fail=1; }
else
  echo "== gitleaks == skipped (missing: gitleaks) =="
fi

# --- OpenTofu ---
if have tofu; then
  echo "== tofu fmt =="
  tofu fmt -check -recursive || { echo "FAILED: tofu fmt"; fail=1; }
  # Git-visible files only, so gitignored lab scratch roots (talos/out/) aren't validated.
  roots=$(git ls-files -co --exclude-standard -z '*.tf' | xargs -0 -r grep -l -e '^terraform {' | xargs -r -n1 dirname | sort -u)
  for d in $roots; do
    echo "== tofu validate: $d =="
    (cd "$d" && tofu init -backend=false -input=false >/dev/null && tofu validate) || { echo "FAILED: validate $d"; fail=1; }
  done
  [ -z "$roots" ] && echo "(no OpenTofu roots yet)"
else
  echo "== tofu == skipped (missing: tofu) =="
fi

# --- YAML ---
if have yamllint; then
  echo "== yamllint =="
  yamllint . || { echo "FAILED: yamllint"; fail=1; }
else
  echo "== yamllint == skipped (missing: yamllint) =="
fi

# --- Markdown ---
if have markdownlint-cli2; then
  echo "== markdownlint =="
  markdownlint-cli2 "**/*.md" || { echo "FAILED: markdownlint"; fail=1; }
else
  echo "== markdownlint == skipped (missing: markdownlint-cli2) =="
fi

# --- Shell ---
if have shellcheck; then
  echo "== shellcheck =="
  mapfile -t sh < <(find . -name '*.sh' -not -path './.git/*')
  if [ "${#sh[@]}" -gt 0 ]; then
    shellcheck -x "${sh[@]}" || { echo "FAILED: shellcheck"; fail=1; }
  fi
else
  echo "== shellcheck == skipped (missing: shellcheck) =="
fi

# --- Backup alert path (local SMTP sinks + systemd-analyze; no network, no host changes) ---
if have curl && have openssl && have python3 && have systemd-analyze; then
  echo "== backup alert self-test =="
  ./scripts/backup/test/alert-selftest.sh || { echo "FAILED: backup alert self-test"; fail=1; }
else
  echo "== backup alert self-test == skipped (missing: curl, openssl, python3 or systemd-analyze) =="
fi

# --- GPU fan controller (fake sysfs + systemd-analyze; no network, no host changes) ---
if have curl && have systemd-analyze; then
  echo "== fan control self-test =="
  ./scripts/fan-control/test/selftest.sh || { echo "FAILED: fan control self-test"; fail=1; }
else
  echo "== fan control self-test == skipped (missing: curl or systemd-analyze) =="
fi

# --- GitHub Actions workflows ---
if have actionlint; then
  echo "== actionlint =="
  actionlint || { echo "FAILED: actionlint"; fail=1; }
else
  echo "== actionlint == skipped (missing: actionlint) =="
fi

# --- Flux postBuild variables (needs mikefarah yq) ---
if have yq && grep -q mikefarah <<<"$(yq --version 2>&1)"; then
  echo "== cluster settings =="
  ./scripts/ci/check-cluster-settings.sh || { echo "FAILED: cluster settings"; fail=1; }
  echo "== tunnel mirror =="
  ./scripts/ci/check-tunnel-mirror.sh || { echo "FAILED: tunnel mirror"; fail=1; }
  echo "== seafile mount =="
  ./scripts/ci/check-seafile-mount.sh || { echo "FAILED: seafile mount"; fail=1; }
else
  echo "== cluster settings == skipped (missing: mikefarah yq)"
fi

# --- HelmRelease render (abstract; needs helm + yq) ---
if have helm && have yq; then
  echo "== helm render =="
  ./scripts/ci/render-helm-releases.sh || { echo "FAILED: helm render"; fail=1; }
else
  echo "== helm render == skipped (missing: helm and/or yq)"
fi

echo
[ "$fail" -eq 0 ] && echo "All available checks passed." || echo "Some checks FAILED."
exit "$fail"
