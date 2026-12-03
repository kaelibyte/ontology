# Extraction specification

Goal: a standalone ontology service (shape A) with backend, CLI and UI, carrying over
the schema, migrations and API shapes so existing data and the pinned verifier
protocol keep working.

## Boundary work still required

1. Host adapter: replace direct `open_notebook.*` core imports with a small host
   interface (repository, source/notebook records, encryption, runtime capabilities).
   The feature currently depends on `database.repository`, `exceptions`,
   `utils.encryption` and `utils.runtime_capabilities`, plus the source and notebook
   models and the API wiring.
2. Claims in the import contract: `normalize_claims` must be an explicit import
   option, set by the command and exposed by the API, or no corpus can reach review.
3. Management surface: create corpus, import collections, review queue with a real
   operator session, publish with a diff against the active snapshot, and history.
4. Verification: keep the pinned Open Ontologies v2.1.0 protocol, per-architecture
   digests, and the preflight that gates publication.
5. Packaging: CI (backend lint/typecheck/tests, frontend lint/tests/build, deployment
   config validation), container image with an opt-in marker layer, and a release
   process that publishes the version mirror.

## Acceptance for the first milestone

- The service starts against a fresh SurrealDB and applies migrations from zero.
- An import of a collection folder produces a staged snapshot with claims.
- Review, publication and history work over HTTP with operator credentials.
- The UI can create a corpus, import, review, publish and read the graph.
- Existing open-notebook ontology data can be pointed at without schema migration.
