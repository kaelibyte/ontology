.PHONY: dev dev-down run frontend check ruff database db-stop lint api api-stop start-all stop-all status clean-cache worker worker-start worker-stop worker-restart
.PHONY: test-ontology docs-links deploy-check docker-buildx-prepare docker-buildx-clean docker-buildx-reset
.PHONY: docker-push docker-push-latest docker-release docker-build-local tag export-docs
.PHONY: release-test release-stack release-stack-down

# Get version from pyproject.toml
VERSION := $(shell grep -m1 version pyproject.toml | cut -d'"' -f2)

# Image names for both registries. `make docker-push*` needs `docker login` on
# Docker Hub and GHCR; CI does this automatically and needs the
# DOCKER_USERNAME/DOCKER_PASSWORD secrets for the Docker Hub half.
DOCKERHUB_IMAGE := kaelibyte/kaeli-notebook
GHCR_IMAGE := ghcr.io/kaelibyte/open-notebook

# Build platforms
PLATFORMS := linux/amd64,linux/arm64

# === Native development (no Docker; see docs/7-DEVELOPMENT/local-development.md) ===
# Every recipe below loads .env (copy .env.example) and talks to a local
# SurrealDB process, so the inner loop starts no containers. Set SURREAL_BIN in
# .env or PATH when `surreal` is not on PATH.
SURREAL_BIN ?= surreal
# The database bind address defaults to the host and port of SURREAL_URL in
# .env (ws://127.0.0.1:8000/rpc -> 127.0.0.1:8000), so the server `make
# database` starts and the address the API connects to cannot disagree.
# Override SURREAL_URL on the command line to derive it from another value.
SURREAL_URL ?= $(shell sed -n 's/^SURREAL_URL=//p' .env 2>/dev/null | head -1)
SURREAL_SERVER ?= $(patsubst wss://%,%,$(patsubst ws://%,%,$(SURREAL_URL)))
SURREAL_BIND ?= $(word 1,$(subst /, ,$(SURREAL_SERVER)))
SURREAL_STORAGE ?= surrealkv
SURREAL_DATA_DIR ?= surreal_data
SURREAL_USER ?= root
SURREAL_PASS ?= root
SURREAL_PIDFILE ?= $(SURREAL_DATA_DIR)/surreal.pid
# The `dev` recipe changes directory into frontend/ to run the UI, so its
# cleanup resolves paths against the repository root explicitly.
SURREAL_ROOT := $(CURDIR)
SURREAL_PIDFILE_ABS := $(SURREAL_ROOT)/$(SURREAL_PIDFILE)
API_PORT ?= 5055

database:
	@test -n "$(SURREAL_BIND)" || (echo "usage: make database [SURREAL_BIND=127.0.0.1:8000]"; exit 1)
	@if [ -f "$(SURREAL_PIDFILE)" ] && kill -0 "$$(cat $(SURREAL_PIDFILE))" 2>/dev/null; then \
		echo "✅ SurrealDB already running (pid $$(cat $(SURREAL_PIDFILE)))"; \
		exit 0; \
	fi
	@rm -f "$(SURREAL_PIDFILE)"
	@command -v "$(SURREAL_BIN)" >/dev/null 2>&1 || \
		(echo "❌ $(SURREAL_BIN) not found. Install SurrealDB v2 or set SURREAL_BIN in .env (docs/7-DEVELOPMENT/local-development.md)."; exit 1)
	@mkdir -p "$(SURREAL_DATA_DIR)"
	@echo "🗄️  Starting local SurrealDB ($(SURREAL_STORAGE)) on $(SURREAL_BIND)..."
	@set +e; \
	"$(SURREAL_BIN)" start --no-banner --log info \
		--bind "$(SURREAL_BIND)" --user "$(SURREAL_USER)" --pass "$(SURREAL_PASS)" \
		"$(SURREAL_STORAGE):$(SURREAL_DATA_DIR)/data.db" \
		> "$(SURREAL_DATA_DIR)/surreal.log" 2>&1 & \
	started=$$!; \
	i=0; until curl -sf "http://$(SURREAL_BIND)/health" >/dev/null 2>&1 || [ "$$i" -ge 30 ]; do i=$$((i+1)); sleep 1; done; \
	p=$$(pgrep -P "$$started" 2>/dev/null | head -1); [ -n "$$p" ] || p=$$started; \
	if [ "$$i" -ge 30 ] || ! kill -0 "$$p" 2>/dev/null || grep -q "Address already in use" "$(SURREAL_DATA_DIR)/surreal.log" 2>/dev/null; then \
		echo "❌ Could not start SurrealDB on $(SURREAL_BIND); see $(SURREAL_DATA_DIR)/surreal.log"; \
		kill "$$started" "$$p" 2>/dev/null; rm -f "$(SURREAL_PIDFILE)"; exit 1; \
	fi; \
	echo "$$p" > "$(SURREAL_PIDFILE)"; \
	echo "   ✅ SurrealDB ready (pid $$p), log: $(SURREAL_DATA_DIR)/surreal.log"

db-stop:
	@if [ -f "$(SURREAL_PIDFILE)" ] && kill -0 "$$(cat $(SURREAL_PIDFILE))" 2>/dev/null; then \
		kill "$$(cat $(SURREAL_PIDFILE))" && echo "🛑 SurrealDB stopped"; \
	else \
		echo "SurrealDB not running"; \
	fi
	@rm -f "$(SURREAL_PIDFILE)"

# One entry point for the whole stack: database, API, worker and UI, exactly as
# they run on a developer machine. The UI runs in the foreground; the API, the
# worker and the database run in the background, and the trap removes every one
# of them when this recipe ends -- Ctrl-C, the UI exiting, or a startup failure.
# `make` itself ignores SIGINT while a recipe runs, so Ctrl-C reaches this
# recipe's shell, which is what handles it. `make dev-down` stops the same
# processes when a previous run was interrupted in a way that left them behind.
dev: database
	@command -v uv >/dev/null 2>&1 || (echo "❌ uv not found (https://docs.astral.sh/uv/)."; kill "$$(cat $(SURREAL_PIDFILE))" 2>/dev/null; exit 1)
	@test -f .env || (echo "❌ No .env. Run: cp .env.example .env"; kill "$$(cat $(SURREAL_PIDFILE))" 2>/dev/null; exit 1)
	@test -d frontend/node_modules || (echo "❌ frontend/node_modules missing. Run: cd frontend && npm ci"; kill "$$(cat $(SURREAL_PIDFILE))" 2>/dev/null; exit 1)
	@set -a; . ./.env; set +a; \
	hostport=$(SURREAL_BIND); \
	uv sync --frozen --quiet || exit 1; \
	ui_pid=; \
	cleanup() { \
		for p in $$uv_pids; do \
			[ -n "$$p" ] && kill "$$p" 2>/dev/null; \
		done; \
		[ -n "$$ui_pid" ] && kill "$$ui_pid" 2>/dev/null; \
		kill "$$(cat "$(SURREAL_PIDFILE_ABS)" 2>/dev/null)" 2>/dev/null; \
		rm -f "$(SURREAL_PIDFILE_ABS)"; \
	}; \
	trap 'cleanup; exit 0' INT TERM EXIT; \
	uv run --env-file .env uvicorn api.main:app --host 127.0.0.1 --port "$${API_PORT:-$(API_PORT)}" --reload \
		> "$(SURREAL_DATA_DIR)/api.log" 2>&1 & uv_pids=$$!; \
	uv run --env-file .env surreal-commands-worker --import-modules commands \
		--max-tasks "$${OPEN_NOTEBOOK_WORKER_MAX_TASKS:-5}" > "$(SURREAL_DATA_DIR)/worker.log" 2>&1 & uv_pids="$$uv_pids $$!"; \
	j=0; until curl -sf "http://$$hostport/health" >/dev/null 2>&1 || [ "$$j" -ge 60 ]; do j=$$((j+1)); sleep 1; done; \
	if [ "$$j" -ge 60 ]; then \
		echo "❌ SurrealDB did not answer on $$hostport; see $(SURREAL_DATA_DIR)/surreal.log"; \
		exit 1; \
	fi; \
	echo "✅ Stack up (Ctrl-C stops database, API, worker and UI)"; \
	echo "   DB:   ws://$$hostport/rpc   (log: $(SURREAL_DATA_DIR)/surreal.log)"; \
	echo "   API:  http://127.0.0.1:$${API_PORT:-$(API_PORT)}/docs   (log: $(SURREAL_DATA_DIR)/api.log)"; \
	echo "   UI:   http://127.0.0.1:3000"; \
	echo "   logs: $(SURREAL_DATA_DIR)/{surreal,api,worker}.log"; \
	cd frontend && npm run dev

# Recovery for an interrupted `make dev`. Also stops a local SurrealDB whose
# pid file is stale or missing but whose port is held, by killing the process
# listening on the configured bind address.
dev-down:
	@$(MAKE) --no-print-directory db-stop
	@pkill -f "uvicorn api.main:app" || true
	@pkill -f "surreal-commands-worker" || true
	@pkill -f "next dev" || true
	@port="$(SURREAL_BIND)"; \
	pid=$$(lsof -nP -tiTCP:$${port##*:} -sTCP:LISTEN 2>/dev/null | head -1); \
	if [ -z "$$pid" ]; then \
		pid=$$(pgrep -f "surreal start .*--bind $$port" 2>/dev/null | head -1); \
	fi; \
	if [ -n "$$pid" ] && ps -p "$$pid" -o comm= 2>/dev/null | grep -q surreal; then \
		kill "$$pid" 2>/dev/null && echo "🛑 SurrealDB on $$port stopped"; \
	fi

# Run the ontology suite against a local SurrealDB: no container is started.
# Without a local binary or SURREAL_URL the database fixtures skip; set
# ONTOLOGY_DB_REQUIRED=1 to fail instead.
test-ontology:
	uv run pytest tests/ontology -q

run:
	@echo "⚠️  Warning: Starting frontend only. For full functionality, use 'make start-all'"
	cd frontend && npm run dev

frontend:
	cd frontend && npm run dev

# The same checks .github/workflows/ci.yml runs (docs/7-DEVELOPMENT/local-development.md).
lint:
	uv run ruff check .
	uv run ruff format --check .
	uv run python -m mypy .

ruff:
	ruff check . --fix

docs-links:
	uv run python scripts/check_md_links.py --include-untracked

# Renders the protected and hosted Compose models and validates the pins,
# credentials and network policy. `docker compose config` only renders the
# files; no container is created or started.
deploy-check:
	@docker compose --env-file deploy/ontology/.env.example -f deploy/ontology/docker-compose.yml config --format json \
		| uv run python scripts/ontology/validate_compose.py
	@docker compose --env-file deploy/ontology/.env.example -f deploy/ontology/docker-compose.yml -f deploy/ontology/docker-compose.hosted.yml config --format json \
		| uv run python scripts/ontology/validate_compose.py --hosted

# === Docker Build Setup ===
docker-buildx-prepare:
	@docker buildx inspect multi-platform-builder >/dev/null 2>&1 || \
		docker buildx create --use --name multi-platform-builder --driver docker-container
	@docker buildx use multi-platform-builder

docker-buildx-clean:
	@echo "🧹 Cleaning up buildx builders..."
	@docker buildx rm multi-platform-builder 2>/dev/null || true
	@docker ps -a | grep buildx_buildkit | awk '{print $$1}' | xargs -r docker rm -f 2>/dev/null || true
	@echo "✅ Buildx cleanup complete!"

docker-buildx-reset: docker-buildx-clean docker-buildx-prepare
	@echo "✅ Buildx reset complete!"

# === Release Testing (see .github/RELEASE_PROCESS.md) ===

# Automated image gate: fresh install + upgrade against real images.
# Usage: make release-test TAG=1.12.0 OLD_TAG=1.11.0
release-test:
	@test -n "$(TAG)" || (echo "usage: make release-test TAG=<new> [OLD_TAG=<previous>]"; exit 1)
	bash scripts/release-test/release-image-test.sh all \
		"$(DOCKERHUB_IMAGE):$(TAG)" \
		$(if $(OLD_TAG),"$(DOCKERHUB_IMAGE):$(OLD_TAG)")

# Browsable RC stack for manual verification (optionally with a data dump).
# Usage: make release-stack TAG=1.12.0 [DUMP=/tmp/dev-dump.surql]
release-stack:
	@test -n "$(TAG)" || (echo "usage: make release-stack TAG=<tag> [DUMP=<dump.surql>]"; exit 1)
	bash scripts/release-test/rc-stack.sh up "$(TAG)" $(DUMP)

release-stack-down:
	bash scripts/release-test/rc-stack.sh down "$(or $(TAG),unused)"

# === Docker Build Targets ===

# Build production image for local platform only (no push).
# MARKER=baked builds the image with marker-pdf in its own venv, so the PDF
# engine needs no first-boot install (see the Dockerfile).
MARKER ?=
MARKER_BUILD_ARGS = $(if $(filter baked,$(MARKER)),--build-arg OPEN_NOTEBOOK_ENABLE_MARKER=true,)

docker-build-local:
	@echo "🔨 Building production image locally ($(shell uname -m))$(if $(MARKER_BUILD_ARGS), with marker-pdf baked in)..."
	$(if $(MARKER_BUILD_ARGS),docker build $(MARKER_BUILD_ARGS),docker build) \
		-t $(DOCKERHUB_IMAGE):$(VERSION) \
		-t $(DOCKERHUB_IMAGE):local \
		.
	@echo "✅ Built $(DOCKERHUB_IMAGE):$(VERSION) and $(DOCKERHUB_IMAGE):local"
	@echo "Run with: docker run -p 5055:5055 -p 3000:3000 $(DOCKERHUB_IMAGE):local"

# Build and push version tags ONLY (no latest) for both regular and single images
docker-push: docker-buildx-prepare
	@echo "📤 Building and pushing version $(VERSION) to both registries..."
	@echo "🔨 Building regular image..."
	docker buildx build --pull \
		--platform $(PLATFORMS) \
		--progress=plain \
		-t $(DOCKERHUB_IMAGE):$(VERSION) \
		-t $(GHCR_IMAGE):$(VERSION) \
		--push \
		.
	@echo "🔨 Building single-container image..."
	docker buildx build --pull \
		--platform $(PLATFORMS) \
		--progress=plain \
		--target single \
		-t $(DOCKERHUB_IMAGE):$(VERSION)-single \
		-t $(GHCR_IMAGE):$(VERSION)-single \
		--push \
		.
	@echo "✅ Pushed version $(VERSION) to both registries (latest NOT updated)"
	@echo "  📦 Docker Hub:"
	@echo "    - $(DOCKERHUB_IMAGE):$(VERSION)"
	@echo "    - $(DOCKERHUB_IMAGE):$(VERSION)-single"
	@echo "  📦 GHCR:"
	@echo "    - $(GHCR_IMAGE):$(VERSION)"
	@echo "    - $(GHCR_IMAGE):$(VERSION)-single"

# Update v1-latest tags to current version (both regular and single images)
docker-push-latest: docker-buildx-prepare
	@echo "📤 Updating v1-latest tags to version $(VERSION)..."
	@echo "🔨 Building regular image with latest tag..."
	docker buildx build --pull \
		--platform $(PLATFORMS) \
		--progress=plain \
		-t $(DOCKERHUB_IMAGE):$(VERSION) \
		-t $(DOCKERHUB_IMAGE):v1-latest \
		-t $(GHCR_IMAGE):$(VERSION) \
		-t $(GHCR_IMAGE):v1-latest \
		--push \
		.
	@echo "🔨 Building single-container image with latest tag..."
	docker buildx build --pull \
		--platform $(PLATFORMS) \
		--progress=plain \
		--target single \
		-t $(DOCKERHUB_IMAGE):$(VERSION)-single \
		-t $(DOCKERHUB_IMAGE):v1-latest-single \
		-t $(GHCR_IMAGE):$(VERSION)-single \
		-t $(GHCR_IMAGE):v1-latest-single \
		--push \
		.
	@echo "✅ Updated v1-latest to version $(VERSION)"
	@echo "  📦 Docker Hub:"
	@echo "    - $(DOCKERHUB_IMAGE):$(VERSION) → v1-latest"
	@echo "    - $(DOCKERHUB_IMAGE):$(VERSION)-single → v1-latest-single"
	@echo "  📦 GHCR:"
	@echo "    - $(GHCR_IMAGE):$(VERSION) → v1-latest"
	@echo "    - $(GHCR_IMAGE):$(VERSION)-single → v1-latest-single"

# Full release: push version AND update latest tags
docker-release: docker-push-latest
	@echo "✅ Full release complete for version $(VERSION)"

tag:
	@version=$$(grep '^version = ' pyproject.toml | sed 's/version = "\(.*\)"/\1/'); \
	echo "Creating tag v$$version"; \
	git tag "v$$version"; \
	git push origin "v$$version"


full:
	docker compose -f examples/docker-compose-full-local.yml --project-directory . up --build


api:
	uv run --env-file .env uvicorn api.main:app --host 127.0.0.1 --port $(API_PORT)

api-stop:
	@pkill -f "uvicorn api.main:app" || true

.PHONY: worker worker-start worker-stop worker-restart

worker: worker-start

worker-start:
	@echo "Starting surreal-commands worker..."
	uv run --env-file .env surreal-commands-worker --import-modules commands --max-tasks "$${OPEN_NOTEBOOK_WORKER_MAX_TASKS:-5}"

worker-stop:
	@echo "Stopping surreal-commands worker..."
	pkill -f "surreal-commands-worker" || true

worker-restart: worker-stop
	@sleep 2
	@$(MAKE) worker-start

# === Service Management ===
# `make dev` is the single entry point (database + API + worker + UI).
# `make start-all` is the same thing, kept for muscle memory.
start-all: dev

stop-all: dev-down
	@echo "✅ All services stopped!"

status:
	@echo "📊 Open Notebook Service Status:"
	@echo "Database (SurrealDB, local process):"
	@if [ -f "$(SURREAL_PIDFILE)" ] && kill -0 "$$(cat $(SURREAL_PIDFILE))" 2>/dev/null; then \
		echo "  ✅ Running (pid $$(cat $(SURREAL_PIDFILE)), log $(SURREAL_DATA_DIR)/surreal.log)"; \
	else \
		echo "  ❌ Not running"; \
	fi
	@echo "API Backend:"
	@pgrep -f "uvicorn api.main:app" >/dev/null && echo "  ✅ Running" || echo "  ❌ Not running"
	@echo "Background Worker:"
	@pgrep -f "surreal-commands-worker" >/dev/null && echo "  ✅ Running" || echo "  ❌ Not running"
	@echo "Next.js Frontend:"
	@pgrep -f "next dev" >/dev/null && echo "  ✅ Running" || echo "  ❌ Not running"

# === Documentation Export ===
export-docs:
	@echo "📚 Exporting documentation..."
	@uv run python scripts/export_docs.py
	@echo "✅ Documentation export complete!"

# === Cleanup ===
clean-cache:
	@echo "🧹 Cleaning cache directories..."
	@find . -name "__pycache__" -type d -exec rm -rf {} + 2>/dev/null || true
	@find . -name ".mypy_cache" -type d -exec rm -rf {} + 2>/dev/null || true
	@find . -name ".ruff_cache" -type d -exec rm -rf {} + 2>/dev/null || true
	@find . -name ".pytest_cache" -type d -exec rm -rf {} + 2>/dev/null || true
	@find . -name "*.pyc" -type f -delete 2>/dev/null || true
	@find . -name "*.pyo" -type f -delete 2>/dev/null || true
	@find . -name "*.pyd" -type f -delete 2>/dev/null || true
	@echo "✅ Cache directories cleaned!"