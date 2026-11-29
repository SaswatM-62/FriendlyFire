# AGENTS.md

Instructions for AI coding agents working in this repo (Claude Code reads this file
through `CLAUDE.md`, which only imports it).

FriendlyFire: trivia built from friends' VALORANT matches. Polyglot microservices that
talk gRPC, run locally with Docker Compose. Every service is built. Without a HenrikDev
key, match-data-service serves saved, anonymized matches of the mock RSO's example players
(`MATCH_SOURCE=fixtures`), so a whole quiz works locally. Planned work is tracked on the
team's project board and marked in the code with `TODO(ff)` comments.

The human-facing guide is `CONTRIBUTING.md`: setup, workflow, per-service coding
guidelines and troubleshooting. Follow it; when you change a rule here, change it there too.

## Repo map

```
proto/friendlyfire/<area>/v1/*.proto   contracts (Buf); buf.gen.yaml at the root
gen/{java,python,go}                   GENERATED from proto/, committed. Never edit.
services/gateway-service               Java/Spring Boot: REST + STOMP (/ws) for the browser
services/account-service               Java/Spring gRPC :9091, Postgres schema `account`
services/room-service                  Java/Spring gRPC :9092, rooms in memory
services/quiz-engine-service           Python grpc.aio :9093
services/scoring-service               Python grpc.aio :9094, Postgres schema `scoring`
services/match-data-service            Go grpc-go :9095, Postgres schema `matchdata`
services/mock-rso-service              Go net/http :8090, stands in for Riot Sign-On
frontend/                              Next.js (App Router, TypeScript) :3000
e2e/                                   Playwright end-to-end tests
infra/local/postgres/init/             creates the database and schemas
infra/aws/                             AWS test (dev) / prod VMs: terraform/, deploy/ (compose, Caddy, deploy.sh)
compose.yaml, Makefile, mise.toml      local dev; mise.toml pins every tool version
```

## Who calls whom

| Service | Depends on |
|---|---|
| frontend | gateway-service (HTTP and WebSocket) |
| gateway-service | account, room, scoring (gRPC) |
| account-service | matchdata, scoring (gRPC), postgres (`account`), mock-rso-service (HTTP) |
| room-service | account, quiz, scoring (gRPC) |
| quiz-engine-service | matchdata (gRPC) |
| scoring-service | postgres (`scoring`) |
| match-data-service | postgres (`matchdata`); later HenrikDev / Riot over HTTPS |
| mock-rso-service | HenrikDev over HTTPS, only at startup to look up test players' PUUIDs |

## Commands

```
make up [s="svc ..."]   start the stack (or some services + their dependencies)
make down | ps | logs s=<svc> | build | clean
make proto              buf lint + buf generate (in Docker)
make test [s=<svc>]     unit tests, inside the dev containers
make test-integration   Testcontainers / WireMock tests (Docker socket mounted)
make e2e                Playwright against a running `make up`
make lint               ruff, mypy, go vet, golangci-lint, ESLint, tsc, buf lint, terraform, version check
make tf-check           terraform fmt + validate for infra/aws (in Docker, no AWS credentials)
make coverage           unit tests + coverage reports
```

## Rules

- **Never edit `gen/` by hand.** After changing a `.proto`, run `make proto` and commit
  the result. Contract changes (`proto/`, `gen/`) need a project manager's approval;
  CI's `buf breaking` only lets a break through when a PM adds the `breaking-change` label.
- **Config comes from environment variables only** (`.env`, copied from `.env.example`;
  on AWS, SSM Parameter Store via `infra/aws/deploy/deploy.sh`). A new variable also goes
  in that service's `environment:` in `infra/aws/deploy/compose.yaml`.
  Never commit secrets or `.env`. The one config file is the mock RSO's real test players
  (`services/mock-rso-service/testplayers.json`, gitignored): never commit those either.
  On AWS it comes from the environment's S3 config bucket, and the Gateway also reads it
  as the invite list (`INVITED_EMAILS_FILE`); both services re-read it when it changes.
- **Inject dependencies through constructors.** No field injection, no globals; wiring
  happens in one place per service (`config/` in Java, `bootstrap.py`, `cmd/<svc>/main.go`).
- **Every change comes with tests**: unit tests by default, integration tests when it
  touches Postgres or an HTTP API. Follow the naming and folders below.
- **Startup and Postgres.** A service waits up to about a minute for Postgres to accept
  connections, and may fail to start after that (Compose starts services only once
  Postgres is healthy, and `restart: unless-stopped` starts a failed one again). Once
  running, it must never crash when Postgres drops: it reports DOWN in the health tree
  and recovers. Services with a schema (account, scoring, matchdata) apply their own migrations at
  startup and touch only their own schema.
- **Keep `/api/health/deep` working.** When a service starts calling something new
  (a service, a database, an external API), add it to that service's dependency health
  check, using the same injected client the feature uses.
- **Follow the Mac and Windows rules:** only multi-arch official images, never
  `platform:` / `--platform`; downloaded binaries pick the arch with `ARG TARGETARCH`;
  `node_modules`, virtualenvs and caches live in Docker volumes, not the repo; LF line
  endings; no file names that differ only by case.
- **Versions live in `mise.toml`.** When you bump a tool, bump the Dockerfiles, `go.mod`
  and `pom.xml` too; `scripts/check-versions.sh` (in `make lint`) catches mismatches.
- **AWS:** `dev` (the test site) deploys from `dev/main`, `prod` later from `prod/main`, by
  running the "Deploy to AWS" workflow by hand (`infra/aws/README.md`). The `prod` stage of
  every Dockerfile is what runs there. Never commit `*.tfvars` or Terraform state.
- Mark planned work with `// TODO(ff): <summary>` (or `#`) followed by `- ` checklist
  lines, and add a card for it on the project board. When you finish the work, delete
  the comment.

## Tests

| Kind | Covers | Needs Docker? | Runs |
|---|---|---|---|
| Unit | one class/function, dependencies replaced by fakes | No | `make test`, every PR |
| Integration | a service against real Postgres or a fake HTTP server (Testcontainers / WireMock / httptest) | Yes | `make test-integration`, every PR |
| End-to-end | the whole stack through the browser (Playwright) | Yes (whole stack) | `make e2e`, nightly and on demand |

Where tests live and how they're named:
- **Java:** `src/test/java`, same package as the class. Unit tests `*Test` (Surefire).
  Integration tests `*IT` (Failsafe, during `./mvnw verify`).
- **Python:** `tests/unit/` and `tests/integration/`. Integration tests carry
  `@pytest.mark.integration` and are skipped by plain `pytest`
  (`addopts = "-m 'not integration'"` in `pyproject.toml`).
- **Go:** `_test.go` next to the code. Integration tests start with `//go:build integration`.
- **Frontend:** `*.test.ts(x)` next to the component. Playwright specs in `e2e/tests/`.
- **Shared fakes:** one place per service: `FakeDependencyCheck` (Java; the Gateway's
  fake services and tokens are in `testsupport/`),
  `tests/fakes.py` (Python), `internal/testutil` (Go). Prefer fakes over mocking
  libraries for our own interfaces.
- **Timing asserts are loose:** assert "under 3 seconds", never "about 1 second".
