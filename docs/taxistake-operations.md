# Taxistake Operations Guide

This is Taxistake's internal operations guide for our fork of
[sig-net/mpc-infrastructure](https://github.com/sig-net/mpc-infrastructure).
It covers how our fork is set up, how to pull in upstream releases, and the
day-to-day commands we use to run our partner mainnet node.

For the generic, upstream-maintained docs, see:

- [Repository Overview](repository-overview.md)
- [Partner VM Bootstrap Guide](partner-vm-bootstrap.md)
- [Migration Guide For Existing Partner Nodes](migrating-existing-partner-node.md)

## Our Fork Setup

We maintain a fork of this repo under the `TaxiStake-org` GitHub organization
so we can carry local customizations (our GCS state bucket name, an
`prevent_destroy` lifecycle on our SSL cert, etc.) without needing write access
to the upstream repo, and without our branches being visible upstream.

Local git remotes are configured as:

- `origin` -> `https://github.com/TaxiStake-org/mpc-infrastructure.git` (our fork)
- `upstream` -> `https://github.com/sig-net/mpc-infrastructure.git` (sig-net)

If you're setting up a fresh clone:

```bash
git clone https://github.com/TaxiStake-org/mpc-infrastructure.git
cd mpc-infrastructure
git remote add upstream https://github.com/sig-net/mpc-infrastructure.git
git fetch upstream --tags
```

### Upgrading to a new upstream release

Upstream tags releases (e.g. `1.0.1`, `1.0.2`). We never merge upstream
releases into our fork's `main` - `main` stays a clean, untouched mirror of
`upstream/main` forever, so it can always be fast-forwarded cleanly. Every
release we run lives on its own `upgrade-<version>` branch instead. **Do not
open a PR to merge an `upgrade-<version>` branch into `main` on our fork** -
if GitHub shows a "Compare & pull request" banner after you push one of
these branches, ignore it.

Our local customizations to `terraform/partner-mainnet/main.tf` and
`resources.tf` (GCS bucket name, `prevent_destroy` lifecycle on the SSL
cert) live in a single dedicated commit that gets replayed onto each new
release branch. As of the `1.0.1` upgrade, that commit is:

```
1ddf3c0 Add taxistake bucket name and SSL cert lifecycle protection
```

This commit's hash stays the same forever (git commits are immutable) - you
will find it on every `upgrade-<version>` branch we've made so far, since
each one was built by cherry-picking it forward. Always cherry-pick from the
**most recent** `upgrade-<version>` branch (currently `upgrade-1.0.1`), not
from `main`, since that's where the real, currently-deployed customizations
live.

Step by step, going from `upgrade-1.0.1` to a new release (example: `1.0.2`):

1. Fetch the latest upstream tags:

   ```bash
   git fetch upstream --tags
   git tag -l   # confirm the new version is there, e.g. 1.0.2
   ```

2. Create a new branch off the upstream tag you're upgrading to:

   ```bash
   git checkout -b upgrade-1.0.2 1.0.2
   ```

3. Cherry-pick our customization commit onto it:

   ```bash
   git cherry-pick 1ddf3c0
   ```

   If this specific commit ever stops applying cleanly (e.g. because a
   future release deletes or heavily rewrites `main.tf`/`resources.tf`),
   find the newest working copy of it instead by checking which commit on
   `upgrade-1.0.1` last touched the bucket name:

   ```bash
   git log --oneline upgrade-1.0.1 -- terraform/partner-mainnet/resources.tf
   ```

   Conflicts here are usually just trailing-newline/EOF noise where upstream
   added new blocks at the end of a file we also touched near the end (this
   happened going from `0.0.6` to `1.0.1` in `resources.tf`). Resolve by
   keeping upstream's added blocks and dropping the empty side of the
   conflict, then:

   ```bash
   git add <file>
   git cherry-pick --continue
   ```

4. Copy forward anything from `docs/taxistake-operations.md` and other docs
   that isn't upstream content (this file doesn't exist upstream, so it
   won't come from the tag - copy it from `upgrade-1.0.1` or `main`'s
   working tree into the new branch and commit it):

   ```bash
   git checkout upgrade-1.0.1 -- docs/taxistake-operations.md
   git add docs/taxistake-operations.md
   git commit -m "Carry forward taxistake operations doc"
   ```

5. Review the diff against the new tag, then dry-run:

   ```bash
   terraform validate
   terraform plan --var-file terraform-mainnet.tfvars
   ```

   Check the plan for `forces replacement` on the instance or instance
   template. A replacement means the running node will be destroyed and
   recreated, which causes downtime while the new instance boots. Confirm the
   `prevent_destroy` lifecycle blocks (SSL cert, external IP) are NOT showing
   up for destruction before applying.

6. Once satisfied, push the upgrade branch to our fork (`origin`) - never to
   `upstream`, and do not merge it into `origin/main`:

   ```bash
   git push origin upgrade-1.0.2
   ```

7. **After `apply` completes, verify the running container, not just the
   Terraform result.** Our boot disk has `auto_delete = false`, so it
   persists across instance replacement instead of being recreated fresh
   from the new image. This means a container from a previous deployment can
   still exist on disk and come back up during boot, squatting on port 3000
   before the new startup script's container gets a chance to bind it - the
   new container then fails to start ("address already in use"), while the
   old, outdated one keeps serving traffic. `terraform apply` reports success
   in this case; only checking the actual running container reveals the
   upgrade didn't really take effect. After every apply that replaces the
   instance:

   ```bash
   docker ps -a
   ```

   If you see an old `multichain-mainnet` container `Up` alongside a new one
   stuck in `Created` (never started), stop the old one and start the new one:

   ```bash
   docker stop <old-container-name>
   docker start multichain
   docker logs --tail 50 multichain
   curl -s localhost:3000/ -o /dev/null -w '%{http_code}\n'
   ```

   Then confirm the load balancer sees a healthy backend:

   ```bash
   gcloud compute backend-services get-health multichain-partner-mainnet-backend-service-0 --global --project taxistake-multichain
   ```

### Gotchas we've hit

- **`var.domain` prompts interactively and appears unused.** `variables.tf`
  declares a top-level `variable "domain"` that isn't referenced anywhere in
  the `.tf` files (the domain that actually matters is nested inside each
  `node_configs[].domain` entry in the tfvars). Terraform will still prompt
  for it since it has no default. Skip the prompt with:

  ```bash
  terraform plan --var-file terraform-mainnet.tfvars -var="domain=<anything>"
  ```

- **New secret-backed variables need a Secret Manager entry before `plan`
  will succeed**, even if the referenced feature isn't live yet. For example,
  `1.0.1` added `hydration_rpc_ws_url_secret_id` /
  `hydration_signer_uri_secret_id`, which map to
  `data "google_secret_manager_secret_version"` lookups in `resources.tf`.
  These fail with a 404 if the named secret doesn't exist yet - Terraform
  looks the secret up, it doesn't create it. Create a placeholder version
  ahead of time:

  ```bash
  echo -n "placeholder" | gcloud secrets create <secret-name> --data-file=- --project taxistake-multichain
  ```

  Add the real value as a new secret version later, once the feature is
  actually enabled upstream - no Terraform change needed for that, since the
  data lookup always resolves to the latest version.

- **`terraform plan`/`apply` output can print secrets in plaintext.**
  Deployments still on the older container-declaration metadata format
  (pre-`1.0.1`) will show the full `gce-container-declaration` - including
  every `MPC_*_SK` value and RPC API keys - directly in plan/apply output
  when that resource is being replaced. Treat any such output as sensitive:
  don't paste it into chat tools, tickets, or shared logs. Once fully
  migrated to the `1.0.1` startup-script model, this is no longer an issue -
  the new `metadata_startup_script` is marked as a sensitive value and
  redacted from plan output.

- **`terraform plan`/`apply` flags**: the var-file flag is `--var-file
  <path>` (or `-var-file <path>`), not a positional argument. This fails:

  ```bash
  terraform apply terraform-mainnet.tfvars   # wrong - treated as a target/subcommand
  ```

  This is correct:

  ```bash
  terraform apply --var-file terraform-mainnet.tfvars
  ```

- **`ssh-access` tag needs to be re-added after every `terraform apply`.**
  A fresh or replaced instance doesn't carry the `ssh-access` network tag by
  default; add it manually each time before you can SSH in (see below).

## Day-to-Day Operational Commands

All commands assume `gcloud config set project taxistake-multichain` (or
`--project taxistake-multichain` on each call) and that you're in
`terraform/partner-mainnet/`.

### Auth

```bash
gcloud auth login
gcloud auth application-default login
```

If the default project doesn't pick up correctly:

```bash
gcloud auth application-default set-quota-project taxistake-multichain
```

### Instance status

```bash
gcloud compute instances list --project taxistake-multichain
gcloud compute instances start multichain-mainnet-partner-0 --zone=europe-west1-b
```

### Is the node actually serving traffic?

```bash
curl https://sig.taxistake.com/metrics
```

Lots of metrics output = healthy. An HTML error page = something's wrong.

### Load balancer health

```bash
gcloud compute backend-services get-health multichain-partner-mainnet-backend-service-0 --global --project taxistake-multichain
```

A `failed_to_pick_backend` warning in GCP logs means the backend service has
no healthy instance to route to - check this command's output. This is
expected for a few minutes right after a `terraform apply` that replaces the
instance (new VM booting, running its startup script), but if it stays
`UNHEALTHY` for more than several minutes, something's wrong with the
startup script or the app itself.

### Terraform

```bash
terraform validate
terraform plan --var-file terraform-mainnet.tfvars
terraform apply --var-file terraform-mainnet.tfvars
```

### SSH access

SSH access needs a firewall rule allowing your IP, and the `ssh-access` tag
on the instance (which gets dropped on every `terraform apply` / instance
replacement and needs to be re-added).

One-time firewall rule (update the source IP if yours changes):

```bash
gcloud compute firewall-rules create allow-ssh-from-iap-and-my-ip \
    --project=taxistake-multichain \
    --network=default \
    --action=ALLOW \
    --direction=INGRESS \
    --rules=tcp:22 \
    --source-ranges=<your-ip>/32,35.235.240.0/20 \
    --target-tags=ssh-access \
    --description="Allow SSH from my IP and IAP to instances tagged 'ssh-access'"
```

After every `terraform apply`:

```bash
gcloud compute instances add-tags multichain-mainnet-partner-0 \
  --zone=europe-west1-b \
  --tags=ssh-access
```

Then connect via IAP:

```bash
gcloud compute ssh multichain-mainnet-partner-0 \
  --zone=europe-west1-b \
  --tunnel-through-iap
```

## Node Identity (Public Info)

- **NEAR Account ID:** `taxistake-sig.near`
- **Domain:** `sig.taxistake.com`
- **Cipher Pubkey:** `472a3f1d0c34b89f45d589949e5f907cc10b1ffdced34012a9b0a7244ae01124`
- **Sign Pubkey:** `ed25519:7LY7SA8g2HamrdBNnQwadrjb2wfVRy5cbVaY8wyurxk8`
- **NEAR account public key:** `ed25519:5gEt9Aqo1hXwK3Ym6Fqw2zxgzHCEyMyZbJMH1C6irBam`
- **Ethereum account public key:** `0452ef3e306b9aae7f8a9e5fe15824b367e34315e26be7bcafc676182a9c45d95714d3e7c8a29a2e3a12adcdc430ad56956e6fc0a8a0c1bd25a195dd2973d47714`
- **Ethereum Address:** `0xa7134a9a7ad07f14e85898433611f8782fcfc6c5`

Secret keys are never stored here - they live in Google Secret Manager
(`taxistake-multichain` project) and in our airgapped backup. Never paste
private key material, seed phrases, or API keys into this doc, tickets, or
chat tools.

## Validator Set Voting (NEAR)

Joining or removing a node from the signer set requires a vote from existing
validators against the `v1.sig-net.near` contract. Our validator keys are on
a hardware ledger, so the NEAR app must be open and unlocked on the ledger
before running these commands.

Setup (one-time per machine):

1. Install `near-cli`: https://docs.near.org/tools/near-cli
2. Import your node's NEAR account into `near-cli`:
   ```bash
   near
   ```
   Select `manage-accounts` -> `import-account` -> `using-private-key`, enter
   the node's NEAR private key, select `mainnet`, enter the account ID, then
   choose to store the access key in the legacy keychain.

### Vote to admit a new node

```bash
near call v1.sig-net.near vote_join '{"candidate": "<candidate-account>.near"}' \
  --accountId taxistake-sig.near --networkId mainnet
```

### Vote to remove a node

```bash
near call v1.sig-net.near vote_leave '{"kick": "<node-account>.near"}' \
  --accountId taxistake-sig.near --networkId mainnet
```

Cleanup after voting (always run this - do not leave the imported key on
disk):

```bash
rm ~/.near-credentials/mainnet/taxistake-sig.near.json
```
