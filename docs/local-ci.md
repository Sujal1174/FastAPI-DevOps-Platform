# Local CI checks

The GitHub Actions workflow already runs lint, PostgreSQL migrations, schema consistency checks and pytest with an 85% minimum coverage threshold. The local runner reproduces these steps on Windows without changing the workflow or using the running application's database.

## Run locally

From the repository root with Docker Desktop running:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\ci-local.ps1
```

The runner creates a uniquely named temporary Docker network and PostgreSQL 16 container. It uses Python 3.12, installs the existing development requirements, copies source files from a read-only bind mount to temporary container storage, and runs:

1. Existing flake8 lint command.
2. `alembic upgrade head` against the disposable database.
3. `alembic check` to verify models match migrations.
4. Existing pytest suite with the CI coverage threshold of 85%.

No database ports are published. The application stack and its volumes are not stopped, reset or modified. The temporary test container is removed automatically, and the runner stops the temporary database and removes its network even if tests fail. Docker may retain downloaded images. Package installation requires network access to the Python package source.

**Important:** The test fixtures drop and recreate tables. Never run the suite with `DATABASE_URL` targeting the application database.

## Verification scope

Local verification completed on 2026-12-30 using Windows PowerShell and Docker:

- Flake8: passed.
- PostgreSQL migrations: `0001` and `0002` applied to the disposable database.
- Alembic model/schema check: no new upgrade operations detected.
- Pytest: 17/17 tests passed in 7.72 seconds.
- Coverage: 89.82%, exceeding the existing 85% requirement by 4.82 percentage points.
- Two dependency deprecation warnings (Starlette TestClient/httpx and Passlib/crypt) did not fail the run; dependency upgrades are deferred to avoid unrelated changes.

A successful local run does not prove GitHub Actions itself has executed successfully; confirm that separately in the Actions tab of the authorized repository. Security scans, load tests, Helm end-to-end checks, image publishing, and deployment remain covered by the existing workflows and will be checked in their respective stages.
