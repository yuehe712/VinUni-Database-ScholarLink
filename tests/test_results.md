# ScholarLink — Phase 3 Database Testing

## Acceptance result

**PASS — all 161 executed cases passed on the disposable MySQL instance on 2027-01-01.** No failures or skips remained. This is evidence of the assertions tested, not a certification of exhaustive database correctness or web readiness.

- Test harness revision: `30afceba8e57ce922a4c4b14595f94da3f7cd161`, updated on 2026-12-31 for the October 15–August 15 calendar.
- Environment: MySQL 8.0.46, disposable server, Vietnam workflow timezone UTC+07:00, six distinct database role connections.
- [SQL constraints and referential integrity execution evidence](phase3_constraints_run.md): 38/38 PASS.
- [Python execution evidence](phase3_run.md): 123/123 PASS.
- Execution evidence comes from a rerun on 2027-01-01, after 135 open seed cases moved from 2026-2027 to 2027-2028; it replaces the 2026-12-31 run. It includes the covering index and the histogram added to `03_indexes.sql` for Q4. No database core files were modified by the test corrections.

| Test group | Executed | PASS | FAIL | SKIP |
|---|---:|---:|---:|---:|
| Installation and schema inventory | 5 | 5 | 0 | 0 |
| Data constraints | 28 | 28 | 0 | 0 |
| Referential integrity | 10 | 10 | 0 | 0 |
| Stored procedure and workflow tests | 30 | 30 | 0 | 0 |
| Additional business rule test | 1 | 1 | 0 | 0 |
| Triggers (46 individual + 1 valid draft group) | 47 | 47 | 0 | 0 |
| Views and reporting | 18 | 18 | 0 | 0 |
| Security and RBAC | 11 | 11 | 0 | 0 |
| Transaction integrity and rollback | 3 | 3 | 0 | 0 |
| Concurrency | 8 | 8 | 0 | 0 |
| **Total** | **161** | **161** | **0** | **0** |

Inventory assertions verified 33 tables, 201 columns, 11 views (7 internal and 4 reporting), 51 stored procedures, 46 triggers and 13 explicit indexes. Seed assertions verified 1,500 applications, 4 periods, 316 issued offers and 239 accepted offers (75.63% acceptance rate).

## Reproduce the run

From the repository root on macOS, activate the virtual environment and install `mysql-connector-python` if necessary. Adjust MYSQL_BIN and the basedir to the local MySQL installation. Never use the main database socket or data directory.

```bash
export MYSQL_BIN="/usr/local/mysql/bin"
export SL_PHASE3_HOME="$(mktemp -d /tmp/slp3.XXXXXX)"
export SL_PHASE3_SOCKET="$SL_PHASE3_HOME/mysql.sock"
export SL_PHASE3_CONFIG="$SL_PHASE3_HOME/phase3.json"
chmod 700 "$SL_PHASE3_HOME"
mkdir -m 700 "$SL_PHASE3_HOME/data"

"$MYSQL_BIN/mysqld" --no-defaults --initialize-insecure \
  --basedir=/usr/local/mysql --datadir="$SL_PHASE3_HOME/data" &&
"$MYSQL_BIN/mysqld" --no-defaults --daemonize \
  --basedir=/usr/local/mysql --datadir="$SL_PHASE3_HOME/data" \
  --socket="$SL_PHASE3_SOCKET" --skip-networking --skip-log-bin \
  --sysdate-is-now --mysqlx=OFF --pid-file="$SL_PHASE3_HOME/mysql.pid" \
  --log-error="$SL_PHASE3_HOME/mysql.log"
```

Run initialization first (press Enter for the disposable root password), then SQL and Python in order:

```bash
python tests/test_phase3.py --init --isolated &&
python tests/test_phase3.py --constraints --isolated &&
python tests/test_phase3.py --run --isolated --simulate-open-window
```

The SQL fixtures roll back. The Python suite commits synthetic fixtures; a fresh disposable instance is mandatory for every repeat. Keep configs and keys private, never commit them. Shut down the private server after collecting reports using:

```bash
"$MYSQL_BIN/mysqladmin" --no-defaults --socket="$SL_PHASE3_SOCKET" -u root shutdown
```

## Test corrections and coverage limitations

- I01: corrected the security-procedure inventory regex. P12: duplicate offer correctly raises error 1062, with original offer, awards and history verified unchanged. S05: the invalid sort input fits VARCHAR(20) and reaches the intended procedure validation.
- P03B and C04B: positive submissions use the actual date when it falls inside the window (2027-01-01 in this run); otherwise they use explicit session-clock simulation (January 15) on a disposable server with `--sysdate-is-now`. This preserves the annual October 15–August 15 constraints and uses independent role connections for the concurrent test. A simulated date is controlled-clock evidence, not a real-calendar production test. Outside the two cases no session clock is frozen; the server option still gives SYSDATE the statement-time semantics of NOW.
- The last-slot allocation race, duplicate submission, expiry, withdrawal, reset token, capacity reduction and transaction rollback assertions passed. The concurrency tests sample concurrent behavior, not every possible lock interleaving or exact deadline boundary.
- Core scope is SQL 00–08, not the web adapter. Service authentication, authenticated actor binding, end-to-end password processing, TLS in deployment, email, file upload, performance and UI testing remain separate. Direct owner fixtures are not normal applicant/admin actions.
- Earlier static review highlighted ERD/README inconsistencies and possible backend setup, identity digest/signature and admission-round adapter mismatches. These are historical review findings, not newly confirmed runtime defects; verify the current backend and documentation before integration.
- PASS means the coded assertions passed for the supplied fixtures; no claim of exhaustive business rule or branch-level coverage is made.

**Phase 3 testing gate: passed for the executed database suite. Proceed to separate backend/frontend integration verification; do not treat this report as web deployment approval.**
