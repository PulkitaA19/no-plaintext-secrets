<div align="center">

# 🔐 No-Plaintext-Secrets Deploy with Basic Drift Detection

**Deploy a Dockerized app on AWS EC2 with no `.env` files, no static AWS keys, and automatic alerts when production drifts from what you deployed.**

![AWS](https://img.shields.io/badge/AWS-EC2%20%7C%20Secrets%20Manager%20%7C%20IAM-FF9900?logo=amazonaws&logoColor=white)
![Docker](https://img.shields.io/badge/Docker-Non--root%20Image-2496ED?logo=docker&logoColor=white)
![FastAPI](https://img.shields.io/badge/FastAPI-Python-009688?logo=fastapi&logoColor=white)
![Bash](https://img.shields.io/badge/Bash-Automation-4EAA25?logo=gnubash&logoColor=white)
![Focus](https://img.shields.io/badge/Focus-DevSecOps-critical)

[The Problem](#-the-problem) • [Architecture](#-architecture) • [How It Works](#-how-it-works) • [Quick Start](#-quick-start) • [Trade-offs](#-deliberate-trade-offs) • [FAQ](#-faq)

</div>

---

## 🎯 The Problem

This project skips heavy enterprise orchestration. It uses plain scripts, Docker, and native AWS IAM to close four gaps that show up in most beginner deployments:

| Risk | What goes wrong |
| --- | --- |
| 💾 **Secrets in Git and on disk** | A `.env` file on the server (or in Git) is exposed to EBS snapshots, log collectors, and directory-traversal bugs. |
| 🔑 **Static cloud credentials** | `aws configure` saves long-lived keys in `~/.aws/credentials`. If the server is compromised, the keys work until someone revokes them. |
| 🐳 **Secrets baked into images** | Copying `.env` or hardcoding values in a `Dockerfile` embeds them in image layers, readable with `docker history`. |
| 👻 **Unnoticed drift** | Someone SSHs in, stops the container, and runs an old or test image. Production no longer matches the intended state and nobody is told. |

## ✅ The Solution

- 🚫 **No plaintext secrets on disk:** secrets go from AWS Secrets Manager into RAM, then into the container.
- 🪪 **No static keys:** an IAM Role on the EC2 instance provides short-lived, auto-rotating credentials.
- 📦 **Clean images:** `.dockerignore` blocks `.env` and `.git`, and no secrets appear in `ENV` or `ARG`.
- 🕵️ **Drift detection:** a cron job checks every 5 minutes that what is running is what was deployed.

---

## 🏗 Architecture

```mermaid
flowchart TD
    SM["🔐 AWS Secrets Manager<br/>(encrypted at rest with KMS)"]
    IAM["🪪 IAM Instance Profile<br/>(short-lived STS tokens via IMDSv2)"]

    subgraph EC2["☁️ EC2 Instance"]
        D["📜 deploy.sh<br/>(in-memory injection)"]
        C["🐳 Docker Container<br/>(FastAPI app)"]
        S[("📝 deploy-state.json")]
        DR["⏱ drift-check.sh<br/>(cron, every 5 min)"]
    end

    LOG["🚨 /var/log/app-drift.log"]

    SM --> IAM --> D
    D -- "docker run -e ..." --> C
    D -- "writes state" --> S
    DR -- "reads expected state" --> S
    DR -- "inspects container + HTTP probe" --> C
    DR -- "[OK] / [ALERT_DRIFT] / [ALERT_HEALTH]" --> LOG
```

---

## ⚙️ How It Works

Click each component to expand.

<details>
<summary><b>A. Fail-fast backend service</b> (<code>main.py</code>)</summary>

- A lightweight **FastAPI** service with two endpoints:
    - `/health`: liveness probe
    - `/status`: dependency check with **masked** secrets (e.g. `aw****99`), so credentials never leak into HTTP responses or logs
- On startup it checks `MOCK_API_KEY` and `MOCK_DB_PASSWORD` with `os.getenv()`. If either is missing, it prints an error to `stderr` and exits with `sys.exit(1)`.
- **Why:** a misconfigured container should fail at boot, not throw errors during live traffic.

</details>

<details>
<summary><b>B. Hardened container image</b> (<code>Dockerfile</code>, <code>.dockerignore</code>)</summary>

- Packages the app into a slim image: `no-plaintext-secrets:v1.0.0`.
- `.dockerignore` keeps `.env`, `.git`, and virtual environments out of the build context.
- The container runs as an unprivileged user (`appuser`, UID 1000), not `root`.
- No `ENV` or `ARG` secret declarations anywhere.
- **Why:** non-root limits the blast radius of a container escape, and a clean image is safe to store in any registry.

</details>

<details>
<summary><b>C. Zero-key cloud IAM</b> (<code>infra/secrets-policy.json</code>)</summary>

- An IAM Role (`EC2-App-Secrets-Role`) is attached to the EC2 instance through an **Instance Profile**.
- The AWS CLI on the host gets temporary, auto-rotating **STS credentials** from the Instance Metadata Service (IMDSv2).
- The policy gives **read-only** access to one secret only: `app/production/backend`.
- **Why:** `~/.aws/credentials` never exists, and reading any other secret fails with `AccessDeniedException` (least privilege).

</details>

<details>
<summary><b>D. Pull-at-deploy pipeline</b> (<code>deploy-spec.json</code>, <code>deploy.sh</code>)</summary>

1. Reads `app_name`, `image`, `port`, `aws_region`, and `secret_name` from `deploy-spec.json`.
2. Runs `aws secretsmanager get-secret-value` into a Bash variable (`SECRET_JSON`) and parses it with `jq` in memory.
3. Stops and removes any existing container with the same name.
4. Starts the new container with secrets passed via `-e`, then immediately runs `unset` to wipe the variables from shell memory.
5. Checks that `/health` returns `200 OK`, then writes `deploy-state.json` (container ID, image tag, port, UTC timestamp).

**Result:** secrets travel from KMS-encrypted storage, over TLS, into RAM, then into the container runtime without touching disk. `deploy-state.json` becomes the source of truth for what was officially deployed.

</details>

<details>
<summary><b>E. Continuous drift detection</b> (<code>drift-check.sh</code> + <code>cronie</code>)</summary>

Runs every 5 minutes and:

1. Reads the expected state from `deploy-state.json`.
2. Queries Docker with an anchored filter, `--filter "name=^/secrets-backend$"`, so a container like `secrets-backend-test` doesn't cause a false match.
3. Checks three failure conditions:
    - 🛑 container is stopped or missing
    - 🏷 live image tag differs from `deploy-state.json`
    - 💔 `/health` doesn't return HTTP `200`
4. Logs `[OK]`, `[ALERT_DRIFT]`, or `[ALERT_HEALTH]` with a UTC timestamp to `/var/log/app-drift.log`.

**Why:** catches manual tampering (such as an unapproved image tag) and silent crashes automatically.

</details>

---

## 🛠 Tech Stack

| Layer | Tools |
| --- | --- |
| App | Python, FastAPI, Uvicorn |
| Containers | Docker |
| Cloud | AWS EC2, Secrets Manager, IAM Instance Profile, KMS, IMDSv2 |
| Automation | Bash, `jq`, AWS CLI, cron (`cronie`) |

## 📁 Project Structure

```text
.
├── main.py                  # FastAPI app with fail-fast secret check
├── Dockerfile               # Non-root, secret-free image
├── .dockerignore            # Keeps .env / .git out of the build
├── deploy-spec.json         # Declarative intent: app, image, port, region, secret
├── deploy.sh                # Pulls secrets into RAM and deploys the container
├── drift-check.sh           # Cron-driven drift detector
└── infra/
    └── secrets-policy.json  # Least-privilege IAM policy
```

---

## 🚀 Quick Start

### Prerequisites

- An AWS account and an EC2 instance (Amazon Linux) with `docker`, `jq`, AWS CLI, and `cronie` installed
- A secret named `app/production/backend` in Secrets Manager containing `MOCK_API_KEY` and `MOCK_DB_PASSWORD`

### 1. Set up IAM

Create the `EC2-App-Secrets-Role` role using the policy in `infra/secrets-policy.json` and attach it to your EC2 instance as an Instance Profile. Do **not** run `aws configure`.

### 2. Configure the deployment

Example `deploy-spec.json`:

```json
{
  "app_name": "secrets-backend",
  "image": "no-plaintext-secrets:v1.0.0",
  "port": 8000,
  "aws_region": "ap-south-1",
  "secret_name": "app/production/backend"
}
```

### 3. Build and deploy

```bash
git clone https://github.com/<your-username>/<repo-name>.git
cd <repo-name>

docker build -t no-plaintext-secrets:v1.0.0 .

chmod +x deploy.sh drift-check.sh
./deploy.sh

curl http://localhost:8000/health
curl http://localhost:8000/status    # secrets appear masked
```

### 4. Turn on drift detection

```bash
(crontab -l 2>/dev/null; echo "*/5 * * * * /path/to/drift-check.sh") | crontab -
```

### 🧪 Try it: simulate drift

```bash
docker stop secrets-backend      # pretend someone tampered with the server
./drift-check.sh                 # or wait up to 5 minutes for cron
tail -n 20 /var/log/app-drift.log   # look for [ALERT_DRIFT]
```

### ✅ Prove least privilege

Try to read any other secret from the instance. It should fail with `AccessDeniedException`.

---

## ⚖️ Deliberate Trade-offs

| Choice | What I Built | Production-grade Alternative | Why I Chose This |
| --- | --- | --- | --- |
| **Secret delivery** | Runtime `-e` variables | Secrets mounted as files in an in-memory `tmpfs` volume (like Docker Swarm / Kubernetes secrets) | Fixes Git and image-layer leaks simply. The catch: anyone with root or Docker socket access can still see them via `docker inspect` or `/proc/<pid>/environ`. |
| **Drift check** | Compare image tags | Pin immutable SHA-256 digests and use reconcilers like ArgoCD or ECS desired-state controllers that auto-heal | Tags are transparent and easy to debug. The catch: mutable tags can be overwritten locally, and this setup alerts rather than auto-fixes. |
| **Cloud auth** | EC2 IAM Instance Profile | OIDC Workload Identity Federation | Native AWS pattern with no third-party broker and least privilege. |
| **Bash safety** | `set -euo pipefail`, but **no** `set -x` | n/a | Debug tracing would print the `-e MOCK_API_KEY=...` command, leaking secrets into terminal logs. |

## ❓ FAQ

<details>
<summary><b>Can someone still read the secrets on the server?</b></summary>

Yes, at the host level. Anyone with root or Docker socket access can use `docker inspect` or read `/proc/<pid>/environ`. This design closes the Git, disk, and image-registry leak paths without extra tooling. The next hardening step is mounting secrets as `tmpfs` files instead of env vars.

</details>

<details>
<summary><b>Why an Instance Profile instead of <code>aws configure</code>?</b></summary>

`aws configure` writes long-lived keys to `~/.aws/credentials`, which stay valid until manually rotated. An Instance Profile provides short-lived credentials through IMDSv2, with nothing stored on disk.

</details>

<details>
<summary><b>Why anchor the Docker name filter?</b></summary>

Docker's name filter matches substrings. Anchoring it as `^/secrets-backend$` prevents `secrets-backend-test` from being mistaken for the real container.

</details>

---

## 🔭 Future Improvements

- [ ] Mount secrets via `tmpfs` instead of environment variables
- [ ] Compare image **SHA-256 digests** instead of tags
- [ ] Auto-heal drift instead of only alerting
- [ ] Send alerts to Slack or email via SNS
- [ ] Add a GitHub Actions workflow for build and deploy
- [ ] Provision the IAM role and EC2 with Terraform

## 💡 What I Learned

- How IAM Instance Profiles and IMDSv2 replace static cloud credentials
- Why secrets should never touch Git, disk, or image layers
- How fail-fast startup and health checks make deployments safer
- How a declarative state file plus a simple monitor can detect configuration drift

---

<div align="center">

### 👩‍💻 Created by **Pulkita Agrawal**

If this project helped you, consider giving it a ⭐

</div>