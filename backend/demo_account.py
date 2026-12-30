"""One-time passwords for synthetic seed accounts in the isolated local installation only."""

import getpass
import os
import re
import sys
import mysql.connector
from argon2 import PasswordHasher
from .db import ROOT, one, rows, settings, write


def main():
    cfg = settings()
    server = cfg["server"]
    if not (
        sys.stdin.isatty()
        and server.get("host") in ("localhost", "127.0.0.1")
        and set(server) <= {"host", "port", "unix_socket"}
        and re.fullmatch(r"scholarlinkweb[0-9a-f]{8}", cfg["database"])
        and cfg["prefix"] == "sl" + cfg["database"][-8:] + "_"
    ):
        raise SystemExit("Use a terminal and the isolated local Phase 3 installation.")
    print("Local demo schema", cfg["database"])
    root = getpass.getpass("Local MySQL deployment password: ")
    db = mysql.connector.connect(
        **server,
        user=os.environ.get("SCHOLARLINK_DEPLOY_USER", "root"),
        password=root,
        database=cfg["database"],
        use_pure=True,
        autocommit=False,
    )
    try:
        staff = rows(
            db,
            """SELECT u.UserID id,u.FullName name,u.Email email,COUNT(a.ApplicationID) assigned,
        SUM(IF(a.Status IN ('Submitted','UnderReview'),1,0)) queue FROM administrator d JOIN user u USING(UserID)
        LEFT JOIN application a ON a.AssignedAdminID=d.UserID AND a.SubmittedAt IS NOT NULL
        WHERE u.AccountStatus='Active' AND u.UserID<>1 GROUP BY u.UserID ORDER BY u.UserID""",
        )
        for r in staff:
            print(
                f"${r['id']} {r['name']}  {r['email']}  queue {r['queue']} of {r['assigned']}"
            )
        examples = rows(
            db,
            """SELECT u.UserID id,u.Email email,a.ApplicationID aid,p.AcademicYear intake
           FROM user u JOIN applicant ap USING(UserID) JOIN application a USING(ApplicantID)
           JOIN admission_period p USING(AdmissionPeriodID)
           WHERE u.AccountStatus='Active' AND u.UserID BETWEEN 21 AND 1520 AND a.AssignedAdminID=1 AND a.SubmittedAt IS NOT NULL
           ORDER BY a.SubmittedAt DESC LIMIT 5""",
        )
        print("Optional applicant examples from the first administrator's queue")
        for r in examples:
            print(f"${r['id']} {r['email']} case {r['aid']} in {r['intake']}")
        db.commit()
        choice = input(
            "Enter one displayed user ID to set its first web password, or Enter to cancel: "
        ).strip()
        if not choice:
            return
        if not choice.isdecimal() or int(choice) not in {
            r["id"] for r in staff + examples
        }:
            raise SystemExit("Select one of the displayed user IDs.")
        uid = int(choice)
        account = one(
            db,
            "SELECT Email, PasswordHash FROM user WHERE UserID=%s AND UserID<>1 AND AccountStatus='Active'",
            (uid,),
        )
        db.commit()
        seed = (ROOT / "database" / "02_seed_data.sql").read_text(encoding="utf-8")
        if not account or not any(
            line.startswith(f"({uid}, '{account['Email']}', ")
            and ("'" + account["PasswordHash"] + "'") in line
            for line in seed.splitlines()
        ):
            raise SystemExit("Only untouched synthetic seed accounts can be activated.")
        print("Selected web login:", account["Email"])
        pw = getpass.getpass(
            "New demo web password (12–128 characters, different from MySQL): "
        )
        if not 12 <= len(pw) <= 128 or pw == root or pw != getpass.getpass("Confirm: "):
            raise SystemExit("Password checks failed. No changes.")
        with db.cursor() as cur:
            cur.execute(
                "UPDATE user SET PasswordHash=%s WHERE UserID=%s AND BINARY PasswordHash=BINARY %s AND AccountStatus='Active'",
                (PasswordHasher().hash(pw), uid, account["PasswordHash"]),
            )
            if cur.rowcount != 1:
                raise SystemExit("Account changed. No update made.")
        write(
            db,
            "DELETE FROM password_reset_token WHERE UserID=%s AND UsedAt IS NULL",
            (uid,),
        )
        write(
            db,
            "CALL sec_log_event(%s,'PASSWORD_CHANGE','Success',%s,NULL)",
            (uid, "User:" + str(uid)),
        )
        db.commit()
        print("Ready. Sign in at the local site as", account["Email"])
    finally:
        db.close()


if __name__ == "__main__":
    try:
        main()
    except mysql.connector.Error as exc:
        raise SystemExit(f"Local MySQL error {exc.errno}.") from None
