"""One-time installation into a NEW, randomly named local schema. No existing objects are dropped."""

import getpass
import json
import os
import secrets
import sys

from argon2 import PasswordHasher
from backend.db import CONFIG, ROOT, check_version

SQL = ROOT / "database"
# Use the portal installer only. Team reporting scripts can share a numeric prefix.
SQL_FILES = (
    "01_schema.sql",
    "02_seed_data.sql",
    "03_indexes.sql",
    "04_views.sql",
    "05_procedures.sql",
    "06_triggers.sql",
    "07_security.sql",
    "08_portal.sql",
)
ROLES = ("auth", "applicant", "admin", "reporting", "worker")
SHARED = """college major admission_period admission_period_major
application application_status_history application_preference high_school
web_case guardian guardian_version academic_record award_and_honor
extracurricular_activity standardized_test_result applicant_reference supporting_document
activity_document award_document test_result_document academic_document interview web_offers"""
DRAFT = """application_preference guardian_version academic_record extracurricular_activity
award_and_honor standardized_test_result supporting_document applicant_reference academic_document
activity_document award_document test_result_document"""


def statements(text):
    """Read this project's SQL files, including delimiter switches and multi-row inserts."""
    delim = ";"
    buf = []
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("--"):
            continue
        if s.upper().startswith("DELIMITER "):
            if buf:
                raise ValueError("Unexpected delimiter change")
            delim = s.split()[1]
            continue
        buf.append(line)
        if s.endswith(delim):
            yield "\n".join(buf).rstrip()[: -len(delim)]
            buf = []
    if buf:
        raise ValueError("Incomplete SQL statement")


def scripts(database, prefix):
    owner = f"DEFINER='{prefix}owner'@'localhost'"
    for filename in SQL_FILES:
        path = (ROOT / "backend" if filename == "08_portal.sql" else SQL) / filename
        for q in statements(path.read_text(encoding="utf8")):
            if q.startswith(
                (
                    "USE ",
                    "CREATE DATABASE",
                    "REVOKE ",
                    "SHOW GRANTS",
                    "DROP PROCEDURE",
                    "DROP TRIGGER",
                )
            ):
                continue
            if path.name.startswith("07"):
                q = q.replace("scholarlink_", prefix).replace(
                    "scholarlink.", f"{database}."
                )

            if q.startswith("CREATE PROCEDURE ") or q.startswith("CREATE TRIGGER "):
                q = q.replace("CREATE ", f"CREATE {owner} ", 1)
            if q.startswith("CREATE SQL SECURITY DEFINER VIEW"):
                q = q.replace("CREATE ", f"CREATE {owner} ", 1)
            yield path.name, q


def grants(database, prefix):
    def grant(role, operations, tables):
        for name in tables.split():
            yield f"GRANT {operations} ON {database}.{name} TO '{prefix}{role}'@'localhost'"

    for role in ["admin", "applicant"]:
        yield from grant(role, "SELECT", SHARED)
        yield from grant(role, "SELECT (UserID,ApplicantID)", "applicant")
        yield from grant(
            role,
            "SELECT (ApplicationID,SubmittedName,SubmittedEmail,PreferredName,Gender,PhoneNumber,CurrentCountry,CurrentProvinceOrCity,CurrentWardOrCommune,CurrentStreetAddress,PermanentCountry,PermanentProvinceOrCity,PermanentWardOrCommune,PermanentStreetAddress,Ethnicity,Religion,PersonalEssay)",
            "profile_version",
        )
        yield from grant(
            role, "SELECT (UserID,FullName,Email,Role,AccountStatus)", "user"
        )
        yield from grant(
            role, "SELECT (FileKey,OriginalName,ApplicationID,MediaType)", "web_file"
        )
    yield from grant("applicant", "SELECT (FileBytes)", "web_file")
    yield from grant("applicant", "INSERT, DELETE", DRAFT)
    yield from grant("applicant", "INSERT", "guardian high_school web_file")
    yield from grant("applicant", "INSERT, UPDATE", "web_case")
    yield from grant(
        "applicant",
        "UPDATE (SubmittedName,SubmittedEmail,PreferredName,Gender,PhoneNumber,CurrentCountry,CurrentProvinceOrCity,CurrentWardOrCommune,CurrentStreetAddress,PermanentCountry,PermanentProvinceOrCity,PermanentWardOrCommune,PermanentStreetAddress,Ethnicity,Religion,PersonalEssay)",
        "profile_version",
    )
    yield from grant(
        "admin",
        "SELECT",
        "scholarship scholarship_major scholarship_slot admission_offer scholarship_award web_file administrator",
    )
    yield from grant("admin", "INSERT, UPDATE", "college major admission_period")
    yield from grant("admin", "INSERT, DELETE", "admission_period_major")
    yield from grant(
        "auth", "SELECT, INSERT, UPDATE, DELETE", "web_session web_attempt"
    )
    yield from grant(
        "auth", "SELECT (UserID,FullName,Email,Role,AccountStatus)", "user"
    )
    yield from grant(
        "reporting", "SELECT", "web_submissions web_offer_totals web_discounts"
    )
    for role, funcs in [
        ("auth", "sec_register sec_log_event"),
        ("applicant", "web_lock_draft"),
        ("worker", "sp_expire_offers"),
    ]:
        for f in funcs.split():
            yield f"GRANT EXECUTE ON PROCEDURE {database}.{f} TO '{prefix}{role}'@'localhost'"


def create_config(server):
    tag = secrets.token_hex(4)
    return dict(
        database="scholarlinkweb" + tag,
        prefix="sl" + tag + "_",
        server=server,
        passwords={r: secrets.token_urlsafe(32) + "aB7!" for r in ROLES},
        secret=secrets.token_hex(48),
        aes=secrets.token_hex(32),
        mac=secrets.token_hex(32),
        lookup=secrets.token_hex(32),
        version=3,
    )


def runtime_grant(sql, prefix, remote):
    # Only change the target of a grant to one of this installation's roles.
    # Routine definers and the locked database owner remain on localhost.
    if remote and sql.startswith("GRANT "):
        grant, sep, target = sql.rpartition(" TO ")
        if sep and target in {f"'{prefix}{role}'@'localhost'" for role in ROLES}:
            return grant + sep + target.replace("@'localhost'", "@'%'")
    return sql


def install(cnx, config, admin_password, *, remote=False):
    database, prefix = config["database"], config["prefix"]
    # No --force, IF EXISTS cleanup or grants on an existing installation.
    with cnx.cursor(buffered=True) as cur:
        cur.execute(
            f"CREATE DATABASE {database} CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci"
        )
        cur.execute("USE " + database)
        cur.execute("SET time_zone='+07:00'")
        cur.execute(
            f"CREATE USER '{prefix}owner'@'localhost' IDENTIFIED BY %s ACCOUNT LOCK",
            (secrets.token_urlsafe(40) + "aB7!",),
        )
        cur.execute(
            f"GRANT SELECT, INSERT, UPDATE, DELETE, TRIGGER, EXECUTE ON {database}.* TO '{prefix}owner'@'localhost'"
        )
        runtime_host = "%" if remote else "localhost"
        tls = " REQUIRE SSL" if remote else ""
        for role, pw in config["passwords"].items():
            cur.execute(
                f"CREATE USER '{prefix}{role}'@'{runtime_host}' IDENTIFIED BY %s{tls}",
                (pw,),
            )
        current = None
        for file, q in scripts(database, prefix):
            if file != current:
                current = file
                print("Loading", file, flush=True)
                if file == "02_seed_data.sql":
                    cur.execute(
                        "SET @sl_identity_aes_key=UNHEX(%s), "
                        "@sl_identity_mac_key=UNHEX(%s), @sl_identity_lookup_key=UNHEX(%s)",
                        (config["aes"], config["mac"], config["lookup"]),
                    )
            try:
                cur.execute(runtime_grant(q, prefix, remote))
            except Exception as exc:
                print("Failed SQL object:", file, q.splitlines()[0][:95])
                if getattr(exc, "errno", None) in (
                    1064,
                    1054,
                    1146,
                    1356,
                    1419,
                    1442,
                    1052,
                ):
                    print("Check the matching SQL version and deployment privileges.")
                raise
            if cur.with_rows:
                cur.fetchall()
            while cur.nextset():
                if cur.with_rows:
                    cur.fetchall()
        for q in grants(database, prefix):
            cur.execute(runtime_grant(q, prefix, remote))
        cur.execute(
            "UPDATE user SET Email=%s,PasswordHash=%s,AccountStatus='Active' WHERE UserID=1 AND Role='Administrator'",
            ("admin@scholarlink.test", PasswordHasher().hash(admin_password)),
        )
        if cur.rowcount != 1:
            raise RuntimeError("Administrator seed unavailable")
        cur.execute("SELECT COUNT(*) FROM application")
        if cur.fetchone()[0] != 1500:
            raise RuntimeError("Seed size mismatch")
        cnx.commit()


def main():
    import mysql.connector

    if CONFIG.exists():
        raise SystemExit(
            "Local configuration already exists. Use bash backend/start.command."
        )
    missing = [name for name in SQL_FILES[:-1] if not (SQL / name).is_file()]
    if missing:
        raise SystemExit(
            "Use the full team repository. Missing from database/ " + ", ".join(missing)
        )
    if not sys.stdin.isatty():
        raise SystemExit("Run setup from your own Terminal.")
    server = {
        "host": "localhost",
        "port": int(os.environ.get("SCHOLARLINK_MYSQL_PORT", "3306")),
    }
    if os.environ.get("SCHOLARLINK_SOCKET"):
        server["unix_socket"] = os.environ["SCHOLARLINK_SOCKET"]
    print(
        "This creates a separate MySQL database, 1,500 synthetic cases and isolated local users."
    )
    print("Existing databases and accounts are left unchanged.")
    # Check all expected SQL files and delimiters before any server changes.
    if "IdentityNumberLookupHMAC" not in (SQL / "01_schema.sql").read_text():
        raise SystemExit("This web package requires ScholarLink phase 3 SQL (f2fd8ee).")
    for _ in scripts("preflight", "pre_"):
        pass
    root = getpass.getpass("Local MySQL deployment password (root): ")
    pw = getpass.getpass(
        "Choose a DIFFERENT web password for admin@scholarlink.test (12+ characters): "
    )
    if (
        len(pw) < 12
        or len(pw) > 128
        or pw == root
        or pw != getpass.getpass("Confirm admin web password: ")
    ):
        raise SystemExit(
            "Choose a different 12–128 character web password and confirm it."
        )
    CONFIG.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    config = create_config(server)
    cnx = None
    try:
        cnx = mysql.connector.connect(
            **server,
            user=os.environ.get("SCHOLARLINK_DEPLOY_USER", "root"),
            password=root,
            autocommit=True,
            connection_timeout=8,
            use_pure=True,
        )
        del root
        check_version(cnx)
        print("New schema:", config["database"])
        install(cnx, config, pw)
        with os.fdopen(
            os.open(CONFIG, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w"
        ) as f:
            json.dump(config, f, indent=2)
    except mysql.connector.Error as e:
        hint = {
            1045: "Check your deployment login.",
            2003: "Start MySQL and check the port.",
            2002: "Check your MySQL socket.",
            1227: "The local deployment account needs permission to create routine definers.",
            1419: "Your server requires a DBA to install triggers.",
        }
        print(
            f"MySQL error {e.errno}.",
            hint.get(
                e.errno, "Check the last script shown and the database privileges."
            ),
        )
        raise SystemExit(
            "Installation stopped. Existing schemas were not removed."
        ) from None
    finally:
        if cnx:
            cnx.close()
    print("Ready. Web login: admin@scholarlink.test. Use the web password you chose.")


if __name__ == "__main__":
    main()
