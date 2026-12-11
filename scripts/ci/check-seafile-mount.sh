#!/usr/bin/env bash
# Seafile reads local_settings.py (mail + Authentik OIDC) only from its own versioned install directory
# (/opt/seafile/seafile-server-<version>). The mount path in seafile.yaml must name the same version as the
# image tag, or Seafile silently drops the file: no SSO button and no mail (PR #191 moved the image to
# 14.0.11 and left the mount on 14.0.9).
set -uo pipefail

cd "$(dirname "$0")/../.." || exit 2

f=kubernetes/apps/seafile/seafile.yaml
image="$(grep -oP 'image:\s*docker\.io/seafileltd/seafile-mc:\K[^@\s]+' "$f")"
mount="$(grep -oP 'mountPath:\s*/opt/seafile/seafile-server-\K[^/\s]+(?=/seahub/seahub/local_settings\.py)' "$f")"

[ -n "$image" ] || { echo "ERROR: $f: no seafile-mc image tag found" >&2; exit 1; }
[ -n "$mount" ] || { echo "ERROR: $f: no local_settings.py mount found" >&2; exit 1; }
if [ "$image" != "$mount" ]; then
  echo "ERROR: $f: local_settings.py is mounted into seafile-server-$mount but the image is $image" >&2
  exit 1
fi
echo "seafile local_settings.py mount matches the image ($image)"
