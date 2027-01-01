"""Helpers for the supplied ScholarLink 04, 05 and 07 SQL objects.

Use a new MySQL Connector/Python connection per request. Never expose this
module as a general-purpose SQL endpoint. Callers own authentication.
"""

from datetime import datetime
import json


def _query(cnx, sql):
    with cnx.cursor(dictionary=True) as cursor:
        cursor.execute(sql)
        return cursor.fetchall()


def _date(value):
    return str(value)[:10]


def load_reports(cnx):
    """Use only the four aggregate views granted to scholarlink_reporting."""
    submissions = _query(
        cnx,
        """
        SELECT AdmissionPeriodID, AcademicYear, CollegeID, CollegeName, MajorID, MajorName,
               SubmissionDate, SubmittedStatusCount, UnderReviewCount, InterviewCount,
               OfferedCount, RejectedCount, WithdrawnCount,
               SUM(TotalSubmittedApplications) OVER (
                   PARTITION BY AdmissionPeriodID, MajorID ORDER BY SubmissionDate
                   ROWS UNBOUNDED PRECEDING
               ) AS MajorRunningTotal
        FROM rpt_admission_statistics
        ORDER BY AdmissionPeriodID, MajorID, SubmissionDate
    """,
    )
    offers = _query(
        cnx,
        """
        SELECT AdmissionPeriodID, AcademicYear, CollegeID, CollegeName, MajorID, MajorName,
               IssueDate, MeritScholarshipID, MeritScholarshipName, TotalIssuedOffers, AcceptedOffers, DeclinedOffers, ExpiredOffers, PendingOffers
        FROM rpt_acceptance_rate
    """,
    )
    discounts = _query(
        cnx,
        """
        SELECT AdmissionPeriodID, AcademicYear, CollegeID, CollegeName, MajorID, MajorName,
               ApprovalDate, MeritScholarshipID, MeritScholarshipName,
               ApprovedDiscountPercent, OfferCount
        FROM rpt_discount_distribution
    """,
    )
    limits = _query(
        cnx,
        """
        SELECT AdmissionPeriodID, AcademicYear, CollegeID, CollegeName, ScholarshipID,
               ScholarshipName, SlotAllocationID, MaxSlots, ReservedSlots, ConsumedSlots
        FROM rpt_scholarship_slot_availability
    """,
    )
    periods, colleges, majors, tiers = {}, {}, {}, {}
    data = dict(submissions=[], offers=[], awards=[])
    slots = []
    for row in submissions + offers + discounts + limits:
        p, c, m = row["AdmissionPeriodID"], row["CollegeID"], row.get("MajorID")
        periods[p] = dict(id=p, name=row["AcademicYear"])
        if c:
            label = row["CollegeName"]
            code = "".join(
                w[0] for w in label.split() if w.lower() not in {"of", "and"}
            )
            colleges[c] = dict(id=c, name=label, code=code)
        if m:
            majors[m] = dict(id=m, name=row["MajorName"], college=c)
        sid = row.get("ScholarshipID") or row.get("MeritScholarshipID")
        if sid:
            tiers[sid] = dict(
                id=sid,
                name=row.get("ScholarshipName") or row.get("MeritScholarshipName"),
            )
        common = dict(period=p, college=c, major=m)
        if "SubmissionDate" in row:
            for status in (
                "Submitted",
                "UnderReview",
                "Interview",
                "Offered",
                "Rejected",
                "Withdrawn",
            ):
                n = int(
                    row[
                        (
                            "SubmittedStatusCount"
                            if status == "Submitted"
                            else status + "Count"
                        )
                    ]
                    or 0
                )
                if n:
                    data["submissions"].append(
                        dict(
                            **common,
                            date=_date(row["SubmissionDate"]),
                            status=status,
                            n=n,
                            majorRunningTotal=int(row["MajorRunningTotal"]),
                        )
                    )
        elif "IssueDate" in row:
            data["offers"].append(
                dict(
                    **common,
                    date=_date(row["IssueDate"]),
                    tier=sid or 0,
                    n=int(row["TotalIssuedOffers"]),
                    accepted=int(row["AcceptedOffers"]),
                    declined=int(row["DeclinedOffers"]),
                    expired=int(row["ExpiredOffers"]),
                    pending=int(row["PendingOffers"]),
                )
            )
        elif "ApprovalDate" in row:
            data["awards"].append(
                dict(
                    **common,
                    date=_date(row["ApprovalDate"]),
                    tier=sid or 0,
                    rate=float(row["ApprovedDiscountPercent"]),
                    n=int(row["OfferCount"]),
                )
            )
        else:
            slots.append(
                dict(
                    id=row["SlotAllocationID"],
                    period=p,
                    college=c,
                    scholarship=sid,
                    max=int(row["MaxSlots"]),
                    reserved=int(row["ReservedSlots"]),
                    used=int(row["ConsumedSlots"]),
                )
            )
    return dict(
        reports=data,
        slots=slots,
        periods=sorted(periods.values(), key=lambda p: p["name"]),
        majors=list(majors.values()),
        colleges=list(colleges.values()),
        scholarships=list(tiers.values()),
        meritOnly=True,
    )


def _id(v):
    if type(v) is not int or v <= 0:
        raise ValueError("Expected a positive integer ID")
    return v


def _when(v):
    return datetime.strptime(v, "%Y-%m-%dT%H:%M:%S")


def execute_workflow(cnx, user, action, data, *, preference_id=None, slot_key=None):
    """Dispatch only explicit procedures. Do not start a surrounding transaction.

    user is from the authenticated Flask session. Resolve preference_id from
    a server-side case lookup for (application, major). Resolve slot_key for
    edits from the stored allocation, never from client-controlled fields.
    """
    uid = _id(user["id"])
    applicant = {"create", "submit", "withdraw", "respond"}
    staff = {
        "start",
        "verify",
        "reject",
        "schedule",
        "result",
        "evaluate",
        "approve",
        "issue",
        "cancelApproval",
        "reassign",
        "apply",
        "capacity",
    }
    if not (
        (user["role"] == "Applicant" and action in applicant)
        or (user["role"] == "Administrator" and action in staff)
    ):
        raise PermissionError("Role denied")
    if action == "create":
        procedure, args = "sp_create_application", [_id(data["period"])]
    elif action == "capacity":
        if slot_key is None or type(data["max"]) is not int or data["max"] < 0:
            raise ValueError("Missing allocation or invalid maximum")
        college, scholarship, period = map(_id, slot_key)
        procedure, args = (
            "sp_set_slot_capacity",
            [
                college,
                scholarship,
                period,
                data["max"],
            ],
        )
    elif action in {"issue", "cancelApproval", "apply", "respond"}:
        args = [_id(data["offer"])]
        if action == "issue":
            procedure = "sp_issue_offer"
        elif action == "cancelApproval":
            procedure = "sp_cancel_approval"
        elif action == "apply":
            procedure = "sp_apply_discount"
        else:
            procedure = "sp_respond_to_offer"
            args.append(data["response"])
    else:
        args = [_id(data["id"])]
        if action == "reassign":
            procedure = "sp_reassign_application"
            args.append(_id(data["newAdmin"]))
        elif action == "verify":
            procedure = (
                "sp_verify_reference"
                if data["type"] == "Reference"
                else "sp_verify_document"
            )
            args.extend([_id(data["item"]), data["decision"], data.get("reason")])
        elif action == "evaluate":
            procedure = "sp_evaluate_preference"
            args.extend([_id(preference_id), data["decision"], data["reason"]])
        elif action == "approve":
            if data.get("confirmed") is not True or not isinstance(
                data.get("awards"), list
            ):
                raise ValueError("Confirm eligibility before approval")
            awards = [_id(v) for v in data["awards"]]
            if len(awards) != len(set(awards)):
                raise ValueError("Duplicate scholarship")
            procedure = "sp_approve_offer"
            args.extend([_id(preference_id), json.dumps(awards), 1])
        elif action == "schedule":
            procedure = "sp_schedule_interview"
            args.append(_when(data["when"]))
        elif action == "result":
            procedure = "sp_record_interview_result"
            args.append(data["result"])
        elif action == "reject":
            procedure = "sp_reject_application"
            args.append(data["reason"])
        else:
            procedure = {
                "submit": "sp_submit_application",
                "withdraw": "sp_withdraw_application",
                "start": "sp_start_review",
            }[action]
    if cnx.in_transaction:
        raise RuntimeError("Use a fresh connection for transaction-owning procedures")
    with cnx.cursor(dictionary=True) as cur:
        # procedure is from the allowlist above; all variable values are bound.
        params = [uid, *args]
        cur.execute(
            "CALL " + procedure + "(" + ",".join(["%s"] * len(params)) + ")",
            tuple(params),
        )
        results = []
        while True:
            if cur.with_rows:
                results.extend(cur.fetchall())
            if not cur.nextset():
                break
        return results
