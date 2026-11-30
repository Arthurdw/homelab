# Apps

User-facing workloads. Each app is a directory containing a `kustomization.yaml`, an optional Flux
`source` (HelmRepository/OCIRepository) and a `HelmRelease` (or plain manifests).

`host-proxies/` (Traefik routes to the Proxmox and TrueNAS UIs) is homelab-only: it is listed by
`kubernetes/overlays/homelab/apps`, not by `kustomization.yaml` here, because the lab has no such hosts.

`stremio/` is the Stremio streaming server: local-only (SPEC §12.6), no Authentik, no Cloudflare tunnel route, no
Secret. Its access boundary is internal DNS plus a private-ranges ipAllowList (`docs/runbooks/stremio.md`).

`free-games-claimer/` claims the free games on Epic, Prime Gaming and GOG with a headed Chromium, visible via
noVNC behind Authentik forward-auth (admins only). Its store logins are an optional homelab Secret
(`docs/runbooks/free-games-claimer.md`).

`ollama/` is Ollama (local language models on the Tesla P4) with Open WebUI in front at `chat.lab.ardw.be`,
behind Authentik forward-auth. Ollama has no Ingress; NetworkPolicies let only Traefik reach Open WebUI and only
Open WebUI reach Ollama (`docs/runbooks/ollama.md`).

`forgejo/` is Forgejo at `git.lab.ardw.be`, a read-only mirror of the owner's GitHub repositories (private ones
behind an Authentik sign-in). `forgejo-mirror/` is the gickup CronJob that creates and syncs the mirrors. It is
homelab-only, listed by `kubernetes/overlays/homelab/apps`, because only production has the GitHub token
(`docs/runbooks/forgejo.md`).

Secrets are SOPS-encrypted and created out-of-band (`docs/runbooks/secrets.md`).

Recovery-critical app data (Immich DB + media, Audiobookshelf library) is in the backup matrix —
see `docs/backup-matrix.md`.
