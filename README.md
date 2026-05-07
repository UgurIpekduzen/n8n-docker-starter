# n8n Docker Starter

Run n8n automation platform with Docker. Optionally expose it to the internet via ngrok.

## Requirements

- [Docker](https://docs.docker.com/get-docker/) and Docker Compose
- [Task](https://taskfile.dev/installation/) — cross-platform task runner
- n8n **2.16.1** (pinned in `Dockerfile`)

## Installation

### 1. Clone the repository

```bash
git clone <repo-url>
cd n8n-docker-starter
```

### 2. Install Task

**Windows**
```powershell
winget install Task.Task
```

**Linux / WSL**
```bash
sh -c "$(curl --location https://taskfile.dev/install.sh)" -- -d -b ~/.local/bin
```

### 3. Start

```bash
task start
```

The script will prompt for the following on first run:

| Prompt | Description |
|--------|-------------|
| ngrok Auth Token | Leave empty to run without a public URL — [get yours here](https://dashboard.ngrok.com/get-started/your-authtoken) |
| ngrok Basic Auth password | Protects the public URL with a password prompt (username defaults to `admin`) |
| n8n Admin Email | Used to auto-create the owner account on first boot |
| n8n Admin Password | Used to auto-create the owner account on first boot |
| N8N Encryption Key | Optional but recommended — generate with `openssl rand -hex 32` (Linux/macOS) or `[Convert]::ToBase64String((1..32 \| % { [byte](Get-Random -Max 256) }))` (Windows) |
| Timezone | Select from list |

Answers are saved to `.env` and will not be asked again on subsequent runs.

## Usage

| Command | Description |
|---------|-------------|
| `task start` | Configure and start n8n |
| `task stop` | Stop all containers |
| `task restart` | Restart n8n |
| `task down` | Stop and remove containers (data is preserved) |
| `task purge` | Backup, then stop and remove containers and all n8n data (irreversible) |
| `task backup` | Take a manual backup |
| `task logs` | Stream n8n logs |
| `task ps` | Show running containers |
| `task shell` | Open a shell inside the n8n container |

## Services

| Service | URL |
|---------|-----|
| n8n | http://localhost:5678 |
| ngrok dashboard | http://localhost:4040 (when ngrok is active) |

## Default Credentials

| Field | Default Value |
|-------|---------------|
| Email | `admin@example.com` |
| Password | `Admin1234!` |

> **These are the defaults set in `.env`. Change them before exposing n8n to the internet.**

## Backups

Backups are stored in the `backups/` directory as timestamped `.tar.gz` files.

- **Automatic:** A backup is taken every night at 00:00 by the `backup` container.
- **On purge:** A backup is taken automatically before `task purge` deletes all data.
- **Manual:** Run `task backup` at any time.

Backups older than 7 days are deleted automatically.

## Restoring a Backup

`task start` automatically restores the latest backup if no data volume exists (e.g. after `task purge` or on a fresh machine). Just place the backup file in the `backups/` directory and run `task start`.

To restore manually to a specific backup:

1. Stop n8n: `task down`
2. Delete the existing data volume: `docker volume rm n8n-docker_n8n_data`
3. Place the desired backup file in the `backups/` directory.
4. Run `task start` — it will detect the missing volume and restore automatically.

## Upgrading n8n

1. Stop n8n: `task down`
2. Take a manual backup: `task backup`
3. Update the version in `Dockerfile`:
   ```
   FROM n8nio/n8n:2.16.1  →  FROM n8nio/n8n:<new-version>
   ```
4. Start n8n: `task start` (rebuilds the image automatically)

## Notes

- With a free ngrok account the public URL changes on every restart. A static domain can be configured via `--domain` in `docker-compose.yaml`.
- n8n data is stored in a Docker volume (`n8n_data`) and persists across container restarts and removals.
- `.env` and `backups/` are listed in `.gitignore` and will not be committed to version control.
