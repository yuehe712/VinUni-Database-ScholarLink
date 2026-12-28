"""Validated administration writes. IDs and values are always passed separately from SQL."""

import re
from decimal import Decimal, InvalidOperation
from .db import one, rows, write, need, ident, string, enum, check_date
from .auth import audit

TABLES = {
    "colleges": ("college", "CollegeID"),
    "majors": ("major", "MajorID"),
    "periods": ("admission_period", "AdmissionPeriodID"),
    "rounds": ("admission_round", "RoundID"),
    "scholarships": ("scholarship", "ScholarshipID"),
}


def dates(v, optional=False):
    start = check_date(v.get("start")) if not optional or v.get("start") else None
    end = check_date(v.get("end")) if not optional or v.get("end") else None
    need(
        not (start and end) or end >= start,
        "The closing date must follow the opening date.",
    )
    return start, end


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
    write(db, "UPDATE user SET AccountStatus=%s WHERE UserID=%s", (status, uid))
    if status != "Active":
        write(db, "DELETE FROM web_session WHERE UserID=%s", (uid,))
    audit(
        db, user["id"], "ACCOUNT_STATUS_CHANGE", True, "user/" + str(uid) + "/" + status
    )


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
    if key == "users":
        return update_account(db, user, data)
    need(isinstance(key, str) and key in TABLES)
    table, col = TABLES[key]
    pk = ident(data["id"]) if data.get("id") else None
    old = (
        one(db, f"SELECT * FROM {table} WHERE {col}=%s FOR UPDATE", (pk,))
        if pk
        else None
    )
    need(not pk or old, "Record unavailable.")
    if data.get("remove"):
        need(
            key == "scholarships" and old and old["Status"] == "Draft",
            "Only unused scholarship drafts can be removed.",
        )
        write(
            db,
            "DELETE FROM scholarship WHERE ScholarshipID=%s AND Status=%s",
            (pk, "Draft"),
        )
        return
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
    elif key in ("rounds", "periods"):
        start, end = dates(v)
        fields = dict(
            OpeningDate=start,
            ClosingDate=end,
            Status=enum(status, ["Planned", "Open", "Closed"]),
        )
        if key == "rounds":
            period = ident(data["period"])
            need(
                not old or old["AdmissionPeriodID"] == period,
                "Round belongs to another period.",
            )
            need(
                one(
                    db,
                    "SELECT AdmissionPeriodID FROM admission_period WHERE AdmissionPeriodID=%s AND OpeningDate<=%s AND ClosingDate>=%s FOR SHARE",
                    (period, start, end),
                ),
                "Keep dates within the period.",
            )
            fields.update(RoundName=name, AdmissionPeriodID=period)
        else:
            need(
                re.fullmatch(r"[0-9]{4}-[0-9]{4}", name)
                and int(name[5:]) == int(name[:4]) + 1,
                "Use an academic year such as 2027-2028.",
            )
            ids = majors(db, v)
            need(ids, "Select at least one major.")
            if pk:
                need(
                    not one(
                        db,
                        "SELECT RoundID FROM admission_round WHERE AdmissionPeriodID=%s AND (OpeningDate<%s OR ClosingDate>%s) LIMIT 1",
                        (pk, start, end),
                    ),
                    "Adjust the existing rounds first.",
                )
                used = rows(
                    db,
                    "SELECT DISTINCT MajorID FROM application_preference JOIN application USING(ApplicationID) WHERE AdmissionPeriodID=%s AND SubmittedAt IS NOT NULL",
                    (pk,),
                )
                need(
                    all(x["MajorID"] in ids for x in used),
                    "Submitted applications reference a removed major.",
                )
            fields.update(AcademicYear=name)
    else:
        ids = majors(db, v)
        category = enum(v.get("category"), ["MeritBased", "SpecialEncouragement"])
        enum(status, ["Active", "Draft", "Inactive", "Archived"])
        try:
            rate = Decimal(str(v.get("rate")))
        except InvalidOperation:
            rate = Decimal(0)
        need(
            rate.is_finite()
            and 0 < rate <= 100
            and rate == rate.quantize(Decimal(".01"))
            and (category != "MeritBased" or rate >= 50),
            "Use a valid discount with at most two decimals. Merit starts at 50%.",
        )
        capacity = enum(v.get("capacity"), ["Limited", "Unlimited"])
        start, end = dates(v, True)
        if re.match(r"^(WIT|Women in Tech|Special Academic)", name, re.I):
            need(ids, "Select eligible majors.")
        if pk:
            used = one(
                db,
                "SELECT w.ScholarshipID FROM scholarship_award w JOIN admission_offer o USING(OfferID) WHERE w.ScholarshipID=%s AND o.OfferStatus=%s LIMIT 1",
                (pk, "Approved"),
            )
            need(not used, "An unissued approval depends on these terms.")
            if old["CapacityMode"] != capacity:
                need(
                    not one(
                        db,
                        "SELECT SlotAllocationID FROM scholarship_slot WHERE ScholarshipID=%s LIMIT 1",
                        (pk,),
                    ),
                    "Existing allocations depend on this capacity type.",
                )
            if old["ScholarshipName"] != name:
                need(
                    not one(
                        db,
                        "SELECT ScholarshipAwardID FROM scholarship_award WHERE ScholarshipID=%s LIMIT 1",
                        (pk,),
                    ),
                    "Create a new named tier to preserve issued offers.",
                )
        fields = dict(
            ScholarshipName=name,
            Category=category,
            DiscountPercent=rate,
            EligibilityCriteria=string(v.get("criteria"), 8000),
            EligibilityScope="SelectedMajors" if ids else "AllMajors",
            StartsOn=start,
            EndsOn=end,
            CapacityMode=capacity,
            Archived=int(status == "Archived"),
            Status="Inactive" if status == "Archived" else status,
        )
    new_id = save_record(db, table, col, pk, fields)
    if key == "periods":
        replace_links(db, "admission_period_major", col, new_id, ids)
        if not pk:
            write(
                db,
                "INSERT INTO admission_round(AdmissionPeriodID,RoundName,OpeningDate,ClosingDate,Status) VALUES(%s,'Main round',%s,%s,%s)",
                (new_id, start, end, status),
            )
    if key == "scholarships":
        replace_links(db, "scholarship_major", col, new_id, ids)
