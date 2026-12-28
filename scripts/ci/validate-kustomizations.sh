#!/usr/bin/env bash
# validate-kustomizations.sh — build every kustomization under kubernetes/ and schema-check
# the result with kubeconform. Used by the CI `kubernetes` job and by `just k8s-validate`.
#
# A failed or empty render is an error, never a silent pass.
#
# Everything is rendered first and checked in ONE kubeconform run. kubeconform looks each
# schema up on raw.githubusercontent.com and remembers the answer only within a run; a 404
# (every CRD kind) is never written to its -cache dir. One run per kustomization therefore
# repeated the same requests until GitHub refused some of them, failing unrelated PRs.
# Failed downloads are retried on top of that; invalid manifests are not.
set -euo pipefail

ATTEMPTS=3
RETRY_DELAY="${RETRY_DELAY:-15}"   # seconds, multiplied by the attempt number
# A normal run takes seconds. With GitHub down, kubeconform retries for every single
# resource, which would take many minutes, so cut an attempt off.
ATTEMPT_TIMEOUT="${ATTEMPT_TIMEOUT:-60}"

have() { command -v "$1" >/dev/null 2>&1; }

if have kustomize; then
  render() { kustomize build "$1"; }
elif have kubectl; then
  render() { kubectl kustomize "$1"; }
else
  echo "ERROR: need kustomize or kubectl on PATH" >&2; exit 1
fi

# SOPS metadata on encrypted Secrets is not part of the Secret schema; strip it.
if have yq; then
  strip_sops() { yq 'del(.sops)'; }
else
  strip_sops() { cat; }
fi

mapfile -t dirs < <(find kubernetes -name kustomization.yaml -exec dirname {} \; | sort)
if [ "${#dirs[@]}" -eq 0 ]; then echo "ERROR: no kustomizations found (run from the repo root)" >&2; exit 1; fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/cache" "$tmp/manifests"

rc=0
for d in "${dirs[@]}"; do
  # The file name is what kubeconform reports, so keep the kustomization recognisable.
  out="$tmp/manifests/${d//\//_}.yaml"
  if ! render "$d" | strip_sops > "$out"; then
    echo "ERROR: $d failed to render" >&2; rm -f "$out"; rc=1; continue
  fi
  if ! grep -q '[^[:space:]]' "$out"; then
    echo "ERROR: $d rendered empty" >&2; rm -f "$out"; rc=1; continue
  fi
  echo "rendered $d"
done

if ! have kubeconform; then
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then echo "ERROR: kubeconform is not installed" >&2; exit 1; fi
  echo "schema checks skipped (install kubeconform to run them)"
  exit "$rc"
fi

for ((i = 1; i <= ATTEMPTS; i++)); do
  status=0
  timeout "$ATTEMPT_TIMEOUT" kubeconform -strict -summary -ignore-missing-schemas \
    -cache "$tmp/cache" "$tmp/manifests" > "$tmp/result" 2>&1 || status=$?
  cat "$tmp/result"
  [ "$status" -ne 0 ] || exit "$rc"
  # 124 = cut off by timeout. Anything else without a download error is a real failure.
  if [ "$status" -ne 124 ] &&
    ! grep -qE 'failed downloading schema|error while downloading schema' "$tmp/result"; then
    exit 1
  fi
  echo "schema download failed (attempt $i/$ATTEMPTS)"
  if [ "$i" -lt "$ATTEMPTS" ]; then sleep "$((RETRY_DELAY * i))"; fi
done
echo "ERROR: some schemas could not be downloaded, so the check is incomplete; re-run it" >&2
exit 1
