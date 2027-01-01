"""Apply the October 15-August 15 admission calendar to an existing ScholarLink database.

Runs database/11_admission_period_migration.sql, then refreshes the stored procedures of database/05 and 07
while keeping their definers and grants, and adds the ones that are missing. No table, application or account
is removed. Safe to repeat.
Stop the web application and back up the database first.

  python -m backend.migrate_admission_periods                         local web installation
  python -m backend.migrate_admission_periods --database scholarlink  group SQL installation
"""

import argparse
import csv
import getpass
import os
import re
from pathlib import Path

from backend.db import ROOT, settings
from backend.setup_db import statements

SQL = ROOT / "database"
FILES = ("05_procedures.sql", "07_security.sql")
# A procedure added after the first release copies the definer and grants of one with the same audience.
SIBLING = {
    "sp_cancel_approval": "sp_issue_offer",
    "sp_evaluate_preference": "sp_approve_offer",
    "sec_create_admin": "sec_log_event",
}
TRIGGER = "trg_application_before_update"


def execute(cur, sql, args=()):
    """Run one statement and return all of its result sets."""
    cur.execute(sql, args)
    results = []
    while True:
        if cur.with_rows:
            results.append(cur.fetchall())
        if not cur.nextset():
            return results


def migrate(cur):
    results = []
    text = (SQL / "11_admission_period_migration.sql").read_text(encoding="utf8")
    try:
        for sql in statements(text):
            out = execute(cur, sql)
            if sql.startswith("CALL "):
                results = [r for r in out if r]
    finally:
        execute(cur, "DROP PROCEDURE IF EXISTS sl_migrate_admission_periods")
    return results


def migrate_with_trigger_lifted(cur, error):
    """Only an actual reassignment needs this. The trigger is restored exactly, even after an error."""
    if getattr(error, "errno", None) != 1644 or "Reassignment needed" not in str(error):
        raise error
    row = execute(cur, f"SHOW CREATE TRIGGER {TRIGGER}")[0][0]
    execute(cur, f"DROP TRIGGER {TRIGGER}")
    try:
        return migrate(cur)
    finally:
        # Keep this trigger first, before any web trigger with the same timing.
        others = execute(
            cur,
            "SELECT TRIGGER_NAME name FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA=DATABASE()"
            " AND EVENT_OBJECT_TABLE='application' AND ACTION_TIMING='BEFORE' AND EVENT_MANIPULATION='UPDATE'"
            " ORDER BY ACTION_ORDER LIMIT 1",
        )[0]
        ddl = row["SQL Original Statement"]
        if others:
            ddl = re.sub(
                r"FOR EACH ROW", f"FOR EACH ROW PRECEDES `{others[0]['name']}`", ddl, count=1, flags=re.I
            )
        execute(cur, "SET SESSION sql_mode=%s", (row["sql_mode"],))
        execute(cur, ddl)


def add_evaluations(cur):
    """BR20: add the evaluation columns once, fill them from existing offers, then install their triggers."""
    if execute(cur, "SHOW COLUMNS FROM application_preference LIKE 'EvaluationStatus'")[0]:
        return
    ddl = (SQL / "01_schema.sql").read_text(encoding="utf8").split("CREATE TABLE `application_preference`")[1].split(";")[0]
    parts = re.findall(r"^    (Evaluat\w+ .*?),$", ddl, re.M) + [
        re.search(rf"CONSTRAINT {name} .*?\)(?=,\n|\n\))", ddl, re.S)[0]
        for name in ("fk_application_preference_EvaluatedBy", "ck_application_preference_evaluation")
    ]
    triggers = {}
    for q in statements((SQL / "06_triggers.sql").read_text(encoding="utf8")):
        m = re.match(r"CREATE TRIGGER (trg_application_preference_before_(?:insert|update))\s", q)
        if m:
            old = execute(cur, "SELECT DEFINER definer FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA=DATABASE() AND TRIGGER_NAME=%s", (m[1],))[0]
            user, _, host = old[0]["definer"].rpartition("@")
            triggers[m[1]] = q.replace("CREATE ", f"CREATE DEFINER='{user}'@'{host}' ", 1)
    fill = next(q for q in statements((SQL / "02_seed_data.sql").read_text(encoding="utf8")) if q.startswith("UPDATE application_preference f"))
    for name in triggers:
        execute(cur, f"DROP TRIGGER {name}")
    execute(cur, "ALTER TABLE application_preference " + ", ".join("ADD " + p for p in parts))
    execute(cur, fill)
    for q in triggers.values():
        execute(cur, q)


def refresh_routines(cur, database):
    routines = []
    for filename in FILES:
        for q in statements((SQL / filename).read_text(encoding="utf8")):
            m = re.match(r"CREATE (?:DEFINER=\S+ )?PROCEDURE (\w+)\(", q)
            if m:
                routines.append((m[1], q))
    definers = {
        r["name"]: r["definer"]
        for r in execute(
            cur,
            "SELECT ROUTINE_NAME name,DEFINER definer FROM information_schema.ROUTINES"
            " WHERE ROUTINE_SCHEMA=%s AND ROUTINE_TYPE='PROCEDURE'",
            (database,),
        )[0]
    }
    sources = {name: name if name in definers else SIBLING.get(name) for name, _ in routines}
    missing = [name for name, source in sources.items() if source not in definers]
    if missing:
        raise SystemExit(f"Procedure {missing[0]} is missing. Install the database scripts first.")
    for name, body in routines:
        source = sources[name]
        user, _, host = definers[source].rpartition("@")
        grants = execute(
            cur,
            "SELECT User user,Host host FROM mysql.procs_priv WHERE Db=%s AND Routine_name=%s"
            " AND Routine_type='PROCEDURE' AND FIND_IN_SET('Execute',Proc_priv)",
            (database, source),
        )[0]
        body = re.sub(r"^CREATE (DEFINER=\S+ )?", f"CREATE DEFINER='{user}'@'{host}' ", body, count=1)
        execute(cur, f"DROP PROCEDURE IF EXISTS {name}")
        execute(cur, body)
        for g in grants:
            execute(
                cur,
                f"GRANT EXECUTE ON PROCEDURE `{database}`.{name} TO '{g['user']}'@'{g['host']}'",
            )
    added = [name for name in sources if name not in definers]
    print(f"Updated {len(routines)} procedures.", "Added: " + ", ".join(added) if added else "")


def show(rows):
    if rows:
        print("  " + " | ".join(rows[0]))
        for r in rows:
            print("  " + " | ".join(str(v) for v in r.values()))
        print()


def run(cnx, database, output):
    import mysql.connector

    with cnx.cursor(dictionary=True, buffered=True) as cur:
        try:
            results = migrate(cur)
        except mysql.connector.Error as exc:
            results = migrate_with_trigger_lifted(cur, exc)
        add_evaluations(cur)
        refresh_routines(cur, database)
    outside = [r for rows in results for r in rows if "RecordedIntake" in r]
    for rows in results:
        if "RecordedIntake" not in rows[0]:
            show(rows)
    with open(output, "w", newline="", encoding="utf8") as f:
        w = csv.writer(f)
        w.writerow(["ApplicationID", "ApplicantID", "RecordedIntake", "SubmittedAt", "Status", "Result"])
        w.writerows(r.values() for r in outside)
    print(f"{len(outside)} submissions kept as recorded. List: {output}")
    return results


def main():
    import mysql.connector

    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--database", help="schema name; default is the local web installation")
    p.add_argument("--output", type=Path, default=Path("applications_outside_windows.csv"))
    args = p.parse_args()
    if args.database:
        server = {"host": "localhost", "port": int(os.environ.get("SCHOLARLINK_MYSQL_PORT", "3306"))}
        if os.environ.get("SCHOLARLINK_SOCKET"):
            server["unix_socket"] = os.environ["SCHOLARLINK_SOCKET"]
        database = args.database
    else:
        cfg = settings()
        server, database = cfg["server"], cfg["database"]
    if not re.fullmatch(r"[A-Za-z0-9_]+", database):
        raise SystemExit("Invalid schema name.")
    print("Schema:", database)
    cnx = mysql.connector.connect(
        **server,
        user=os.environ.get("SCHOLARLINK_DEPLOY_USER", "root"),
        password=getpass.getpass("Local MySQL deployment password: "),
        database=database,
        autocommit=True,
        use_pure=True,
    )
    try:
        run(cnx, database, args.output)
    except mysql.connector.Error as e:
        raise SystemExit(f"MySQL error {e.errno}: {e.msg}. No application was changed; fix the cause and run again.") from None
    finally:
        cnx.close()


if __name__ == "__main__":
    main()
