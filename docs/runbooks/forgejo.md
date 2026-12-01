# Runbook: Forgejo, the GitHub mirror

Forgejo runs at `https://git.lab.ardw.be` and holds a pull mirror of every GitHub repository the owner can read.
That covers the owner's own repositories and the organisations in `kubernetes/apps/forgejo-mirror/config.yaml`.
neuralteq, NT-Fund and tao-validator are excluded (`docs/decisions.md` §5.21), and so is the `nixpkgs` fork (too
large to migrate within Forgejo's timeout; `exclude` in that file). GitHub stays canonical (§5.6):
nothing is ever pushed here.

Manifests:

- `kubernetes/apps/forgejo/` holds Forgejo itself and runs in both overlays.
- `kubernetes/apps/forgejo-mirror/` holds the gickup CronJob, homelab only. The lab has no GitHub token, so its
  Forgejo stays empty.

## How it works

- **Forgejo pull mirrors.** Each repository is a Forgejo mirror that fetches from GitHub itself every 2 hours.
  It uses the GitHub token that was stored with the mirror when it was created.
- **The gickup CronJob** runs every 6 hours (at :23 UTC).
  - It lists every repository the GitHub token can see, filtered to the organisations in `config.yaml`.
  - For each new repository it creates the mirror, and the organisation too if needed.
  - For each existing mirror it triggers a sync.
  - Before each run, its init container makes a fresh Forgejo API token for the local admin
    (`forgejo-admin`) and deletes the previous run's token. No Forgejo token is stored anywhere.
- **Visibility follows GitHub.**
  - Public repositories can be read without signing in, on the LAN and over Tailscale.
  - Private ones need an Authentik sign-in.
  - Only `authentik Admins` can sign in, and they are Forgejo site admins.
- **Clone over SSH or HTTPS.**
  - SSH: `git clone git@git.lab.ardw.be:<owner>/<repo>.git`. It needs your public key in Forgejo (see *Day to
    day*). Port 22 on the Traefik VIP goes to Forgejo's built-in SSH server (§5.4).
  - HTTPS: `git clone https://git.lab.ardw.be/<owner>/<repo>.git`. For a private repository, git asks for a
    Forgejo access token (see below).
  - `<owner>` is the GitHub owner with its exact case, for example `Arthurdw`.
  - Both are read-only: every repository is a mirror, so a push is refused.

## Pre-checks

- [ ] `git.lab.ardw.be` resolves to the Traefik VIP. The Technitium wildcard covers it; never add it to a
  public zone.
- [ ] `kubectl --context homelab -n forgejo get pods` shows `forgejo-*` Ready, on `talos-wk-2`.
- [ ] `kubectl --context homelab -n authentik get secret authentik-forgejo-oidc` exists. Restart the Authentik
  server and worker after it first appears, so the `forgejo.yaml` blueprint can read it.

## Owner steps: turn the mirror on

1. **Create the GitHub token.** Go to GitHub → *Settings → Developer settings → Personal access tokens →
   Tokens (classic)* and make a token:
   - **Scopes:** `repo` and `read:org`. Nothing else.
   - **Name:** `homelab forgejo mirror`.
   - **Expiry:** pick one and put the renewal in your calendar. An expired token stops new mirrors *and* the
     syncs of the existing ones.

   Then, for every organisation with SSO or a third-party-access policy, authorise the token for it on the
   token's page (*Configure SSO*, or the organisation's *Third-party access*). Without that, the organisation's
   private repositories don't appear.

   Why classic: a fine-grained token covers one owner only, and the mirror spans many (§5.21).

2. **Write the Secret** (production age key not needed, only the recipient in `.sops.yaml`):

   ```sh
   HOMELAB_GITHUB_MIRROR_TOKEN='ghp_…' scripts/secrets/gen-homelab-secrets.sh
   ```

   This writes only the missing `kubernetes/overlays/homelab/apps/forgejo-mirror.sops.yaml` and lists it in
   that layer's `kustomization.yaml`; existing Secrets are kept. Commit and push both files.

3. **Wait for Flux** (`flux --context homelab get kustomizations apps`), then start the first run instead of
   waiting for the schedule:

   ```sh
   kubectl --context homelab -n forgejo create job --from=cronjob/forgejo-mirror forgejo-mirror-first
   kubectl --context homelab -n forgejo logs -f job/forgejo-mirror-first -c gickup
   ```

   The first run migrates every repository, about 8 GB, and can take an hour or more. The Job is cut off
   after 3 hours. If that happens, the next run carries on where it stopped.

## Verification

- `https://git.lab.ardw.be/explore/organizations` lists the organisations; a private window (no sign-in) shows
  only the public repositories.
- Sign in with Authentik: the private repositories appear, and *Site administration* is available.
- A repository's *Settings → Mirror settings* shows *Last update* within the last 2 hours.
- `kubectl --context homelab -n forgejo get jobs` shows the scheduled runs as `Complete`.
- `kubectl --context homelab -n traefik get svc traefik` lists `22:…/TCP`.
- With your key added: `ssh -T git@git.lab.ardw.be` answers with a greeting naming your Forgejo user, and
  `git clone git@git.lab.ardw.be:<owner>/<repo>.git` works.

## Day to day

- **Add an organisation:** add its login (exact case) to `includeorgs` in
  `kubernetes/apps/forgejo-mirror/config.yaml`, commit, and authorise the token for it on GitHub if it needs
  that. The next run creates it.
- **Stop mirroring an organisation:** remove it from `includeorgs`. The existing mirrors stay. Delete them, or
  the whole organisation, in Forgejo as a site admin.
- **Renamed or deleted GitHub repositories:**
  - A renamed repository is mirrored again under its new name.
  - The old mirror, and the mirror of a deleted repository, stays and stops syncing.
  - Delete them by hand in Forgejo.
- **Token rotation:** make the new token, then run step 2 with `--force`. That regenerates *every*
  non-immutable Secret, so prefer editing the one file in place: `sops kubernetes/overlays/homelab/apps/forgejo-mirror.sops.yaml`
  (needs the production key). The mirrors that already exist keep the old token, so the rotation is not
  finished yet. Open each one in Forgejo and change its credentials under *Settings → Mirror settings*. The
  quicker way is to rebuild (below).
- **Clone over SSH:** in Forgejo, go to *Settings → SSH / GPG Keys → Add key* and paste your public key
  (`~/.ssh/id_ed25519.pub`). The first connection asks you to accept the server's host key; it is kept on the
  volume, so it only changes after a rebuild.
- **Clone a private repository over HTTPS:**
  1. In Forgejo, go to *Settings → Applications* and create an access token with `read:repository`.
  2. Use it as the password when git asks.
- **Read the admin password** (break-glass, when Authentik is down):

  ```sh
  kubectl --context homelab -n forgejo get secret forgejo-admin -o jsonpath='{.data.password}' | base64 -d; echo
  ```

  The user is `forgejo-admin`. Sign in on the local form at `https://git.lab.ardw.be/user/login`.

## Rebuild

Nothing in Forgejo is backed up (`docs/backup-matrix.md`). Every repository is a copy of GitHub. To start over,
or after the volume on `talos-wk-2` is lost:

1. Owner: `kubectl --context homelab -n forgejo scale deploy forgejo --replicas=0`, then delete the PVC
   (`kubectl --context homelab -n forgejo delete pvc gitea-shared-storage`, the chart's name for it). **This deletes every
   mirror, every account and the Forgejo access tokens. Confirm before running it.**
2. `flux --context homelab reconcile helmrelease -n forgejo forgejo --force`. The chart creates a new volume,
   database and admin. The SSH host key is new too: clients get a host-key warning. Remove the old entry with
   `ssh-keygen -R git.lab.ardw.be` and re-add your SSH key in Forgejo.
3. Start a run as in step 3 above.

## Rollback

- Turn off the mirroring: remove `../../../apps/forgejo-mirror` from
  `kubernetes/overlays/homelab/apps/kustomization.yaml`. The existing mirrors keep syncing on their own until
  Forgejo is removed.
- Remove Forgejo entirely: remove `forgejo` from `kubernetes/apps/kustomization.yaml` and the `forgejo-*`
  Secrets from both overlays. The PVC is deleted with the namespace, and Flux prunes the rest.
- Revoke the GitHub token on GitHub. That is the step that matters if anything leaked.

## Risks and notes

- **The GitHub token can write.** `repo` is GitHub's only classic scope that reads private repositories, and it
  also allows pushes. Forgejo keeps it in its database with every mirror. Anyone who gains site admin, or reads
  the volume, gets it. That is why sign-in is limited to `authentik Admins` and the host is not public (§5.21).
- **User name collisions.** An Authentik user whose user name matches a GitHub organisation or user mirrored
  here can't sign in. One example is `Arthurdw`; the match ignores case. Forgejo already has an organisation of
  that name, so auto-registration fails. Give the Authentik user a different user name. Forgejo takes the name
  from Authentik's `preferred_username`.
- **Empty repositories are skipped.** gickup skips repositories with no commits. They appear after their first
  push.
- **Lab:**
  - The lab has no mirror job.
  - Forgejo's sign-in there needs `auth.lab.ardw.be` to resolve inside the cluster and the lab CA to be trusted,
    the same as Grafana (`sso.md`, Notes). Until then, use the local admin.
- **Port 22 on the Traefik VIP is Forgejo's.** Plain SSH carries no host name, so Traefik can't route it by
  name the way it routes HTTPS. Any `<name>.lab.ardw.be` on port 22 reaches Forgejo. Another SSH service would
  need its own address.
- **Wikis, issues and LFS** are not mirrored, only the git history (`wiki: false`, `issues: false`).
