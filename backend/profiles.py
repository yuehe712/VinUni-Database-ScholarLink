"""Editable snapshots are partial JSON drafts. Submission materializes normalized records."""

import json
import re
import secrets
from decimal import Decimal
from .db import call, one, rows, write, enum, need, string, ident, check_date
from .auth import email_address
from .identity import read_identity, save_identity

PERSONAL = dict(
    name=120,
    email=255,
    preferred=60,
    phone=20,
    currentCountry=60,
    currentProvinceOrCity=100,
    currentWardOrCommune=100,
    currentStreetAddress=255,
    permanentCountry=60,
    permanentProvinceOrCity=100,
    permanentWardOrCommune=100,
    permanentStreetAddress=255,
    ethnicity=50,
    religion=50,
    gender=16,
    school=150,
    city=80,
    country=60,
    curriculum=120,
    essay=14000,
)
GROUPS = {
    "guardians": dict(
        name=120, relation=30, email=255, phone=20, job=100, employee=3, company=100
    ),
    "grades": dict(grade=2, term=1, gpa=6, scale=6),
    "activities": dict(
        name=150,
        org=150,
        role=80,
        start=10,
        end=10,
        description=8000,
        achievements=8000,
    ),
    "honors": dict(name=150, org=150, date=10, level=30, description=8000),
    "tests": dict(name=80, other=80, score=20, scale=8, date=10, expiry=10),
    "refs": dict(name=120, org=150, position=100, relation=60, email=255, phone=20),
}
LINKS = {"ActivityProof": "activities", "Certificate": "honors", "TestScore": "tests"}
TESTS = ["IELTS", "TOEFL", "SAT", "ACT"]
PHONE = re.compile(r"\+?[0-9]{1,15}")
TYPES = ["IdentityDocument", "CV", "Transcript", *LINKS, "Other"]


def blank(user):
    return dict(
        name=user["name"],
        email=user["email"],
        guardians=[{}],
        grades=[dict(grade="12", term="1", scale="10")],
        activities=[],
        honors=[],
        tests=[],
        refs=[],
        docs=[],
    )


def clean(obj, fields):
    need(isinstance(obj, dict))
    return {k: string(obj.get(k), n, False) for k, n in fields.items()}


def clean_draft(data, files):
    p = data.get("profile")
    profile = clean(p, PERSONAL)
    need(
        len(profile["essay"].split()) <= 400,
        "Limit the personal statement to 400 words.",
    )
    for name, fields in GROUPS.items():
        group = p.get(name, [])
        need(
            isinstance(group, list)
            and len(group) <= (2 if name == "guardians" else 40),
            "Too many entries.",
        )
        profile[name] = [clean(x, fields) for x in group]
    for g in profile["guardians"]:
        if g["employee"] != "Yes":
            g["company"] = ""
    docs = p.get("docs", [])
    need(isinstance(docs, list) and len(docs) <= 40, "Too many documents.")
    profile["docs"] = []
    used = set()
    for doc in docs:
        need(isinstance(doc, dict))
        key = string(doc.get("key"), 48)
        need(
            key in files and key not in used,
            "Each attachment must belong to this draft and appear once.",
        )
        used.add(key)
        kind = enum(doc.get("type"), TYPES)
        indexes = []
        if kind in LINKS:
            indexes = doc.get("links", [doc.get("link")])
            need(
                isinstance(indexes, list)
                and indexes
                and all(
                    type(i) is int and 0 <= i < len(profile[LINKS[kind]])
                    for i in indexes
                )
                and len(indexes) == len(set(indexes)),
                "Select matching records.",
            )
        item = dict(type=kind, key=key, name=files[key], links=indexes)
        if kind == "Other":
            item["other"] = string(doc.get("other"), 80, False)
            need(item["other"], "Enter the type of the other document.")
        profile["docs"].append(item)
    prefs = data.get("prefs", [])
    need(
        isinstance(prefs, list)
        and len(prefs) <= 3
        and all(ident(i) for i in prefs)
        and len(prefs) == len(set(prefs)),
        "Rank up to three distinct majors.",
    )
    return dict(profile=profile, prefs=prefs)


def phone(value):
    need(
        not value or PHONE.fullmatch(value),
        "Enter phone numbers with digits only, up to 15.",
    )


def settle_tests(p):
    """A submitted result stores the actual name of a test entered under Other."""
    for x in p["tests"]:
        other = x.pop("other", "")
        if x["name"] == "Other":
            x["name"] = other.upper() if other.upper() in TESTS else other


def reopen_tests(p):
    """The reverse of settle_tests, for details copied into a new draft."""
    for x in p["tests"]:
        if x.get("name") and x["name"] not in (*TESTS, "Other"):
            x.update(name="Other", other=x["name"])


def complete(value):
    p = value["profile"]

    def required(r, names):
        for key in names.split():
            need(r.get(key), "Complete the required field: " + key)

    required(
        p,
        "name email phone gender currentCountry currentProvinceOrCity currentStreetAddress permanentCountry permanentProvinceOrCity permanentStreetAddress school city country curriculum",
    )
    need(p.get("essay"), "Write your personal statement.")
    phone(p["phone"])
    enum(p["gender"], ["Female", "Male", "Other", "Undisclosed"])
    email_address(p["email"])
    need(value["prefs"], "Rank at least one major.")
    need(1 <= len(p["guardians"]) <= 2, "Enter a primary guardian.")
    for x in p["guardians"]:
        required(x, "name phone relation email job employee")
        phone(x["phone"])
        email_address(x["email"])
        if enum(x["employee"], ["Yes", "No"]) == "Yes":
            required(x, "company")
    need(p["grades"], "Enter an academic record.")
    seen = set()
    for x in p["grades"]:
        pair = enum(x["grade"], ["9", "10", "11", "12"]), enum(x["term"], ["1", "2"])
        need(pair not in seen, "Each grade and semester must be unique.")
        seen.add(pair)
        for k in ["scale", "gpa"]:
            need(
                re.fullmatch(r"\d{1,2}(\.\d{1,2})?", x[k]),
                "Enter GPA values with at most two decimals.",
            )
        need(
            0 <= Decimal(x["gpa"]) <= Decimal(x["scale"]) and Decimal(x["scale"]) > 0,
            "Check the GPA and scale.",
        )
    for x in p["refs"]:
        required(x, "name org position relation email")
        phone(x["phone"])
        email_address(x["email"])
    for x in p["activities"]:
        required(x, "name org role start")
        start = check_date(x["start"])
        need(not x["end"] or check_date(x["end"]) >= start, "Invalid activity dates.")
    for x in p["honors"]:
        required(x, "name org date level")
        check_date(x["date"])
        enum(
            x["level"],
            ["School", "District", "Provincial", "National", "International"],
        )
    for x in p["tests"]:
        required(x, "name score date")
        need(x["name"] in (*TESTS, "Other"), "Choose a test from the list, or Other.")
        need(x["name"] != "Other" or x.get("other"), "Enter the name of the other test.")
        if x.get("scale"):
            need(
                re.fullmatch(r"[0-9]{1,5}(\.[0-9]{1,2})?", x["scale"])
                and Decimal(x["scale"]) > 0,
                "Enter a score scale above 0 with at most two decimals.",
            )
            need(
                not re.fullmatch(r"[0-9]+(\.[0-9]+)?", x["score"])
                or Decimal(x["score"]) <= Decimal(x["scale"]),
                "The score cannot be higher than its scale.",
            )
        d = check_date(x["date"])
        need(not x["expiry"] or check_date(x["expiry"]) >= d, "Invalid test expiry.")
    for kind in ("CV", "IdentityDocument"):
        need(
            sum(x["type"] == kind for x in p["docs"]) == 1,
            "Attach exactly one CV and one identity document.",
        )
    linked = {
        i for doc in p["docs"] if doc["type"] == "ActivityProof" for i in doc["links"]
    }
    need(
        linked == set(range(len(p["activities"]))),
        "Each activity needs supporting evidence.",
    )


def lock(db, uid, aid):
    result = call(db, "CALL web_lock_draft(%s,%s)", (uid, aid))
    if not result:
        raise PermissionError()
    return result[0]["applicant"]


def file_map(db, aid):
    return {
        f["FileKey"]: f["OriginalName"]
        for f in rows(
            db,
            "SELECT FileKey,OriginalName FROM web_file WHERE ApplicationID=%s",
            (aid,),
        )
    }


def upload(db, user, aid, file):
    lock(db, user["id"], aid)
    need(len(file_map(db, aid)) < 80, "Too many pending attachments.")
    body = file.read(5 * 1024 * 1024 + 1)
    signature = {
        b"%PDF-": "application/pdf",
        b"\x89PNG\r\n\x1a\n": "image/png",
        b"\xff\xd8\xff": "image/jpeg",
    }
    mime = next((mime for sig, mime in signature.items() if body.startswith(sig)), None)
    need(mime and len(body) <= 5 * 1024 * 1024, "Choose a PDF, PNG or JPEG up to 5 MB.")
    name = string(file.filename, 160)
    need(not re.search(r"[\x00-\x1f/\\]", name), "Use a plain file name.")
    need(
        name.lower().endswith(
            {
                "application/pdf": (".pdf",),
                "image/png": (".png",),
                "image/jpeg": (".jpg", ".jpeg"),
            }[mime]
        ),
        "File extension does not match the file.",
    )
    key = secrets.token_hex(24)
    write(
        db,
        "INSERT INTO web_file(FileKey,ApplicationID,OriginalName,MediaType,FileBytes) VALUES(%s,%s,%s,%s,%s)",
        (key, aid, name, mime, body),
    )
    return key


def revision(data, stored):
    need(
        type(data.get("revision")) is int and data["revision"] == stored,
        "Another tab saved this draft. Reload before editing again.",
    )


def save(db, config, user, data):
    aid = ident(data["id"])
    lock(db, user["id"], aid)
    value = clean_draft(data, file_map(db, aid))
    value["profile"].update(name=user["name"], email=user["email"])
    stored = one(
        db, "SELECT Revision FROM web_case WHERE ApplicationID=%s FOR UPDATE", (aid,)
    )
    revision(data, stored["Revision"] if stored else 0)
    entered = string(data["profile"].get("identity"), 120, False).upper()
    if entered:
        # The bundled procedure owns its transaction. Recheck ownership and revision afterwards.
        db.commit()
        saved = read_identity(db, config, user, aid)
        db.commit()
        if entered != saved:
            save_identity(db, config, user, aid, entered)
        lock(db, user["id"], aid)
        stored = one(
            db,
            "SELECT Revision FROM web_case WHERE ApplicationID=%s FOR UPDATE",
            (aid,),
        )
        revision(data, stored["Revision"] if stored else 0)
    if not stored:
        write(db, "INSERT INTO web_case(ApplicationID) VALUES(%s)", (aid,))
    write(
        db,
        """UPDATE web_case SET DraftData=%s, Curriculum=%s, Revision=Revision+1,Prepared=FALSE
       WHERE ApplicationID=%s""",
        (json.dumps(value), value["profile"]["curriculum"], aid),
    )


def prepare(db, user, data):
    aid = ident(data["id"])
    applicant = lock(db, user["id"], aid)
    meta = one(
        db,
        """SELECT w.Revision,w.DraftData FROM web_case w
        JOIN application a USING(ApplicationID) JOIN admission_period r USING(AdmissionPeriodID)
        WHERE w.ApplicationID=%s AND r.Status<>'Closed' AND CURRENT_DATE BETWEEN r.OpeningDate AND r.ClosingDate""",
        (aid,),
    )
    need(meta and meta["DraftData"], "Save a draft in an open intake first.")
    revision(data, meta["Revision"])
    value = clean_draft(json.loads(meta["DraftData"]), file_map(db, aid))
    complete(value)
    for m in value["prefs"]:
        need(
            one(db, "SELECT MajorID FROM major WHERE MajorID=%s", (m,)),
            "The selected major does not exist.",
        )
    p = value["profile"]
    settle_tests(p)
    # Locks held throughout the relational write. A later edit clears Prepared.
    for table in (
        "academic_record",
        "extracurricular_activity",
        "award_and_honor",
        "standardized_test_result",
        "supporting_document",
        "applicant_reference",
        "guardian_version",
        "application_preference",
    ):
        write(db, f"DELETE FROM {table} WHERE ApplicationID=%s", (aid,))
    write(
        db,
        """UPDATE profile_version SET SubmittedName=%s,SubmittedEmail=%s,PreferredName=%s,PhoneNumber=%s,
      CurrentCountry=%s,CurrentProvinceOrCity=%s,CurrentWardOrCommune=%s,CurrentStreetAddress=%s,PermanentCountry=%s,PermanentProvinceOrCity=%s,PermanentWardOrCommune=%s,PermanentStreetAddress=%s,Ethnicity=%s,Religion=%s,Gender=%s,PersonalEssay=%s WHERE ApplicationID=%s""",
        (
            *[
                p[k] or None
                for k in "name email preferred phone currentCountry currentProvinceOrCity currentWardOrCommune currentStreetAddress permanentCountry permanentProvinceOrCity permanentWardOrCommune permanentStreetAddress ethnicity religion gender essay".split()
            ],
            aid,
        ),
    )
    for i, m in enumerate(value["prefs"]):
        write(
            db,
            "INSERT INTO application_preference(ApplicationID,MajorID,PreferenceRank) VALUES(%s,%s,%s)",
            (aid, m, i + 1),
        )
    for kind, x in zip(["Primary", "Secondary"], p["guardians"]):
        row = one(
            db,
            "SELECT GuardianID FROM guardian WHERE ApplicantID=%s AND GuardianType=%s",
            (applicant, kind),
        )
        gid = (
            row["GuardianID"]
            if row
            else write(
                db,
                "INSERT INTO guardian(ApplicantID,GuardianType) VALUES(%s,%s)",
                (applicant, kind),
            )
        )
        write(
            db,
            """INSERT INTO guardian_version(ApplicationID,GuardianID,FullName,RelationshipType,Email,PhoneNumber,JobRole,IsVingroupEmployee,VingroupOrganization)
             VALUES(%s,%s,%s,%s,%s,%s,%s,%s,%s)""",
            (
                aid,
                gid,
                x["name"],
                x["relation"],
                x["email"],
                x["phone"],
                x["job"],
                int(x["employee"] == "Yes"),
                x["company"] or None,
            ),
        )
    school = (p["school"], p["city"], p["country"])
    h = one(
        db,
        "SELECT HighSchoolID FROM high_school WHERE SchoolName=%s AND City=%s AND Country=%s",
        school,
    )
    hid = (
        h["HighSchoolID"]
        if h
        else write(
            db,
            "INSERT INTO high_school(SchoolName,City,Country) VALUES(%s,%s,%s)",
            school,
        )
    )
    grades = [
        write(
            db,
            """INSERT INTO academic_record(ApplicationID,HighSchoolID,GradeLevel,Semester,GPA,GPAScale)
          VALUES(%s,%s,%s,%s,%s,%s)""",
            (aid, hid, x["grade"], x["term"], x["gpa"], x["scale"]),
        )
        for x in p["grades"]
    ]
    links = {}
    for group, table, columns, fields in (
        (
            "activities",
            "extracurricular_activity",
            "ActivityName,Organization,Role,StartDate,EndDate,Description,Achievements",
            "name org role start end description achievements",
        ),
        (
            "honors",
            "award_and_honor",
            "AwardName,IssuingOrganization,ReceivedDate,AwardLevel,Description",
            "name org date level description",
        ),
        (
            "tests",
            "standardized_test_result",
            "TestName,ScoreOrLevel,ScoreScale,ObtainedDate,ExpirationDate",
            "name score scale date expiry",
        ),
        (
            "refs",
            "applicant_reference",
            "FullName,Organization,Position,Relationship,Email,PhoneNumber",
            "name org position relation email phone",
        ),
    ):
        links[group] = []
        for x in p[group]:
            vals = [aid] + [x[f] or None for f in fields.split()]
            marks = ",".join(["%s"] * len(vals))
            links[group].append(
                write(
                    db,
                    f"INSERT INTO {table}(ApplicationID,{columns}) VALUES({marks})",
                    vals,
                )
            )
    for d in p["docs"]:
        did = write(
            db,
            "INSERT INTO supporting_document(ApplicationID,DocumentType,OtherTypeName,FileReference) VALUES(%s,%s,%s,%s)",
            (aid, d["type"], d.get("other"), d["key"]),
        )
        if d["type"] == "Transcript":
            for gid in grades:
                write(
                    db,
                    "INSERT INTO academic_document(AcademicRecordID,DocumentID) VALUES(%s,%s)",
                    (gid, did),
                )
        elif d["type"] in LINKS:
            table, col = {
                "TestScore": ("test_result_document", "TestResultID"),
                "Certificate": ("award_document", "AwardID"),
                "ActivityProof": ("activity_document", "ActivityID"),
            }[d["type"]]
            for idx in d["links"]:
                item = links[LINKS[d["type"]]][idx]
                write(
                    db,
                    f"INSERT INTO {table}({col},DocumentID) VALUES(%s,%s)",
                    (item, did),
                )
    write(db, "UPDATE web_case SET Prepared=TRUE WHERE ApplicationID=%s", (aid,))
