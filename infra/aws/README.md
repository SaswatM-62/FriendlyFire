# FriendlyFire on AWS

How FriendlyFire runs on AWS, how to set up an environment, and how to deploy it.

There are two environments, each from its own branch:

| Environment | What it is | Branch | Status |
|---|---|---|---|
| `dev` | The test site | `dev/main` | Set up by this guide |
| `prod` | The real site | `prod/main` | Later: same steps with `environment = "prod"` |

## What runs where

Each environment is one small VM, not a cluster, with the whole stack in Docker Compose:

```
          app.<domain>   api.<domain>   rso.<domain>      (DNS at your provider → Elastic IP)
                 \             |             /
            ┌──────────── EC2 t4g.small (Ubuntu 24.04, arm64) ────────────┐
            │  Caddy :80/:443  (Let's Encrypt HTTPS, WebSockets)           │
            │    ├─ frontend :3000                                         │
            │    ├─ gateway-service :8080 ─ account · room · scoring       │
            │    └─ mock-rso-service :8090      quiz-engine · match-data   │
            │  postgres (data disk /srv/friendlyfire, dumped to S3 nightly)│
            └──────────────────────────────────────────────────────────────┘
   ECR (images per commit) · SSM Parameter Store (settings, secrets) · SSM Run Command (deploys)
   S3 config bucket (testplayers.json) → Lambda → SSM → /opt/friendlyfire/config on the VM
   S3 backups bucket ← nightly pg_dump from the VM (kept 14 days)
```

- **Images:** each service's image is the `prod` stage of its Dockerfile. The [Deploy to AWS](../../.github/workflows/deploy-aws.yml) workflow builds them for arm64 on GitHub's ARM runners, tagged with the commit SHA.
- **Deploys:** the workflow runs [deploy.sh](deploy/deploy.sh) on the VM through SSM. There are no SSH keys and port 22 is closed.
  - The workflow packs `deploy/` and the Postgres init script, at the commit being deployed, into the SSM command itself (about 6 KB).
  - So the VM never reads from GitHub, and the repository can be private.
- **Settings and secrets:** they live in SSM Parameter Store under `/friendlyfire/<environment>/`. deploy.sh writes them to `/opt/friendlyfire/.env` on the VM, readable by root only. Nothing secret is in the repo or Terraform state. GitHub holds only the deploy user's access key, as environment secrets (step 7).
- **Sign-in rules:** both environments use the Gateway's production rules (`APP_ENV=prod`):
  - only invited emails and admins can sign in. The invited emails are the test players' emails in `testplayers.json` (below), so the people who can link a Riot account are the people who can sign in.
  - `/api/health/deep` and `/api/docs` are admin-only
  - every WebSocket needs a signed-in player
- **Single instances:** Room and the Gateway keep rooms and WebSocket sessions in memory, so each runs as exactly one instance. A deploy that restarts them ends the rooms in progress, so deploy when nobody is playing.
- **Riot accounts:** players link them through the **mock RSO** at `rso.<domain>` until Riot approves real Riot Sign-On (FF-614).
  - It lists the environment's test players. Missing PUUIDs are looked up from HenrikDev.
  - Match Data syncs their real matches from HenrikDev.
- **Test players:** `testplayers.json` lives in the environment's S3 config bucket. It maps each tester's sign-in email to their Riot ID, and it's also the Gateway's invite list.
  1. You upload a new version with `aws s3 cp`.
  2. The upload runs a Lambda ([testplayers.tf](terraform/environment/testplayers.tf)), which sends one SSM command to the VM.
  3. The VM runs [sync-testplayers.sh](deploy/sync-testplayers.sh): it copies the file to `/opt/friendlyfire/config/`, refusing one that isn't a JSON list.
  4. The Gateway and the mock RSO check that file every 10 seconds and re-read it when it changes. Nothing restarts and no game is interrupted. A broken file keeps the last good list.
  - Every deploy and every boot copies the file too, so an upload while the VM was off isn't lost.

**Memory:** the VM has 2 GB of memory and a 2 GB swap file. Each service has a memory limit in [compose.yaml](deploy/compose.yaml), and the three JVMs have small heaps. If a service keeps restarting, `docker compose ps` and `docker compose logs <service>` show whether it ran out of memory (exit code 137). If it did, raise its `mem_limit` and lower another one's. A bigger VM (`instance_type = "t4g.medium"`) needs the paid plan: the free plan only runs free-tier-eligible types such as t4g.small.

**Cost:** about $19 a month for `dev`, from the AWS price list for us-east-2 (November 2026):
- t4g.small, always on: $0.0168 an hour, $12.26
- the gp3 disks, 20 GB system and 8 GB data: $0.08 per GB-month, $2.24
- the public IPv4 address: $0.005 an hour, $3.65
- ECR storage ($0.10 per GB-month): under $0.50
- the database dumps, the Lambda, S3, SSM, Parameter Store and the first 100 GB of traffic out: nothing at this scale
On the free plan this comes out of the credits; the plan ends after 6 months (or when the credits run out), and the account closes unless it's upgraded to the paid plan first.

## Files

| Path | What it is |
|---|---|
| `terraform/bootstrap/` | The S3 bucket for every environment's Terraform state. Run once per AWS account. |
| `terraform/environment/` | One environment: VPC, VM, data disk, Elastic IP, ECR repositories, IAM roles, the deploy workflow's IAM user (`github.tf`), the backups bucket (`backups.tf`), and the test players bucket and Lambda (`testplayers.tf`, `lambda/`). |
| `deploy/compose.yaml` | The stack on the VM. Every environment uses the same file. |
| `deploy/Caddyfile` | HTTPS and the three hostnames. |
| `deploy/deploy.sh` | Fetches the stack files, writes `.env`, copies the test players, pulls images, restarts the stack and checks the Gateway. |
| `deploy/sync-testplayers.sh` | Copies `testplayers.json` from S3 to the VM. Run by the Lambda, by deploy.sh and at boot. |
| `deploy/postgres-backup.sh` | Dumps the database to the backups bucket every night (a systemd timer deploy.sh installs), lists the dumps, and restores one. |
| `../../.github/workflows/deploy-aws.yml` | Builds and deploys, when you run it by hand from the environment's branch. |

## First-time setup (dev)

You need:
- an AWS account
- a terminal signed in to it with permission to create these resources (`aws sts get-caller-identity` works)
- the account's region
- Terraform 1.17 (`mise install` installs the version pinned in `mise.toml`)
- access to the domain's DNS
- the Auth0 dev tenant

**An account from the new AWS sign-up (an AWS *project*):** you signed up with Google, GitHub, Apple or Amazon, and the console shows **Manage projects**. Then:
- **Signing in:** there's no root user or IAM user to set up. Run `aws login --profile friendlyfire`, pick the project in the browser, and `export AWS_PROFILE=friendlyfire`. Protect the login you signed up with (turn on its two-step verification). AWS blocks console passwords for IAM users in projects.
- **Terraform:** if it can't find credentials, run `eval "$(aws configure export-credentials --profile friendlyfire --format env)"` first.
- **The region:** a project runs in one region: us-east-2, eu-north-1 or ap-southeast-2. Find yours with `aws configure list`, or in AWS Settings → Project → Overview → Additional info. Use it as `<region>` below. EC2, Lambda and ECR are blocked everywhere else.
- **GitHub's sign-in:** projects block OIDC providers, so the deploy workflow signs in with a deploy user's access key (step 7).

### 1. The state bucket (once per AWS account)

```sh
cd infra/aws/terraform/bootstrap
terraform init
terraform apply -var region=<region>      # prints state_bucket = "friendlyfire-tfstate-<account id>"
```

Its own state is `terraform.tfstate` in that folder. It's gitignored, so keep it somewhere safe. It's only needed to change or delete the bucket.

### 2. The environment

```sh
cd ../environment
cp dev.tfvars.example dev.tfvars        # set region = "<region>" and domain = "<your domain>"
terraform init -backend-config=bucket=friendlyfire-tfstate-<account id> \
  -backend-config=region=<region> -backend-config=key=dev/terraform.tfstate
terraform apply -var-file=dev.tfvars
```

The outputs give you what the next steps need: `public_ip`, `dns_records`, `instance_id`, `deploy_user`, `parameter_path` and `config_bucket`.

### 3. DNS

At your DNS provider, add three **A records** pointing to `public_ip`: `app.<domain>`, `api.<domain>` and `rso.<domain>`. The `dns_records` output lists them.

Caddy requests the certificates on its first start. That only works once these names resolve to the VM, so add the records before the first deploy.

### 4. Settings and secrets (SSM Parameter Store)

Create these under `/friendlyfire/dev/`. Use `--type SecureString` for secrets and `--type String` for the rest:

```sh
p=/friendlyfire/dev/env
aws ssm put-parameter --name $p/DOMAIN --type String --value "<your domain>"
aws ssm put-parameter --name $p/ACME_EMAIL --type String --value "<email for Let's Encrypt notices>"
aws ssm put-parameter --name $p/POSTGRES_PASSWORD --type SecureString --value "$(openssl rand -hex 24)"
aws ssm put-parameter --name $p/AUTH0_DOMAIN --type String --value "friendlyfiredev.us.auth0.com"
aws ssm put-parameter --name $p/AUTH0_ISSUER_URI --type String --value "https://friendlyfiredev.us.auth0.com/"
aws ssm put-parameter --name $p/AUTH0_AUDIENCE --type String --value "https://api.friendlyfire.dev"
aws ssm put-parameter --name $p/AUTH0_CLIENT_ID --type String --value "<the dev application's client ID>"
aws ssm put-parameter --name $p/AUTH0_CLIENT_SECRET --type SecureString --value "<its client secret>"
aws ssm put-parameter --name $p/AUTH0_SECRET --type SecureString --value "$(openssl rand -hex 32)"
aws ssm put-parameter --name $p/HENRIKDEV_API_KEY --type SecureString --value "<the team's HenrikDev key>"
```

- **The values:** the Auth0 values are the same ones your local `.env` uses for the dev tenant.
- **No invite list here:** the invite list is `testplayers.json` (step 5). An `INVITED_EMAILS` parameter would be ignored.
- **What deploy.sh refuses:** a deploy stops with "missing NAME in SSM Parameter Store" if a required value is absent. Values can't contain a single quote or a newline.
- **Optional parameters:**
  - `AUTH0_CLAIM_NAMESPACE`, if it isn't `https://friendlyfire.dev/`
  - `INVITE_ONLY=false`, to let anyone who can sign in play
  - `APP_ENV`, which defaults to `prod`
- **Changing a value:** use `put-parameter ... --overwrite`, then deploy again (use `image_tag` to skip the build) so the containers pick it up.

### 5. Test players (S3)

`testplayers.json` is the mock RSO's list, in the same format as `services/mock-rso-service/testplayers.example.json`. Give each tester's sign-in email to their Riot ID. A PUUID can be left out, because the mock looks it up from HenrikDev.

```sh
aws s3 cp testplayers.json s3://<config_bucket>/testplayers.json
```

- **The invite list:** every email in this file can sign in. A player without an email can't sign in or be linked, and admins get in without being listed.
- **Before the first deploy:** upload it first. The first deploy copies it, and stops with "upload it first" if it isn't there.
- **After that:** an upload reaches the site within about 20 seconds, with no deploy ("Day to day").

### 6. Auth0 (dev tenant, the existing application)

In the dev application's settings, add the test site next to the localhost URLs:

| Setting | Add |
|---|---|
| Allowed Callback URLs | `https://app.<domain>/auth/callback` |
| Allowed Logout URLs | `https://app.<domain>` |
| Allowed Web Origins | `https://app.<domain>` |

Admins (the project managers) need `{"roles": ["admin"]}` in their `app_metadata`, the same as locally. That's what lets them open `/api/health/deep` and `/api/docs`.

### 7. GitHub

- **The environment:** go to **Settings → Environments → New environment** and name it `dev`.
  - Under **Deployment branches**, choose *Selected branches* and add `dev/main`.
- **Variables and the deploy key:** from `infra/aws/terraform/environment`, with the GitHub CLI signed in (`gh auth login` once):
  ```sh
  gh variable set AWS_REGION --env dev --body "<region>"
  gh variable set AWS_INSTANCE_ID --env dev --body "$(terraform output -raw instance_id)"
  gh variable set DOMAIN --env dev --body "<your domain>"
  # The deploy user's access key goes straight into two secrets, never on screen or disk.
  read -r key_id key_secret < <(aws iam create-access-key --user-name "$(terraform output -raw deploy_user)" \
    --query 'AccessKey.[AccessKeyId,SecretAccessKey]' --output text)
  printf %s "$key_id" | gh secret set AWS_ACCESS_KEY_ID --env dev
  printf %s "$key_secret" | gh secret set AWS_SECRET_ACCESS_KEY --env dev
  unset key_id key_secret
  ```
  - The key can only push this environment's images and run commands on its VM. Rotate it now and then ("Day to day").
- **Starting deploys:** the workflow lives on `dev/main`, not on `main`, so the Actions page has no **Run workflow** button for it. Start it from a terminal with the GitHub CLI.
  - GitHub only knows a workflow that isn't on the default branch once it has run. Pushing the workflow file to `dev/main` starts a run that skips every job. That registers it, and it deploys nothing.
- **A private repository:** environments need **GitHub Pro** (a personal account) or **GitHub Team** (an organisation). On GitHub Free, environments only exist in public repositories.
  - Without an environment, the variables and secrets become repository ones (drop `--env dev`), and any branch's workflow could read the key.
- **Actions minutes:** the ARM runners work in private repositories too, and use the plan's included minutes. One deploy builds 8 images in parallel.

### 8. Deploy

```sh
gh workflow run deploy-aws.yml --ref dev/main -f environment=dev
gh run watch          # pick the run; or follow it on the Actions page
```

The run:
1. checks that it was started from `dev/main`
2. builds the 8 images on arm64 and pushes them to ECR as `friendlyfire-dev/<service>:<commit>`
3. runs deploy.sh on the VM and shows its output
4. checks `https://api.<domain>/api/health` and `https://app.<domain>/`

The first run takes longer: Caddy gets the certificates, and Postgres sets up the schemas and migrations.

## Day to day

- **Deploy:** merge into `dev/main`, then run the workflow as in step 8.
- **Roll back:** run the workflow with `image_tag` set to an earlier deploy's full 40-character commit SHA. That deploys that build and its stack files without rebuilding. ECR keeps the last 15 builds of each service.
  ```sh
  gh workflow run deploy-aws.yml --ref dev/main -f environment=dev -f image_tag=<commit sha>
  ```
- **Add or change a tester:** edit your local `testplayers.json` and upload it. Within about 20 seconds the new tester can sign in and link their Riot ID. Nothing restarts, so it's safe while people are playing.
  ```sh
  aws s3 cp testplayers.json s3://<config_bucket>/testplayers.json
  ```
  - **A removed tester** is refused at their next page load or WebSocket reconnect. A game they're already in carries on. A Riot account they already linked stays linked in Account.
  - **Check it worked:** the Lambda's log (`aws logs tail /aws/lambda/friendlyfire-dev-testplayers`), then on the VM `sudo docker compose logs gateway-service mock-rso-service | grep -i "test player\|invite list"`.
  - **A bad upload** is refused by the VM, and the site keeps the last good list. The bucket keeps every version for 90 days, so you can also download an older one.
- **Rotate the deploy key:** a user can have two keys, so make the new one before deleting the old one. From `infra/aws/terraform/environment`:
  ```sh
  user=$(terraform output -raw deploy_user)
  old=$(aws iam list-access-keys --user-name "$user" --query 'AccessKeyMetadata[0].AccessKeyId' --output text)
  # the read / printf / unset lines from step 7, then:
  aws iam delete-access-key --user-name "$user" --access-key-id "$old"
  ```
- **Shell on the VM:** `aws ssm start-session --target <instance_id>`. This needs the Session Manager plugin for the AWS CLI.
- **Logs and status:**
  ```sh
  cd /opt/friendlyfire
  sudo docker compose ps
  sudo docker compose logs -f gateway-service
  sudo docker stats --no-stream
  ```
- **Restart one service:** `sudo docker compose restart <service>`.
- **OS updates:** Ubuntu installs security updates by itself (unattended-upgrades). Reboot now and then, from Session Manager with `sudo reboot`. Everything starts again by itself.

### Backups and restoring the database

- **Two layers:** the data disk keeps Postgres (and Caddy's certificates) when the VM is rebuilt. On top of that, every night at about 08:00 UTC the VM dumps the database (`pg_dump`, custom format) to the `backup_bucket` output, as `postgres/<date>.dump`. Each dump is kept 14 days (Terraform `backup_days`). A night missed while the VM was off runs at the next boot.
- **Is it working:** on the VM, `systemctl list-timers friendlyfire-postgres-backup` (next and last run) and `journalctl -u friendlyfire-postgres-backup` (the last run's output).
- **Commands**, on the VM through Session Manager:
  ```sh
  sudo bash /opt/friendlyfire/postgres-backup.sh dev backup                 # a dump now, before something risky
  sudo bash /opt/friendlyfire/postgres-backup.sh dev list
  sudo bash /opt/friendlyfire/postgres-backup.sh dev restore latest         # or a name from list
  ```
- **A restore** stops the services that use the database, replaces its contents with the dump in one transaction (a failure changes nothing), and starts them again. Rooms in progress end, as with a deploy.
- **Locally:** `aws s3 cp s3://<backup_bucket>/postgres/<name> .`, then `pg_restore -d <database> --clean --if-exists --no-owner <name>` loads real data into a local stack.
- **A lost data disk:** `terraform apply` creates and attaches a new, empty one. On the VM, format and mount it: `sudo mkfs.ext4 -L ffdata /dev/disk/by-id/nvme-Amazon_Elastic_Block_Store_<volume id without the dash>`, then `sudo mount -a && sudo mkdir -p /srv/friendlyfire/postgres /srv/friendlyfire/caddy/data /srv/friendlyfire/caddy/config`. Deploy, then restore the latest dump. (deploy.sh refuses to start while the disk isn't mounted, so Postgres never writes to the system disk by mistake.)

### Deleting the environment

The data disk has `prevent_destroy`, so `terraform destroy` stops before it. Take a last dump (`postgres-backup.sh dev backup`) and download it, remove the guard, then destroy. The backups bucket is deleted only once it's empty. ECR images are deleted with the environment.

## prod (later)

The same steps with `environment = "prod"`, the branch `prod/main` and the GitHub environment `prod`:
- add `prod` to the workflow's `environment` choices, and `prod/main` to its `push` branches
- its own deploy user (`friendlyfire-prod-deploy`): its key goes in the `prod` environment's secrets
- a production Auth0 tenant (FF-608) gets its own parameters
