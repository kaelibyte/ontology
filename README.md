# ontology

Standalone home for the RACN engineering-ontology feature: a corpus of engineering
standards, imported with page-aware extraction, reviewed by an accountable operator,
and published as an immutable snapshot that Search, Ask and the graph read from.

This repository is an extraction in progress. It currently carries the feature as it
exists inside Open Notebook (backend, worker commands, API routes, migrations, UI,
CLI scripts, tests, docs and deployment files) so that the behaviour, schema and API
surface are preserved exactly while the standalone boundary is built.

## Provenance and licence

Derived from [open-notebook](https://github.com/lfnovo/open-notebook), MIT licensed,
Copyright (c) 2024 Luis Novo. The MIT notice is retained in `LICENSE`. Ontology
modules, migrations 29–34, the API router, worker commands, UI components, scripts,
tests and the deployed configuration come from that project and from work reviewed in
`kaelibyte/open-notebook` (issues #16–#40).

## Status

- Carried over and working: schema and migrations, import with page-aware extraction,
  staging, semantic review, atomic publication, applicability evaluation, scoped
  retrieval, the Requirements workspace, the evidence viewer and the graph tab.
- Not yet done: the standalone host boundary (the feature still imports the host's
  `open_notebook.*` core modules), corpus and import management UI, operator session
  handling for review/publish in the browser, and `normalize_claims` exposure so an
  imported corpus can actually reach review.
- Not yet done: repository-level CI, release packaging and container publishing.

## Development

The development loop runs natively — a local SurrealDB process, `uv` and `npm`,
with no container in the inner loop:

```bash
cp .env.example .env
uv sync
(cd frontend && npm ci)
make dev
```

That starts the database, the API, the worker and the UI. Prerequisites, the
settings compose used to provide, and the test commands are in
[docs/7-DEVELOPMENT/local-development.md](docs/7-DEVELOPMENT/local-development.md). Docker is used only for
release verification (`make release-test`) and the protected deployment
(`deploy/ontology/README.md`).

## Layout

- `open_notebook/ontology/` — the feature: importer, extraction, claims, editions,
  applicability, review, publication, retrieval, export, verifier, graph.
- `open_notebook/database/migrations/` — the schema, carried over unchanged.
- `api/routers/ontology.py` — the HTTP surface.
- `commands/ontology_commands.py` — the background import command.
- `frontend/` — the UI, including the Requirements workspace, viewer and graph.
- `scripts/ontology/` — operator tooling (backup, recovery, archive, probes).
- `deploy/ontology/` — deployment profiles and the pinned verifier lock.
- `tests/ontology/` — the feature's test suite (runs against a local SurrealDB).
- `docs/7-DEVELOPMENT/local-development.md` — the native development guide.
- `docs/5-CONFIGURATION/ontology.md` — the operator guide as shipped.
