# Local development (no Docker)

The inner loop runs natively: a local SurrealDB process, the API under `uv`,
and the Next.js dev server under `npm`. No container is built or started while
you work. Containers are only for release verification, where the image and the
protected Compose deployment are checked (`make release-test`,
`deploy/ontology/README.md`).

`make dev` is the single entry point. It starts the database, applies
migrations, starts the API and the worker, and starts the UI.

## Prerequisites

| Tool | Version | Notes |
|------|---------|-------|
| Python | 3.11.5 – 3.12 | `uv` controls this; see `requires-python` in `pyproject.toml` |
| [uv](https://docs.astral.sh/uv/) | current | creates the venv and runs the API, worker and tests |
| Node.js | >= 22.12.0 | see `engines` in `frontend/package.json` |
| [SurrealDB](https://surrealdb.com/install) | any v2 | `surreal version` must start with `2.` |

Docker is not required. Nothing in the loop below invokes `docker`.

Install SurrealDB v2 for your platform, for example by downloading the release
archive for your OS/architecture from
[github.com/surrealdb/surrealdb/releases](https://github.com/surrealdb/surrealdb/releases)
and putting the `surreal` binary on `PATH`:

```bash
# macOS (Apple Silicon) example; use the asset that matches your platform.
curl -sSL -o surreal.tgz \
  https://github.com/surrealdb/surrealdb/releases/download/v2.7.0/surreal-v2.7.0.darwin-arm64.tgz
tar xzf surreal.tgz && sudo mv surreal /usr/local/bin/
surreal version   # 2.7.0 for macos on aarch64
```

The pinned `surrealdb/surrealdb:v2` image resolves to SurrealDB **2.7.0**. Any
v2 build works for development; the release verification still runs the pinned
image, so a difference in minor version is caught there, not here.

## First run

```bash
cp .env.example .env        # settings that compose used to provide, see below
uv sync                     # create .venv and install the backend
(cd frontend && npm ci)     # install the UI dependencies once
make dev
```

`make dev` prints the API and UI addresses and keeps running until you press
Ctrl-C, which stops the database, API, worker and UI it started.

| Service | Address | Log |
|---------|---------|-----|
| SurrealDB | `ws://127.0.0.1:8000/rpc` | `surreal_data/surreal.log` |
| API | <http://127.0.0.1:5055> (docs at `/docs`) | `surreal_data/api.log` |
| Worker | — | `surreal_data/worker.log` |
| UI | <http://127.0.0.1:3000> | terminal |

Schema migrations are applied by the API at startup (the same path the image
uses), so the first start creates tables in the new database. `SURREAL_URL` must
point at a running server or the API retries and then exits with
`CRITICAL: Database migration failed`; `make dev` starts one for you.

## What compose used to provide

`docker-compose.yml` injected these into the `open_notebook` service and ran
SurrealDB as a `surrealdb` container. Natively the same values come from `.env`,
which `make dev` loads for the API and the worker.

| Setting | What compose provided | Natively |
|---------|-----------------------|----------|
| `SURREAL_URL` | `ws://surrealdb:8000/rpc` — the container's service name | `ws://127.0.0.1:8000/rpc` — the local process |
| `SURREAL_USER` | `${SURREAL_USER:-root}` | same `.env` value; `make database` starts the server with it |
| `SURREAL_PASSWORD` | `${SURREAL_PASSWORD:-root}` | same `.env` value; `make database` starts the server with it |
| `SURREAL_NAMESPACE` / `SURREAL_DATABASE` | `open_notebook` / `open_notebook` | set explicitly in `.env.example`; the code defaults to the same |
| `OPEN_NOTEBOOK_ENCRYPTION_KEY` | `${OPEN_NOTEBOOK_ENCRYPTION_KEY:-change-me-to-a-secret-string}` | `.env` value; replace it before saving provider keys |
| `OPEN_NOTEBOOK_PASSWORD` | empty (authentication off) | `.env` value; empty means off |
| `OPEN_NOTEBOOK_WORKER_MAX_TASKS` | default 5 | `make dev` passes the same default |
| Published ports | API `5055`, UI `8502` in the image | API `5055`, UI `3000` from `npm run dev` |
| Data volumes | `./surreal_data`, `./notebook_data` | same host directories, written directly |
| Marker / Docling / Crawl4AI | opt-in image layers | opt-in `uv` sync, not enabled by default |

The API and worker must agree on the database connection: both read the same
`.env`, and `make dev` starts both with `--env-file .env`.

The UI reaches the API through Next.js rewrites. `INTERNAL_API_URL` defaults to
`http://localhost:5055`, which is already correct for a local API.

## Everyday commands

| Command | What it does |
|---------|--------------|
| `make dev` | database + API + worker + UI (`make start-all` is an alias) |
| `make dev-down` / `make stop-all` | stop everything it started |
| `make database` | start only the local SurrealDB process |
| `make db-stop` | stop only the database |
| `make api` | run only the API against the configured `.env` |
| `make worker` | run only the worker |
| `make frontend` | run only the UI |
| `make status` | show which of the four is running |
| `make test-ontology` | ontology test suite against a local database |
| `make ruff` / `make lint` | lint / type-check the backend |

`make database` writes a pid file to `surreal_data/surreal.pid`, refuses to
start a second server while that one is running, and fails with the server's
own log line if the port is already taken by something else. `make dev` stops
the database, API, worker and UI it started when it exits: Ctrl-C, the UI
exiting, or a startup failure. If a run was interrupted in a way that left
processes behind, `make dev-down` stops all of them, including a SurrealDB
process that holds the bind port without a readable pid file. The storage
engine is chosen by the path prefix
(`surrealkv:` by default, `rocksdb:` if you prefer), and the data stays in
`surreal_data/` between runs. Delete that directory to start from an empty
database; the next `make dev` recreates the schema.

To point the API at a database you already run, set `SURREAL_URL` in `.env` and
skip `make database`, for example `make api` against a Surrealist instance.

## Tests

The ontology suite needs a real SurrealDB because the schema, transactions and
record links are what it checks. It starts **no container**:

- `SURREAL_URL` set: the suite uses that server.
- otherwise: it runs the local `surreal` executable (`SURREAL_BIN`, else
  `surreal` on `PATH`) on a free port with the in-memory engine for the
  session, and stops it in teardown. Each test uses a fresh namespace and
  database name.

```bash
make test-ontology
# or, with a specific binary:
SURREAL_BIN=/usr/local/bin/surreal uv run pytest tests/ontology -q
```

When neither a configured URL nor a local binary is available the database
tests skip with a message naming the missing prerequisite. Set
`ONTOLOGY_DB_REQUIRED=1` to fail instead of skipping, as a CI job that intends
to run them should.

The rest of `tests/` runs without any database:

```bash
uv run pytest tests -q
(cd frontend && npm run lint && npm test)
```

`tests/integration/` is the exception: those tests exercise the container
image and the protected Compose deployment, and they are marked `integration`.
They need Docker and are excluded from the default run by `addopts` in
`pyproject.toml`. They belong to release verification, not the inner loop.

## What CI runs on every pull request

`.github/workflows/ci.yml` runs the same commands as the table below, on
Ubuntu, with no container: the ontology job installs a SurrealDB v2 binary and
sets `ONTOLOGY_DB_REQUIRED=1`, so a missing or broken database fails the job
instead of skipping the tests. A pull request that breaks a test, a type, a
lint rule or the frontend build fails.

| Job | Commands |
|-----|----------|
| Backend | `uv sync --frozen`, `uv run ruff check .`, `uv run ruff format --check .`, `uv run python -m mypy .`, `ONTOLOGY_DB_REQUIRED=1 uv run pytest tests/ontology -q` |
| Frontend | `npm ci`, `npm run lint`, `npm test`, `npm run build` |
| Deployment and docs | `uv run pytest tests/test_ontology_deployment_config.py -q`, `uv run python scripts/check_md_links.py` |

Run them locally with `make lint` (ruff plus mypy), `make test-ontology`,
`make docs-links`, and in `frontend/` with `npm run lint && npm test && npm run
build`. `make deploy-check` runs the deployment-config suite.

The mypy settings live in `[tool.mypy]` in `pyproject.toml`.

## Release verification (Docker)

Containers remain only here:

```bash
make docker-build-local          # build the image
make release-test TAG=1.15.2     # fresh install + upgrade against real images
make release-stack TAG=...       # browsable RC stack on release-test/rc-stack.sh
```

and the protected deployment in `deploy/ontology/`, whose guide is
`deploy/ontology/README.md`.

## Troubleshooting

**`surreal` not found.** Install SurrealDB v2, or set `SURREAL_BIN` in `.env`
to its absolute path. Both `make database` and the tests read it.

**API exits with `Database did not become reachable`.** The server at
`SURREAL_URL` is not up, or `SURREAL_USER` / `SURREAL_PASSWORD` in `.env` do not
match what the server was started with. `make database` starts the server with
the `.env` values, so they agree by construction; a database you started
yourself must be started with the same credentials.

**`make dev` says `frontend/node_modules` is missing.** Run `npm ci` in
`frontend/` once.

**UI loads but API calls fail.** Check `surreal_data/api.log` and confirm the
API answers on `http://127.0.0.1:5055/health`.
