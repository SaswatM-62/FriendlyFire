# Contributing to FriendlyFire

This guide takes you from a fresh laptop to a running stack, then explains how we work
and how code is written in each service. Read the [README](README.md) first: it says what
each service does and who calls whom.

1. [Set up your machine](#1-set-up-your-machine)
2. [Run the stack](#2-run-the-stack)
3. [Editor setup (optional)](#3-editor-setup-optional)
4. [How we work](#4-how-we-work)
5. [Coding guidelines](#5-coding-guidelines):
   [every service](#every-service) ·
   [Java](#java-gateway-service-account-service-room-service) ·
   [Python](#python-quiz-engine-service-scoring-service) ·
   [Go](#go-match-data-service-mock-rso-service) ·
   [Frontend](#frontend-nextjs) ·
   [Contracts](#contracts-proto)
6. [Troubleshooting](#6-troubleshooting)

Using an AI coding agent? [AGENTS.md](AGENTS.md) has the same rules in short form. Most
agents read it directly; Claude Code reads it through `CLAUDE.md`.

## 1. Set up your machine

Everything runs in Docker, so you only need **Docker, `make` and `git`**. You don't need
Java, Python, Go or Node installed to run the app or its tests.

### macOS (Apple Silicon or Intel)

1. Install Apple's command line tools (they include `git` and `make`):
   `xcode-select --install`
2. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/) (or
   OrbStack). In Docker Desktop → Settings → Resources, give it **at least 6 GB** of memory.
3. Clone the repo:
   ```bash
   git clone https://github.com/SaswatM-62/FriendlyFire.git
   cd FriendlyFire
   ```

### Windows

Everything happens **inside WSL** (Ubuntu), never in PowerShell or `cmd`.

1. In PowerShell as administrator: `wsl --install -d Ubuntu`, restart, then open
   "Ubuntu" from the Start menu and create your Linux user.
2. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/). In
   Settings → Resources → **WSL integration**, turn it on for Ubuntu.
3. In the Ubuntu terminal: `sudo apt update && sudo apt install -y git make curl`
4. Clone the repo **inside WSL's home folder, never under `/mnt/c`** (files under
   `/mnt/c` are slow in Docker, and hot reload doesn't see your edits there):
   ```bash
   mkdir -p ~/code && cd ~/code
   git clone https://github.com/SaswatM-62/FriendlyFire.git
   cd FriendlyFire
   code .    # opens VS Code connected to WSL
   ```
5. Optional, on an 8 GB laptop: cap WSL's memory in `%UserProfile%\.wslconfig`, then run
   `wsl --shutdown` in PowerShell:
   ```ini
   [wsl2]
   memory=6GB
   ```

### Linux

Install Docker Engine with the Compose plugin, `git` and `make`. Add yourself to the
`docker` group (`sudo usermod -aG docker $USER`), then log out and back in.

### Check your setup

```bash
docker info --format '{{.ServerVersion}}'   # prints a version, not an error
docker compose version
make help                                   # lists the make targets
```

## 2. Run the stack

```bash
cp .env.example .env    # once; .env holds your local settings and is never committed
make up
```

The first `make up` builds every image, and the Java services download their Maven
dependencies, so it takes a few minutes. Later starts take about a minute.

### Is everything working?

1. `make ps`: all 9 containers say `(healthy)`. The Java services are the last ones.
2. Open **http://localhost:3000/status** (use `localhost`, not `127.0.0.1`: the Gateway only
   accepts requests from `FRONTEND_ORIGIN`). The **Status** page should say
   **"15 of 15 checks passing"** and, under Realtime ping, **"Connected · N ms"**.
3. From a terminal:
   ```bash
   curl localhost:8080/api/health                                  # {"status":"UP"}
   curl -s localhost:8080/api/health/deep | python3 -m json.tool   # the whole tree
   ```
4. Or let the smoke test check it: `make e2e`.

If something is red, see [Troubleshooting](#6-troubleshooting).

### Everyday commands

| Command | What it does |
|---|---|
| `make up s="room-service"` | Starts one service plus what it depends on (saves memory) |
| `make logs s=<service>` | Follows one service's logs |
| `make down` | Stops everything; the database is kept |
| `make clean` | Stops everything and deletes the volumes (database, caches): a fresh start |
| `make build` | Rebuilds the images (after changing a Dockerfile, `infra/docker/` or `compose.yaml`) |
| `docker compose exec postgres psql -U postgres -d friendlyfire` | A SQL prompt on the local database |

### What reloads by itself

| You change | What happens |
|---|---|
| Java code or `application.yml` | Recompiles, then the app restarts (a few seconds) |
| Python code | `watchfiles` restarts the server |
| Go code, or the mock RSO's test players | `air` rebuilds and restarts |
| Frontend code | Next.js hot-reloads the page |
| A `.proto` file | Nothing yet: run `make proto`, then the services reload |
| `pom.xml`, `pyproject.toml`, `go.mod`, `package.json` | Nothing: `docker compose restart <service>` (it installs the new dependencies when it starts) |
| `.env` | Nothing: `make up` recreates the containers with the new values |
| A Dockerfile, `infra/docker/*`, `compose.yaml` | Nothing: `make build && make up` |

## 3. Editor setup (optional)

Docker runs everything. Local toolchains only help your editor (autocomplete, go to
definition, running one test from the IDE). We pin them with [mise](https://mise.jdx.dev)
from [`mise.toml`](mise.toml), **only inside this repo**, so your editor uses the same
versions as Docker and CI, and your other projects are untouched.

**Install mise**
- macOS: `brew install mise`
- WSL / Linux (no sudo; installs to `~/.local/bin/mise`): `curl https://mise.run | sh`

**Set it up so it never touches your other projects**
1. Back up your shell config: `cp ~/.bashrc ~/.bashrc.bak-$(date +%F)` (macOS: `~/.zshrc`).
2. Keep mise's shims off your `PATH`, so `node`, `python`, ... only change inside this
   repo: `mise settings set activate_shims false`. This only writes a `[settings]` entry
   to `~/.config/mise/config.toml`.
3. Add **one** line at the very end of `~/.bashrc`, after any nvm, pyenv, SDKMAN or conda
   lines:
   ```bash
   eval "$(~/.local/bin/mise activate bash)"   # macOS: eval "$(mise activate zsh)" in ~/.zshrc
   ```
4. Open a new terminal. In the repo: `mise trust && mise install`.
5. Check: inside the repo `java -version` says 21; outside it, everything is as before.
   `mise doctor` should report no problems.

**Rules:** never run `mise use -g` / `--global`; tools only come from the repo's
`mise.toml`; only `mise trust` this repo; leave `idiomatic_version_file_enable_tools` empty
(the default) so mise ignores `.nvmrc` / `.python-version` files in other projects.
Maven comes from each Java service's `./mvnw`, not from mise.

**Undo:** `mise implode --config`, then delete the `mise activate` line from your shell
config (or restore the backup).

**Per language, once**

| Language | Do this |
|---|---|
| Java | Open the repo in VS Code with the Java extension pack; it imports each `services/*/pom.xml` (including the generated code in `gen/java`). |
| Python | `cd services/<service> && uv sync`, then pick `.venv` as the interpreter. |
| Go | Open the repo root: `go.work` covers `gen/go` and both Go services. |
| Frontend | `cd frontend && npm ci` |

Running tests locally (`./mvnw test`, `uv run pytest`, `go test ./...`, `npm test`) is
fine, even while `make up` runs. A Java service shares `target/` with its container, but
the app only restarts after the container's own compile. `make test s=<service>` is the
reference: same versions, nothing to install.

VS Code suggests the recommended extensions from
[`.vscode/extensions.json`](.vscode/extensions.json) when you open the repo.

## 4. How we work

### Finding work

The **project board** is the backlog: take a card, move it along as you work, and link
your pull request to it.

Most cards point to a `TODO(ff)` comment in the code. The comment marks where the work
goes and lists what to build, which errors to return and which injected dependencies to
use. Search for them with `grep -rn "TODO(ff)" services frontend`. When you finish the
work, delete the comment in the same pull request.

### Branches, commits and pull requests

- Branch from `main`: `feat/room-join`, `fix/scoring-ranks`, `chore/bump-node`.
- `dev/main` is the test site's branch and `prod/main` (later) production's: merging into
  them doesn't deploy by itself. See [Deploying to AWS](#deploying-to-aws).
- Commit messages: `type(scope): summary`, with type `feat`, `fix`, `test`, `docs`,
  `refactor` or `chore`, and the service (or `repo`) as scope. Example:
  `feat(room-service): join a room by code`.
- Open a pull request to `main`. The **`ci-ok`** check must be green.
- Changes to `proto/` or `gen/` need a project manager's review (see `.github/CODEOWNERS`).
- For a risky change, add the **`run-e2e`** label to also run the end-to-end test.

**Before you push**

```bash
make lint
make test s=<your-service>
make test-integration s=<your-service>   # if you touched Postgres or an HTTP API
```

### Common changes, step by step

**Change a contract.** Edit `proto/friendlyfire/<area>/v1/*.proto`, run `make proto`, and
commit `proto/` and `gen/` together. See [Contracts](#contracts-proto) for the rules.

**Add a library.** Pin the exact version and commit the lockfile.

| Service | Command (from the repo root) |
|---|---|
| Java | Add it to the service's `pom.xml` (leave out `<version>` when Spring Boot manages it), then `docker compose restart <service>` |
| Python | `docker compose run --rm --no-deps <service> uv add <package>==<version>` (`--dev` for test and lint tools); commit `pyproject.toml` and `uv.lock` |
| Go | `docker compose run --rm --no-deps <service> sh -c 'go get <module>@<version> && go mod tidy'`; commit `go.mod` and `go.sum` |
| Frontend | `docker compose run --rm --no-deps frontend npm install --save-exact <package>@<version>`, then `docker compose restart frontend` |

With mise you can run the same commands (`uv add`, `go get`, `npm install`) in the
service folder instead.

**Add a database migration.** Each service with a schema owns its migrations and applies
them at startup: see the Postgres notes in the Java, Python and Go sections below. Never
edit a migration that is already merged: add a new one.

**Add an environment variable.** Add it to `.env.example` (leave secrets empty: real
values never go in the repo), read it in the service's config (`application.yml`,
`settings.py` or `internal/config`) and nowhere else, and tell the team to update their
`.env`. For the AWS environments, also add it to that service's `environment:` in
`infra/aws/deploy/compose.yaml`; a value that differs per environment, or a secret, goes in
SSM Parameter Store (`infra/aws/README.md`, step 4) before the next deploy.

**Call a new service, database or API.** Inject the client through the constructor, and
add it to the service's dependency health check (`config/HealthConfig.java`,
`bootstrap.py` or `cmd/<service>/main.go`). It then shows up on the status page.

**Bump a tool version.** Change `mise.toml`, then run `./scripts/check-versions.sh`: it
lists the Dockerfiles, `go.mod` and `pom.xml` files that still need the same change.

### Deploying to AWS

The test site (`dev`) runs on one small EC2 VM with Docker Compose; production (`prod`)
will be a second one later. Everything is in `infra/aws/`: Terraform for the
infrastructure, and `deploy/` for what runs on the VM. `infra/aws/README.md` is the runbook
(first-time setup, settings and secrets, logs, rollback, backups).

- Deploy: `gh workflow run deploy-aws.yml --ref dev/main -f environment=dev`. The workflow
  lives on `dev/main`, not `main`, so the Actions page has no Run button for it. It builds
  the `prod` stage of every Dockerfile for arm64, pushes it to ECR and restarts the VM's
  stack. Rooms in progress end, so deploy when nobody is playing.
- Testers: upload `testplayers.json` to the environment's S3 config bucket. A Lambda
  copies it to the VM, and the Gateway (invite list) and mock RSO pick it up within
  seconds, without a deploy (`infra/aws/README.md`, step 5).
- The `prod` Dockerfile stages are what runs there: keep them building
  (`docker build --target prod -f <Dockerfile> .`) when you change a Dockerfile.
- `make lint` runs `make tf-check` (Terraform fmt and validate, in Docker, no AWS
  credentials). Never commit `*.tfvars` or Terraform state; `.terraform.lock.hcl` is
  committed.

## 5. Coding guidelines

### Every service

- **Config comes from environment variables only.** No hard-coded hosts, ports or
  secrets, and never commit `.env`. The one config file is the mock RSO's real test players
  (`services/mock-rso-service/testplayers.json`, gitignored): never commit those either.
  On AWS it comes from the environment's S3 config bucket, and the Gateway also reads it
  as the invite list (`INVITED_EMAILS_FILE`); both services re-read it when it changes.
- **Inject dependencies through constructors.** Objects are wired in one place per
  service: `config/` in Java, `bootstrap.py` in Python, `cmd/<service>/main.go` in Go.
  No globals, no field injection.
- **The browser only talks to the Gateway.** Services talk to each other over gRPC, using
  the contracts in `proto/`.
- **The `user_id` always comes from the Gateway** (the signed-in user), never from a
  request body sent by the browser.
- **Keep private data private:** never send a PUUID or a Riot token to the browser, and
  never log tokens, API keys or passwords.
- **Return the gRPC status codes the `.proto` comments name** (`NOT_FOUND`,
  `INVALID_ARGUMENT`, ...). The Gateway turns them into HTTP status codes.
- **Startup and Postgres:** a service waits up to about a minute for Postgres to accept
  connections (Flyway `connect-retries`, a small retry loop in Python and Go), and may fail
  to start after that (`restart: unless-stopped` in `compose.yaml` then starts it again,
  except under the dev watchers, see Troubleshooting). Only "can't reach it" errors are retried; a wrong password fails at
  once. Once running, it must never crash when Postgres drops: it reports DOWN in the
  health tree and recovers. Don't add settings that let a service start without a database
  (such as Hikari's `initialization-fail-timeout: -1`, `open(wait=False)` or a lazy pgx pool).
- **Every change comes with tests:** unit tests by default, integration tests when the
  change touches Postgres or an HTTP API.
- **Use fakes for our own interfaces** (`FakeDependencyCheck`, `tests/fakes.py`,
  `internal/testutil`). Use a mocking library only for third-party types.
- **Keep timing asserts loose:** "under 3 seconds", never "about 1 second". CI runners
  are slow.
- **Never edit `gen/` by hand.**
- **Mark planned work** in the code like this, and create a card for it on the board:
  ```java
  // TODO(ff): one-line summary
  //   - what it must do
  //   - errors to return, with their gRPC status codes
  //   - which injected dependencies it uses
  ```
- LF line endings (Git handles this), and no file names that differ only by case.

### Java: gateway-service, account-service, room-service

```
services/account-service/src/main/java/com/friendlyfire/account/
├── AccountServiceApplication.java
├── config/      wiring: GrpcClientsConfig (gRPC clients), HealthConfig, ...
├── grpc/        the gRPC service (AccountGrpcService)
├── health/      dependency health checks
├── user/, riotlink/, rso/, datastatus/   features
└── matchdata/, scoring/   clients for the services Account calls (interfaces, so tests use fakes)
```
The Gateway has `web/` (REST under `/api`) and `realtime/` (STOMP) instead of `grpc/`.

- Spring Boot 4.1 with Spring gRPC. Configuration classes are
  `@Configuration(proxyBeanMethods = false)`; beans are injected through constructors.
- **gRPC clients** are created in `config/GrpcClientsConfig.java`: one channel per service
  (its address comes from the `*_GRPC_ADDR` env var), shared by that service's feature stub
  and health stub. Inject the stub type you need, e.g. `MatchDataServiceBlockingStub`.
- **A gRPC service** extends the generated `...ImplBase` and reports errors with
  `responseObserver.onError(Status.NOT_FOUND.withDescription("...").asRuntimeException())`.
  Generated classes live in `com.friendlyfire.proto.friendlyfire.<area>.v1`.
- **Gateway REST:** controllers in `web/`, under `/api/...`. Map gRPC errors to HTTP:
  `NOT_FOUND` → 404, `INVALID_ARGUMENT` → 400, `PERMISSION_DENIED` → 403,
  `ALREADY_EXISTS` / `FAILED_PRECONDITION` / `RESOURCE_EXHAUSTED` → 409, `UNAVAILABLE` → 503.
- **Gateway STOMP:** `@MessageMapping` methods in `realtime/`. Browsers send to
  `/app/...`; room updates go to `/topic/room/{code}`; messages for one player go to
  `/user/queue/...`.
- **The signed-in player in the Gateway:** a REST controller declares a `SignedInUser`
  parameter (filled in from the checked Auth0 token, cached for a few minutes); a STOMP
  handler takes the session's `Principal`, whose name is the `user_id`. When the frontend
  reacts to an error by code (`ROOM_FULL`...), rename the gRPC error with
  `GrpcErrors.renaming(...)`; the codes are listed in `web/ErrorCodes.java`.
- **Postgres** (account-service only, so far): Spring JDBC (`JdbcClient`) on the `account`
  schema. Flyway creates and updates the tables when the service starts.
  **To add a migration:** create `src/main/resources/db/migration/V<n>__<what>.sql`
  (next number after the highest one, two underscores, e.g. `V2__create_users.sql`) with
  plain SQL, then `docker compose restart account-service`: the dev watcher only reloads
  `.java`, `.yml` and `.properties` files, not `.sql`, so saving is not enough. The history
  table is `account.flyway_schema_history`. Tests that load the whole app without a database set
  `spring.flyway.enabled=false`; `FlywayMigrationIT` covers the migrations on a real
  Postgres.
- **Time:** room-service and account-service inject a `java.time.Clock`; never call
  `Instant.now()` directly in game logic.
- **Account's rules:**
  - **Linking a Riot account** (ADR-007): `StartRiotLink` keeps a one-time `state` for 10
    minutes (`LinkStateStore`, in memory) and returns the mock RSO's page at
    `MOCK_RSO_BROWSER_URL`; Account itself calls the mock at `MOCK_RSO_URL`.
    `CompleteRiotLink` checks and uses up the state, swaps the code for the player's Riot
    account, saves the link and starts a sync. The PUUID never leaves Account and Match
    Data.
  - **Data status** (ADR-010): `GetDataStatus` turns Match Data's raw sync status into
    SYNCED (under 24 hours old), SYNCING, NOT_SYNCED, NOT_LINKED or FAILED. `EnsureUser`
    starts a sync when a linked player's data isn't SYNCED.
  - **When Match Data or Scoring can't be reached:** sign-in and linking still work (a
    sync that can't start is logged, and the next sign-in tries again). Anything that
    deletes data (unlinking, deleting an account, swapping Riot accounts) answers
    UNAVAILABLE and changes nothing, so no personal data is left behind; the other services
    always go first, then Account's own rows.
  - **The mock RSO's email check:** `StartRiotLink` adds the account's email to the mock's
    URL (`login_hint`), and the mock only accepts a Riot ID for the email it's assigned to.
    The real Riot Sign-On client will never send it.
- **Room's rules** (room-service):
  - `RoomManager` does every action from the contract; `QuizRunner` runs a quiz from Start
    to the final standings. Each `Room` is changed only while holding its lock
    (`synchronized (room)`), and every event is published under the same lock, so streams
    see events in order. Calls to Account, the quiz engine and Scoring happen outside the
    lock.
  - Timers go through the injected `Scheduler` and `Clock` (`RoomTimings` has every
    length): 8 s minimum and 60 s maximum to prepare, a 3 s countdown before every
    question, a 10 s reveal, a 15 s vote, pauses of up to 60 s (180 s per quiz). Each phase
    change bumps the room's `generation`, so a timer set for an earlier phase does nothing.
  - Scoring owns the points: Room registers the quiz (`StartQuiz`, or the start fails),
    records every round (`RecordRound`, retried once; if Scoring stays down, Room scores
    that round itself with the same formula) and finalizes it in the background.
  - Rooms live in memory (`InMemoryRoomRepository`): a restart ends them. A user is in one
    room at a time. Scheduled jobs (`RoomJobs`) refresh lobby players' data status every
    5 s and close rooms everyone left 5 minutes ago, or where nothing happened for 2 hours.
  - Tests: `testsupport/RoomFixture` wires everything with fakes and a manual clock;
    `fixture.advance(...)` runs the timers, so a whole quiz takes milliseconds.
- 4-space indents. No Java formatter or linter is set up yet, so follow the surrounding code.

**Tests**
- In `src/test/java`, same package as the class. `*Test` = unit test (`make test`),
  `*IT` = integration test (`make test-integration`).
- JUnit 5 and AssertJ. MockMvc (`@WebMvcTest`) for REST, `WebSocketStompClient` for STOMP.
- **Account tests:** `testsupport/FakesConfig` swaps the clock, Riot Sign-On, Match Data and
  Scoring for fakes in a Spring test; `AccountGrpcServiceIT` uses it with a real Postgres.
- **Gateway tests** extend `testsupport/GatewayTestBase`: the whole Gateway with
  account-, room- and scoring-service as in-process fakes (`FakeServices`) and Auth0 as
  `FakeTokens` (`FakeTokens.token("maya")` signs in as `user-maya`). `StompTestClient` is a
  browser's WebSocket. These tests share one Spring context, so use `TestNames` for fresh
  players and room codes.
- To call the service over gRPC: `@SpringBootTest` + `@AutoConfigureTestGrpcTransport`,
  then `GrpcChannelFactory.createChannel("any")` reaches it in-process. Careful: this also
  routes the service's own clients back to itself, so don't call `CheckDependencies`
  that way. Integration tests use a real server on a random port instead
  (`spring.grpc.server.port=0`, see `PostgresHealthIT`).
- Postgres: Testcontainers with `@ServiceConnection` and the same image as `compose.yaml`
  (`postgres:16.15-alpine`). HTTP APIs: WireMock (`@EnableWireMock`).
- Waiting for something async: Awaitility. Controlling time: replace the `Clock` bean
  with `@TestBean` (see `ClockConfigTest`).
- Run: `make test s=room-service`, or with mise `./mvnw test` / `./mvnw verify` in the
  service folder.

### Python: quiz-engine-service, scoring-service

```
services/scoring-service/
├── src/scoring/
│   ├── __main__.py           python -m scoring
│   ├── settings.py           every env var (pydantic-settings)
│   ├── bootstrap.py          build_server(settings, overrides): the only wiring place
│   ├── servicer.py           the gRPC service
│   └── dependency_health.py
└── tests/
    ├── fakes.py
    ├── unit/
    └── integration/
```

- Python 3.12, **async all the way** (`grpc.aio`). Never block the event loop: no
  `time.sleep`, no synchronous network or database calls.
- Errors: `await context.abort(grpc.StatusCode.NOT_FOUND, "message")`.
- A class gets its dependencies through `__init__`. `bootstrap.py` builds them, and its
  `Overrides` let tests swap them for fakes.
- **Types:** `mypy --strict` on `src/`, so annotate everything. **Style:** `ruff check`
  and `ruff format` (line length 100); `uv run ruff format` fixes formatting for you.
- quiz-engine-service: the same seed and data must give the same questions. Use
  `random.Random(seed)`, never the module-level `random` functions.
  **To add a question:** add one `QuestionTemplate` to `src/quiz_engine/templates.py`,
  using the stat keys in `docs/stats-catalogue.md`. The module's docstring explains the
  rules (`max_in_match`, `count`, `average`, `pooled_ratio`, `pair`), windows,
  agent/map parameters and placeholders. The generator rejects a template it can't
  evaluate or render as soon as it loads, and rates each question's difficulty itself.
  Set `blunder=True` when the answer is the player with the bad stat (most deaths,
  lowest ADR): a quiz keeps each player's answers at most half blunders, and spreads
  the answers evenly over the players. The explanation is shown for the answer and
  then for the runner-up ("Next closest: Bob, 20 kills."), so word it to suit anyone.
- scoring-service: Postgres through the injected psycopg `AsyncConnectionPool`, on the
  `scoring` schema, behind the `Quizzes` protocol (`QuizRepository`; `tests/fakes.py` has
  an in-memory `FakeQuizzes` for servicer tests). A quiz's players are numbered by seat,
  so their answers stay linked after `AnonymizePlayer` clears the user ID. `RecordRound`
  replaces a round sent again; `FinalizeQuiz` keeps the first call's result; history pages
  are keyed on (finished_at, quiz_id). Alembic creates and updates the tables, running
  `scoring.migrate.upgrade_to_head` before the gRPC server starts.
  **To add a migration:** copy `src/scoring/migrations/versions/0001_init.py` to
  `000N_<what>.py`, set `revision` to the new id and `down_revision` to the previous one,
  and write the SQL with `op.execute("...")` in `upgrade()` and `downgrade()`. Raw SQL
  only: there are no models and no autogenerate (SQLAlchemy is just Alembic's
  connection layer). The history table is `scoring.alembic_version`. Restart the service
  to apply it.
- Dependencies: uv, exact versions, commit `uv.lock`. `grpcio*` and `protobuf` must match
  the Buf plugins in `buf.gen.yaml`.

**Tests**
- Unit tests in `tests/unit/test_*.py`. Async tests need no decorator
  (`asyncio_mode = "auto"`), and every test times out after 60 seconds.
- Integration tests in `tests/integration/` with `pytestmark = pytest.mark.integration`;
  plain `pytest` skips them. Postgres: `testcontainers.community.postgres`.
- To test over gRPC, start the real server on a free port:
  `build_server(Settings(grpc_port=0), Overrides(...))` (see `tests/unit/test_health.py`).
- Logic with many possible inputs gets Hypothesis property tests (see the example in
  `tests/unit/test_question_generator.py`).
- Run: `make test s=scoring-service` and `make lint`, or with mise `uv run pytest`,
  `uv run pytest -m integration`, `uv run mypy src`.

### Go: match-data-service, mock-rso-service

```
services/match-data-service/
├── cmd/match-data-service/main.go   reads config, wires everything, stops on SIGTERM
└── internal/
    ├── config/  grpcserver/  health/  matchdata/ (the gRPC service)
    ├── source/    HenrikDev, or the saved fixtures (MATCH_SOURCE)
    ├── henrik/    the HenrikDev v4 match format
    ├── stats/     a match → one record per linked player (docs/stats-catalogue.md)
    ├── lookup/    agent and weapon tables (go run ./cmd/refresh-lookups each patch)
    ├── store/  sync/  ratelimit/
    └── testutil/                    clock and health fakes; testutil/fakes: store, sync, source
```

- The standard library first: `log/slog`, `net/http`, `context`.
- `context.Context` is the first parameter of anything that does I/O; respect its
  deadline and cancellation.
- Errors: wrap with `fmt.Errorf("loading matches: %w", err)`. gRPC handlers return
  `status.Error(codes.NotFound, "...")`.
- Logging: `slog` with key/value pairs. Never log API keys or tokens.
- Constructors take their dependencies (`NewPostgresCheck(pool)`); keep interfaces small
  and declare them where they're used (like `health.Pinger`).
- Background goroutines (the sync worker) take a context and stop on shutdown. Tests
  check for leaked goroutines with goleak.
- Postgres: the `pgxpool.Pool` from `main.go`, on the `matchdata` schema. Once running,
  the pool reconnects by itself after an outage.
  match-data-service applies its migrations (golang-migrate) in `main.go` before it
  creates the pool.
  **To add a migration:** create `internal/migrations/sql/00000N_<what>.up.sql` and a
  matching `.down.sql` (next number, plain SQL). The files are embedded in the binary
  (`go:embed`), so restart the service (`docker compose restart match-data-service`) to
  rebuild and apply it. The history table is `matchdata.schema_migrations`.
- **How a sync works:** Account calls `SyncPlayer` at sign-in and after a link. The worker
  runs one sync at a time (the rate limit is shared), fetches the player's Competitive and
  Unrated matches from the last 30 days, turns each into records with `stats.Records`, and
  replaces everything stored for the player in one transaction (a failed sync keeps the
  old data and records a safe message). Only linked players are stored; comparisons with the
  whole scoreboard are worked out during the sync. A sync also refreshes friends' pair keys
  (`assists_for:<user_id>`...) on matches they share; deleting a player removes them.
  `GetSyncStatus` adds the queue position and an estimate from the rate limiter.
- **Where matches come from (`MATCH_SOURCE`):** `henrikdev`, or `fixtures`: 20 real
  matches, anonymized, whose 5-stack is the mock RSO's example players (Sam, Alex, Kim,
  Jordan, Riley), moved in time so they're always recent. Unset means HenrikDev when
  `HENRIKDEV_API_KEY` is set, fixtures otherwise, so linking a test player syncs in a moment
  without a key. The e2e tests use fixtures.
- **A new stat** is a key in `docs/stats-catalogue.md` and a line in `internal/stats`
  (tests in `stats_test.go`, including the consistency checks on the fixtures); quiz
  templates can use it after the next sync. No contract change.
- HenrikDev: tests never call the real API: they serve the fixtures in
  `internal/source/fixtures/henrikdev/` with `httptest`. Never commit a raw HenrikDev
  response (real players' names and IDs): anonymize it first (see that folder's README).
  The health tree's `henrikdev` node reports the last real request instead of calling the
  API, so health checks never use up the limit. Stay under 30
  requests per minute with the one shared `ratelimit.Limiter`: call `Wait(ctx)` before
  every request, and on a 429 call `PauseFor(d)` (`ratelimit.RetryAfter` reads the
  `Retry-After` header). `Estimate(n)` says how long n requests will take. Give tests a
  `testutil.FakeClock` so they never sleep.
- mock-rso-service: a fake Riot Sign-On at http://localhost:8090. Codes and tokens live in
  memory, so a restart only means linking again.
  **Test players:** by default, the made-up players in `testplayers.example.json`. For real
  ones, save the list from the team password manager as
  `services/mock-rso-service/testplayers.json` (same format, gitignored: never commit it);
  the service picks it up by itself. `MOCK_RSO_PLAYERS_FILE` points at any other file.
  Each player has an `email`: the FriendlyFire account allowed to link them. The sign-in
  page asks for a Riot ID (e.g. `Sam#NA1`, not case-sensitive) and refuses one that isn't in
  the list or belongs to another email. A player without an email can't be linked (the
  service logs how many there are). The page says it's a mock; in production Riot's own
  sign-in and consent screen opens instead.
  **PUUIDs are looked up for you:** leave out a player's `puuid` (and `region`) and, when
  `HENRIKDEV_API_KEY` is set, the mock looks them up from `gameName` and `tagLine`
  through HenrikDev at startup (`internal/lookup`), so a real tester only needs their
  Riot ID and email. A `puuid` in the file always wins and is never looked up. A player
  whose lookup fails (no key, a typo in the Riot ID, HenrikDev down) is left out and the
  log says who and why; the rest still load. A PUUID that's wrong (say `"1"`) still loads,
  but Match Data's sync fails with HTTP 400, so leave it out rather than guessing.
  **Playing a quiz on the fixtures:** the example players' `@example.com` emails can't sign
  in, so copy `testplayers.example.json` to `testplayers.json` and put each tester's sign-in
  email on one of the five players (keep the PUUIDs: they're who the fixture matches
  belong to). Each tester links "their" player, the sync takes a moment, and the room can
  start.
  **Callback URLs:** `/authorize` only sends the browser back to the exact URLs in
  `MOCK_RSO_REDIRECT_URIS`; anything else gets a 400.
  **Try it with curl:**
  ```bash
  CALLBACK=http://localhost:3000/link/riot/callback
  # The page a browser would show (login_hint is the FriendlyFire account's email)
  curl "http://localhost:8090/authorize?response_type=code&redirect_uri=$CALLBACK&state=abc&login_hint=sam@example.com"
  # Sign in as a test player: the Location header has the code. deny=1 instead refuses.
  curl -i http://localhost:8090/authorize -d "redirect_uri=$CALLBACK" -d state=abc \
    -d login_hint=sam@example.com --data-urlencode "riot_id=Sam#NA1"
  # Swap the code for a token (a code works once)
  curl http://localhost:8090/token -d grant_type=authorization_code -d "redirect_uri=$CALLBACK" \
    -d code=PASTE_THE_CODE
  # Who is it? /userinfo answers too.
  curl http://localhost:8090/riot/account/v1/accounts/me -H "Authorization: Bearer PASTE_THE_TOKEN"
  ```
- `gofmt`, `go vet` and `golangci-lint` must be clean. Check every error, even in tests:
  `defer func() { _ = resp.Body.Close() }()`.

**Tests**
- `_test.go` files next to the code. testify: `require` stops the test on failure,
  `assert` doesn't.
- gRPC: an in-memory `bufconn` server (see `internal/grpcserver/grpcserver_test.go`).
- Integration tests start with `//go:build integration` (Testcontainers' Postgres module).
- Run: `make test s=match-data-service`, or with mise `go test -race ./...`,
  `go test -race -tags integration ./...` and `golangci-lint run`.
- Dependencies: `go get <module>@<version>` and `go mod tidy` in the service folder. The
  `go` line in `go.mod` matches `mise.toml`.

### Frontend: Next.js

```
frontend/src/
├── app/          routes (App Router): (site)/ pages with the top bar, (bare)/login,
│                 room/[roomCode], plus icons, manifest and the link-preview image
├── components/   React components by area (home, profile, room, history, chrome, ui),
│                 each tested in a *.test.tsx next to it
├── lib/          config.ts (NEXT_PUBLIC_* values), api.ts (the Gateway client),
│                 api-types.ts (every REST and STOMP body), useRoomSocket.ts, helpers
├── mocks/        the fake backend: MSW handlers for every endpoint and a scripted room
├── styles/       the design: tokens.css, design.css (every board's classes), app.css
└── test/         Vitest setup and render helpers (renderWithApp, renderRoom)
```

- TypeScript in strict mode; avoid `any`. Every Gateway body is typed in `lib/api-types.ts`
  (the STOMP ones are also described in `docs/realtime-messages.md`, FF-005).
- Server components by default. Add `"use client"` only for state, effects or browser APIs.
  A server component can't pass a function (like a render prop) to a client one.
- The frontend only talks to the Gateway: REST through `useApi()` (`lib/api.ts`, which adds
  the access token and shows errors as toasts unless the call is `quiet`), realtime through
  `useRoomSocket` (`@stomp/stompjs`). Pages never decide what the server decides: who is
  host, whether time is up, who was right.
- `NEXT_PUBLIC_*` values are read only in `src/lib/config.ts`.
- Style with the design's classes (`src/styles/design.css`, copied from the "Calmer revamp"
  boards: `card`, `btn`, `tag`, `tile`, `room`...) and Tailwind utilities for small layout
  fixes. The design CSS sits in Tailwind's components layer, so a utility can override it;
  a design class that's also a Tailwind utility name loses, which is why the boards' `ring`
  and `block` are `cring` and `pblock` here. Colours come from the tokens
  (`var(--mint-text)`, `text-muted`), never hex values. Every screen works at 375 px and
  with `prefers-reduced-motion`.
- The React lint rules don't allow calling `setState` directly in an effect or calling
  `Date.now()` while rendering. Set state in callbacks (a promise's `.then`, an event
  handler, a subscription), and read the time with `useNow()`.
- `cacheComponents` is on: when a component reads request data (route params, search
  params, `usePathname`), wrap it in `<Suspense>`.
- Sign-in uses the Auth0 Next.js SDK (`src/proxy.ts`, `src/lib/auth0.ts`) with the
  `AUTH0_*` settings in `.env`. Without them every page still renders, signed out. The
  Gateway also needs the tenant's post-login Action from `infra/auth0/post-login-action.js`
  (it adds the email, verified flag, name and roles to access tokens); without it every
  player gets "verify your email". The project managers are admins through their
  `app_metadata` (`{"roles": ["admin"]}`, set in the Auth0 dashboard): the free plan has no
  role management.

**The fake backend (FF-513).** With `NEXT_PUBLIC_FAKE_BACKEND=true` in `.env` (then
`docker compose up -d --no-deps frontend`), the frontend answers every Gateway call itself
and replaces the WebSocket with a scripted room: players join, a sync finishes, then the
countdown, questions, reveals, a disconnect and vote, and the podium. A **Fake backend**
button (bottom right) signs you in or out, links or unlinks Riot, changes the sync status,
and jumps the room to any screen. `K7QM2X` is a room you join as a guest; `PACKED` is full,
`BUSY22` has started, any other code is "Room not found". It only works in `next dev`:
`npm run check:no-fake-backend` (in CI) fails if a production build contains it.

**Tests**
- Vitest and React Testing Library. Query the page like a user would (`getByRole`,
  `getByText`), interact with `user-event`, and assert with jest-dom matchers.
- Fake the Gateway with MSW inside the test:
  `server.use(http.get(url, () => HttpResponse.json(...)))`, or render with
  `renderWithApp(<Page />)`, which uses the fake backend's handlers. Room screens render
  with `renderRoom(<Lobby />, snapshot)`. A request without a handler fails the test.
- `next/navigation` is mocked in `src/test/setup.ts`; assert on `router` from
  `@/test/navigation`.
- End-to-end: Playwright specs in `e2e/tests/`, run with `make e2e` while `make up` runs.
- Run: `make test s=frontend` and `make lint`, or with mise in `frontend/`: `npm test`,
  `npm run test:watch`, `npm run lint`, `npm run typecheck`.

### Contracts (`proto/`)

- One package per area and version: `friendlyfire.<area>.v1`. `buf lint` uses the
  STANDARD rules.
- The comments are the spec: say what each RPC does and which errors it returns. They
  become the `TODO(ff)` checklists.
- Never change, reuse or remove field numbers, fields or RPCs in `v1`; add new ones
  instead (CI runs `buf breaking`). Until the first release, a project manager can
  approve a deliberate break by adding the `breaking-change` label to the pull request,
  which skips `buf breaking`; reserve a removed field's number and name. After the first
  release, a breaking change means a new `v2` package.
- Run `make proto` and commit `proto/` and `gen/` together; a project manager approves.

## 6. Troubleshooting

Start here:

```bash
make ps                   # which container isn't healthy?
make logs s=<service>     # why?
```

Then the status page (http://localhost:3000/status) shows which connection fails, and why.

| Problem | Fix |
|---|---|
| `docker: command not found` or "Cannot connect to the Docker daemon" (WSL) | Start Docker Desktop, turn on WSL integration for Ubuntu (Settings → Resources), and open a new terminal. |
| `make: command not found` | macOS: `xcode-select --install`. WSL: `sudo apt install make`. |
| `make up` stops with "dependency failed to start: container ... is unhealthy" | `make logs s=<that service>`. On the very first start, a Java service can be slow while it downloads dependencies: run `make up` again. |
| "port is already allocated" | Another program uses that port. For Postgres, set `POSTGRES_HOST_PORT=5433` in `.env`. For 3000, 8080, 8090 or 9091–9095, find it with `lsof -i :3000` (macOS) or `ss -ltnp \| grep 3000` (Linux/WSL), often an old stack from another clone (`docker ps`). |
| Status page says "Can't reach the Gateway" or Realtime ping says "Disconnected" | gateway-service isn't healthy (`make logs s=gateway-service`), or you opened `127.0.0.1:3000` instead of `localhost:3000`. |
| A node is DOWN with "connection refused" or "unknown host" | That service (or Postgres) isn't running: `make up`. |
| A node is DOWN with "deadline exceeded" | It answered too slowly, usually because it or something below it is still starting. Wait a few seconds. |
| A service with migrations stays DOWN after Postgres was stopped and started again | Services wait about a minute for Postgres at startup, then exit. In `make up` the hot-reload watcher (`watchfiles`, `air`) can restart the process at any time (Docker Desktop reports file changes in shared folders such as `gen/python`), and a failed start leaves the container running. If Postgres was down for more than a minute at that moment, start Postgres, then `docker compose restart <service>`. |
| A Java service doesn't pick up my change | Look for a compile error in `make logs s=<service>`: the app only restarts after a successful compile. |
| Hot reload does nothing on Windows | The repo is under `/mnt/c`. Clone it inside WSL (`~/code/FriendlyFire`). |
| A new dependency isn't found | `docker compose restart <service>`. |
| I changed a Dockerfile, `infra/docker/` or `compose.yaml` | `make build && make up` |
| Docker is slow, or the laptop runs out of memory | Start only what you need (`make up s="..."`), give Docker Desktop at least 6 GB, and `make down` when you're done. |
| Integration tests: "Could not find a valid Docker environment" | Docker must be running. Run them with `make test-integration`, which gives the container access to Docker. |
| `mvnw: /bin/sh^M: bad interpreter` | The repo was cloned on the Windows side. Clone it again inside WSL. |
| Folders owned by root in the repo (Linux/WSL) | Run things through `make` (it creates mount points as you), and fix the existing ones with `sudo chown -R "$USER": <folder>`. |
| Everything is in a weird state | `make clean && make up` (deletes the local database and caches). |
