"""Validated administration writes. IDs and values are always passed separately from SQL."""

import re
import json
from decimal import Decimal, InvalidOperation
from .db import one, rows, write, need, ident, string, enum, call

TABLES = {
    "colleges": ("college", "CollegeID"),
    "majors": ("major", "MajorID"),
    "periods": ("admission_period", "AdmissionPeriodID"),
    "scholarships": ("scholarship", "ScholarshipID"),
}


def majors(db, v):
    ids = v.get("majors")
    need(isinstance(ids, list) and len(ids) <= 1000)
    for x in ids:
        ident(x)
    need(len(set(ids)) == len(ids))
    available = {r["MajorID"] for r in rows(db, "SELECT MajorID FROM major")}
    need(set(ids) <= available, "Unknown major.")
    return ids


def replace_links(db, table, col, pk, ids):
    write(db, f"DELETE FROM {table} WHERE {col}=%s", (pk,))
    for mid in ids:
        write(db, f"INSERT INTO {table}({col},MajorID) VALUES(%s,%s)", (pk, mid))


def save_record(db, table, column, pk, values):
    if pk:
        cols = ",".join(k + "=%s" for k in values)
        write(
            db, f"UPDATE {table} SET {cols} WHERE {column}=%s", (*values.values(), pk)
        )
        return pk
    cols = ",".join(values)
    params = ",".join(["%s"] * len(values))
    return write(db, f"INSERT INTO {table}({cols}) VALUES({params})", values.values())


def update_account(db, user, data):
    uid = ident(data["id"])
    status = enum(data["values"]["status"], ["Active", "Suspended", "Deactivated"])
    target = one(
        db,
        """SELECT u.UserID FROM user u JOIN applicant ap USING(UserID)
        JOIN application a USING(ApplicantID)
        WHERE u.UserID=%s AND u.Role='Applicant' AND a.AssignedAdminID=%s
        AND a.SubmittedAt IS NOT NULL LIMIT 1""",
        (uid, user["id"]),
    )
    if not target:
        raise PermissionError()
    return uid, status


def allocation(db, data):
    values = data["values"]
    if data.get("id"):
        x = one(
            db,
            "SELECT CollegeID,ScholarshipID,AdmissionPeriodID FROM scholarship_slot WHERE SlotAllocationID=%s",
            (ident(data["id"]),),
        )
        need(x, "Allocation not found.")
        return x["CollegeID"], x["ScholarshipID"], x["AdmissionPeriodID"]
    return ident(values["college"]), ident(values["scholarship"]), ident(data["period"])


def change_catalog(db, user, data):
    key = data.get("key")
    need(isinstance(key, str) and key in TABLES)
    table, col = TABLES[key]
    pk = ident(data["id"]) if data.get("id") else None
    old = (
        one(
            db,
            f"SELECT * FROM {table} WHERE {col}=%s FOR SHARE"
            if key == "scholarships"
            else f"SELECT * FROM {table} WHERE {col}=%s FOR UPDATE",
            (pk,),
        )
        if pk
        else None
    )
    need(not pk or old, "Record unavailable.")
    need(not data.get("remove"), "Use Inactive to keep historical records.")
    v = data["values"]
    need(isinstance(v, dict))
    name = string(v.get("name"), 150 if key == "scholarships" else 100)
    status = v.get("status")
    if key == "colleges":
        active = enum(status, ("Active", "Inactive")) == "Active"
        if pk and not active:
            need(
                not one(
                    db,
                    "SELECT MajorID FROM major WHERE CollegeID=%s AND Status='Active' LIMIT 1",
                    (pk,),
                ),
                "Deactivate active majors first.",
            )
        code = string(v.get("code"), 12).upper()
        need(
            re.fullmatch("[A-Z0-9-]+", code),
            "Use letters, digits or hyphens for the college code.",
        )
        fields = dict(CollegeName=name, ShortCode=code, ActiveFlag=int(active))
    elif key == "majors":
        cid = ident(v.get("college"))
        active = one(
            db, "SELECT ActiveFlag FROM college WHERE CollegeID=%s FOR SHARE", (cid,)
        )
        need(
            active and (active["ActiveFlag"] or status == "Inactive"),
            "Choose an active college.",
        )
        fields = dict(
            MajorName=name, CollegeID=cid, Status=enum(status, ["Active", "Inactive"])
        )
    elif key == "periods":
        need(
            re.fullmatch(r"[1-9][0-9]{3}-[0-9]{4}", name)
            and int(name[:4]) + 1 == int(name[-4:]),
            "Use consecutive years, e.g. 2027-2028.",
        )
        need(not old or old["AcademicYear"] == name, "Academic year cannot change.")
        ids = majors(db, v)
        if pk:
            used = rows(
                db,
                "SELECT DISTINCT MajorID FROM application_preference JOIN application USING(ApplicationID) WHERE AdmissionPeriodID=%s AND SubmittedAt IS NOT NULL",
                (pk,),
            )
            need(
                all(x["MajorID"] in ids for x in used),
                "Keep majors referenced by submitted applications.",
            )
        fields = dict(
            AcademicYear=name,
            OpeningDate=str(int(name[:4]) - 1) + "-10-15",
            ClosingDate=name[:4] + "-08-15",
            Status=enum(status, ["Planned", "Open", "Closed"]),
        )
    else:
        ids = majors(db, v)
        code = string(v.get("ruleCode"), 32)
        rates = {
            "PresidentsExcellence": [100],
            "ProvostsMerit": [100],
            "DeansDistinction": [80, 90],
            "DisciplinesHonor": [50, 60, 70],
            "SpecialAcademic": [5],
            "WomenInTech": [5],
            "VinschoolVinUni": [5],
            "VingroupFamily": [],
        }
        try:
            rate = Decimal(str(v.get("rate")))
        except InvalidOperation:
            rate = Decimal(0)
        need(
            code in rates
            and rate.is_finite()
            and 0 < rate <= 100
            and rate == rate.quantize(Decimal(".01"))
            and (not rates[code] or rate in rates[code]),
            "Choose a valid rate for that rule.",
        )
        need(
            ids or code not in ("WomenInTech", "SpecialAcademic"),
            "Select eligible majors for this rule.",
        )
        args = (
            user["id"],
            pk,
            name,
            code,
            rate,
            "SelectedMajors" if ids else "AllMajors",
            string(v.get("criteria"), 8000),
            enum(v.get("capacity"), ["Limited", "Unlimited"]),
            enum(status, ["Draft", "Active", "Inactive"]),
            json.dumps(ids),
        )
        db.commit()
        return call(db, "CALL sp_save_scholarship(%s,%s,%s,%s,%s,%s,%s,%s,%s,%s)", args)
    new_id = save_record(db, table, col, pk, fields)
    if key == "periods":
        replace_links(db, "admission_period_major", col, new_id, ids)
