# ScholarLink — Phase 3 Database Testing

## Revision of 2026-12-31

After BR08 changed to October 15–August 15 with a fourth period and the remaining defects were corrected, the suite was run again on a disposable MySQL 8.0.46 instance: 38/38 SQL constraints and 127/127 Python assertions passed. The inventory is now 50 stored procedures. New cases: P03D (twelve boundary dates), P28 (cancel an approval), P29 (values outside the allowed lists), S12 (identity lock) and S13 (administrator creation). P27 also covers administrators with open cases. All 48 checks of `database/10_test_cases.sql` pass. The linked evidence files come from this run. The table and figures below describe the original run of 2026-12-29.

## Acceptance result

**PASS — all 160 executed cases passed on the disposable MySQL instance on 2026-12-29.** No failures or skips remained. This is evidence of the assertions tested, not a certification of exhaustive database correctness or web readiness.

- Test harness revision: `30afceba8e57ce922a4c4b14595f94da3f7cd161`.
- Environment: MySQL 26.7.0, disposable server, Vietnam workflow timezone UTC+07:00, six distinct database role connections.
- [SQL constraints and referential integrity execution evidence](phase3_constraints_run.md): 38/38 PASS.
- [Python execution evidence](phase3_run.md): 122/122 PASS.
- Execution evidence supplied by the project teammate who ran the suite locally. No database core files were modified by the test corrections.

| Test group | Executed | PASS | FAIL | SKIP |
|---|---:|---:|---:|---:|
| Installation and schema inventory | 5 | 5 | 0 | 0 |
| Data constraints | 28 | 28 | 0 | 0 |
| Referential integrity | 10 | 10 | 0 | 0 |
| Stored procedure and workflow tests | 29 | 29 | 0 | 0 |
| Additional business rule test | 1 | 1 | 0 | 0 |
| Triggers (46 individual + 1 valid draft group) | 47 | 47 | 0 | 0 |
| Views and reporting | 18 | 18 | 0 | 0 |
| Security and RBAC | 11 | 11 | 0 | 0 |
| Transaction integrity and rollback | 3 | 3 | 0 | 0 |
| Concurrency | 8 | 8 | 0 | 0 |
| **Total** | **160** | **160** | **0** | **0** |

Inventory assertions verified 33 tables, 195 columns, 11 views (7 internal and 4 reporting), 48 stored procedures, 46 triggers and 12 explicit indexes. Seed assertions verified 1,500 applications, 3 periods, 316 issued offers and 239 accepted offers (75.63% acceptance rate).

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
- P03B, C04B and P03D: positive submissions use the session clock of a disposable server with `--sysdate-is-now`. Inside the annual window they use the actual date (2026-12-31 in the linked report); outside it they simulate January 15. P03D always simulates the twelve boundary dates. This preserves the annual October 15–August 15 constraints and uses independent role connections for the concurrent test. This is controlled-clock evidence, not a real-calendar production test. Outside these cases no session clock is frozen; the server option still gives SYSDATE the statement-time semantics of NOW.
- The last-slot allocation race, duplicate submission, expiry, withdrawal, reset token, capacity reduction and transaction rollback assertions passed. The concurrency tests sample concurrent behavior, not every possible lock interleaving or exact deadline boundary.
- Core scope is SQL 00–08, not the web adapter. Service authentication, authenticated actor binding, end-to-end password processing, TLS in deployment, email, file upload, performance and UI testing remain separate. Direct owner fixtures are not normal applicant/admin actions.
- Earlier static review highlighted ERD/README inconsistencies and possible backend setup, identity digest/signature and admission-round adapter mismatches. These are historical review findings, not newly confirmed runtime defects; verify the current backend and documentation before integration.
- PASS means the coded assertions passed for the supplied fixtures; no claim of exhaustive business rule or branch-level coverage is made.

**Phase 3 testing gate: passed for the executed database suite. Proceed to separate backend/frontend integration verification; do not treat this report as web deployment approval.**
