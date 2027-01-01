"""Run safe checks on the new local database. No real login, application or enrollment is created."""

import sys
from backend.db import settings, session_db, one, rows, check_version
from backend import queries
from backend.auth import USER
from backend.run import create_app


def check(config):
    with session_db(config, "auth") as db:
        check_version(db)
        admin = one(
            db,
            "SELECT "
            + USER
            + " FROM user u WHERE u.Email=%s AND u.Role='Administrator'",
            ("admin@scholarlink.test",),
        )
        if not admin:
            raise RuntimeError("Cannot resolve the locally provisioned administrator.")
    with session_db(config, "admin") as db:
        data = queries.catalog(db, True)
        cases = queries.cases(db, config, admin)
        queries.staff_lists(db, admin)
        if cases:
            queries.cases(db, config, admin, cases[0]["id"])
        print(
            "Administrator:",
            len(cases),
            "assigned cases,",
            len(data["scholarships"]),
            "scholarships.",
        )
    with session_db(config, "applicant") as db:
        student = one(
            db,
            "SELECT "
            + USER
            + " FROM user u WHERE u.Role='Applicant' AND u.AccountStatus='Active' ORDER BY u.UserID LIMIT 1",
        )
        queries.catalog(db, False)
        if student:
            queries.cases(db, config, student)
        print("Applicant read access OK.")
    with session_db(config, "reporting") as db:
        summary = queries.reports(db)
        print(
            "Reports:",
            sum(x["n"] for x in summary["reports"]["submissions"]),
            "submissions,",
            len(summary["slots"]),
            "allocations.",
        )
    with session_db(config, "worker") as db:
        if not any(
            "sp_expire_offers" in str(x).lower() for x in rows(db, "SHOW GRANTS")
        ):
            raise RuntimeError("Expiry procedure access missing.")
    app = create_app(config)
    client = app.test_client()
    if (
        client.get("/").status_code != 200
        or client.get("/api/workspace").status_code != 401
    ):
        raise RuntimeError("The Flask session check failed.")
    print("Database and Flask checks passed.")


if __name__ == "__main__":
    try:
        check(settings())
    except Exception as e:
        print(
            "Database check failed. Error:", type(e).__name__, getattr(e, "errno", "")
        )
        if getattr(e, "errno", None) in (1142, 1143, 1146, 1305, 1370, 1054, 1064):
            print(str(e)[:280])
            print("If this database was installed by an earlier version, rename backend/.private/phase3.json")
            print("and run backend/start.command again. It creates a new database and keeps the old one.")
        sys.exit(1)
