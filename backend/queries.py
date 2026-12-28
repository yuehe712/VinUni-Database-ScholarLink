"""Read models. The submission directory is separate from assigned review cases."""

import json
from .db import rows, one, ident
from .identity import read_mask
from .profiles import blank


def catalog(db, staff):
    colleges = rows(
        db,
        "SELECT CollegeID id,CollegeName name,ShortCode code,IF(ActiveFlag,'Active','Inactive') status FROM college ORDER BY CollegeID",
    )
    majors = rows(
        db,
        "SELECT MajorID id,MajorName name,CollegeID college,Status status FROM major ORDER BY MajorID",
    )
    periods = rows(
        db,
        "SELECT AdmissionPeriodID id,AcademicYear name,OpeningDate AS `start`,ClosingDate AS `end`,Status status FROM admission_period ORDER BY AcademicYear",
    )
    rounds = rows(
        db,
        "SELECT RoundID id,RoundName name,AdmissionPeriodID period,OpeningDate AS `start`,ClosingDate AS `end`,Status status FROM admission_round ORDER BY OpeningDate",
    )
    available = rows(
        db, "SELECT AdmissionPeriodID period,MajorID major FROM admission_period_major"
    )
    for p in periods:
        p["rounds"] = [x for x in rounds if x["period"] == p["id"]]
        p["majors"] = [x["major"] for x in available if x["period"] == p["id"]]
    scholarships = []
    if staff:
        scholarships = rows(
            db,
            """SELECT ScholarshipID id,ScholarshipName name,Category category,DiscountPercent rate,
           EligibilityCriteria criteria,CapacityMode capacity,IF(Archived,'Archived',Status) status,
           StartsOn AS `start`,EndsOn AS `end` FROM scholarship ORDER BY ScholarshipID""",
        )
        link = rows(db, "SELECT ScholarshipID,MajorID FROM scholarship_major")
        for s in scholarships:
            s["majors"] = [x["MajorID"] for x in link if x["ScholarshipID"] == s["id"]]
    return dict(
        colleges=colleges, majors=majors, periods=periods, scholarships=scholarships
    )


def reports(db):
    base = "intake AS period,round_id AS `round`,college,major,dt AS `date`,n"
    submissions = rows(
        db,
        "SELECT "
        + base
        + """,state AS status,
          SUM(n) OVER(PARTITION BY intake,major ORDER BY dt RANGE UNBOUNDED PRECEDING) AS majorRunningTotal
          FROM web_submissions""",
    )
    offers = rows(db, "SELECT " + base + ",accepted FROM web_offer_totals")
    awards = rows(db, "SELECT " + base + ",ids,rate FROM web_discounts")
    for row in awards:
        row["ids"] = [int(v) for v in row["ids"].split(",") if v]
    slots = rows(
        db,
        """SELECT SlotAllocationID id,CollegeID college,ScholarshipID scholarship,AdmissionPeriodID period,
         MaxSlots AS `max`,ReservedSlots AS reserved,ConsumedSlots AS used FROM rpt_scholarship_slot_availability""",
    )
    return dict(
        slots=slots, reports=dict(submissions=submissions, offers=offers, awards=awards)
    )


def get_profile(db, config, user, a, *, read_only=False):
    aid = a["id"]

    def query(q):
        return rows(db, q, (aid,))

    draft = None
    if a["status"] == "Draft":
        meta = one(db, "SELECT DraftData FROM web_case WHERE ApplicationID=%s", (aid,))
        if meta and meta["DraftData"]:
            draft = json.loads(meta["DraftData"])
    if draft:
        p = draft["profile"]
        a["prefs"] = draft["prefs"]
    else:
        p = (
            one(
                db,
                """SELECT SubmittedName name,SubmittedEmail email,PreferredName preferred,Gender gender,
           PhoneNumber phone,CurrentAddress address,PermanentAddress permanent,Ethnicity ethnicity,
           Religion religion,PersonalEssay essay,w.Curriculum curriculum FROM profile_version
           LEFT JOIN web_case w USING(ApplicationID) WHERE ApplicationID=%s""",
                (aid,),
            )
            or {}
        )
        p["guardians"] = query(
            """SELECT FullName name,RelationshipType relation,Email email,
           PhoneNumber phone,JobRole job,IF(IsVingroupEmployee,'Yes','No') employee,VingroupOrganization company
           FROM guardian_version JOIN guardian USING(GuardianID) WHERE ApplicationID=%s ORDER BY GuardianType"""
        )
        grades = query(
            """SELECT h.SchoolName school,h.City city,h.Country country,h.IsVinschool vinschool,
           GradeLevel grade,Semester term,GPA gpa,GPAScale scale FROM academic_record
           JOIN high_school h USING(HighSchoolID) WHERE ApplicationID=%s ORDER BY GradeLevel,Semester"""
        )
        if grades:
            p.update(
                {k: grades[-1][k] for k in ["school", "city", "country", "vinschool"]}
            )
        p["grades"] = [
            {k: str(g[k]) for k in ["grade", "term", "gpa", "scale"]} for g in grades
        ]
        p["activities"] = query(
            """SELECT ActivityName name,Organization org,Role AS `role`,StartDate AS `start`,EndDate AS `end`,
          Description description,Achievements achievements FROM extracurricular_activity WHERE ApplicationID=%s ORDER BY ActivityID"""
        )
        p["honors"] = query(
            """SELECT AwardName name,IssuingOrganization org,ReceivedDate AS `date`,AwardLevel AS `level`,Description description
          FROM award_and_honor WHERE ApplicationID=%s ORDER BY AwardID"""
        )
        p["tests"] = query(
            """SELECT TestName name,ScoreOrLevel score,ObtainedDate AS `date`,ExpirationDate expiry
          FROM standardized_test_result WHERE ApplicationID=%s ORDER BY TestResultID"""
        )
        refs = query(
            """SELECT r.ReferenceID id,r.FullName name,r.Organization org,r.Position AS `position`,
          r.Relationship relation,r.Email email,r.PhoneNumber phone,r.VerificationStatus status,r.VerifiedAt AS `at`,
          u.FullName AS `by`,r.RejectionReason reason FROM applicant_reference r LEFT JOIN user u ON u.UserID=r.VerifiedBy
          WHERE r.ApplicationID=%s ORDER BY r.ReferenceID"""
        )
        p["refs"] = [
            {k: x[k] for k in ("name", "org", "position", "relation", "email", "phone")}
            for x in refs
        ]
        docs = query(
            """SELECT d.DocumentID id, d.DocumentType AS `type`,
          COALESCE(f.OriginalName,SUBSTRING_INDEX(d.FileReference,'/',-1)) name,
          f.FileKey IS NOT NULL AS downloadable,d.VerificationStatus status,d.VerifiedAt AS `at`,
          u.FullName AS `by`,d.RejectionReason reason FROM supporting_document d LEFT JOIN user u ON u.UserID=d.VerifiedBy
          LEFT JOIN web_file f ON f.ApplicationID=d.ApplicationID AND f.FileKey=d.FileReference
          WHERE d.ApplicationID=%s ORDER BY d.DocumentID"""
        )
        p["docs"] = [dict(name=d["name"], type=d["type"]) for d in docs]
        if user["role"] == "Administrator" and not read_only:
            a["evidence"] = docs + [
                dict(
                    id=r["id"],
                    name=r["name"],
                    type="Reference",
                    by=r["by"],
                    at=r["at"],
                    reason=r["reason"],
                    status=r["status"],
                )
                for r in refs
            ]
        if a["status"] == "Draft":
            defaults = blank(user)
            for k, v in defaults.items():
                if not p.get(k):
                    p[k] = v
            # The imported fixtures have metadata only. Draft users must supply actual files.
            p["docs"] = []
            p = {k: ("" if v is None else v) for k, v in p.items()}
    if not read_only:
        p["identityMask"] = read_mask(db, config, user, aid)
    a["profile"] = p
    if a["status"] == "Draft":
        a.update(
            name=p.get("name") or user["name"], email=p.get("email") or user["email"]
        )


def cases(db, config, user, aid=None):
    staff = user["role"] == "Administrator"
    scope = (
        "a.AssignedAdminID=%s AND a.SubmittedAt IS NOT NULL"
        if staff
        else "ap.UserID=%s"
    )
    bind = [user["id"]]
    if aid is not None:
        scope += " AND a.ApplicationID=%s"
        bind.append(ident(aid))
    join = " FROM application a JOIN applicant ap ON ap.ApplicantID=a.ApplicantID "
    result = rows(
        db,
        """SELECT a.ApplicationID id,ap.UserID AS `owner`,a.ApplicantID applicantId,
     a.AdmissionPeriodID period,a.Status status,a.SubmittedAt submitted,p.SubmittedName name,p.SubmittedEmail email,
     i.ScheduledFor AS `when`,i.RecordedAt recorded,i.Outcome outcome, c.RoundID AS `round`,
     COALESCE(c.Revision,0) revision """
        + join
        + """ LEFT JOIN profile_version p ON p.ApplicationID=a.ApplicationID
     LEFT JOIN interview i ON i.ApplicationID=a.ApplicationID LEFT JOIN web_case c ON c.ApplicationID=a.ApplicationID
     WHERE """
        + scope
        + " ORDER BY a.ApplicationID DESC",
        bind,
    )
    lookup = {x["id"]: x for x in result}
    if not result:
        return []
    for a in result:
        a.update(history=[], prefs=[])
    for x in rows(
        db,
        "SELECT f.ApplicationID,f.MajorID"
        + join
        + "JOIN application_preference f ON f.ApplicationID=a.ApplicationID WHERE "
        + scope
        + " ORDER BY f.PreferenceRank",
        bind,
    ):
        lookup[x["ApplicationID"]]["prefs"].append(x["MajorID"])
    if staff:
        for h in rows(
            db,
            """SELECT h.ApplicationID,h.OldStatus AS `from`,h.NewStatus AS `to`,h.ChangedAt AS `at`,u.FullName AS `by`,h.DecisionReason reason"""
            + join
            + " JOIN application_status_history h ON h.ApplicationID=a.ApplicationID JOIN user u ON u.UserID=h.ChangedBy WHERE "
            + scope
            + " ORDER BY h.HistoryID",
            bind,
        ):
            lookup[h.pop("ApplicationID")]["history"].append(h)
    else:
        for a in result:
            if a["status"] in ("Rejected", "Withdrawn"):
                h = one(
                    db,
                    "SELECT DecisionReason reason FROM application_status_history WHERE ApplicationID=%s ORDER BY HistoryID DESC LIMIT 1",
                    (a["id"],),
                )
                if h:
                    a["history"].append(h)
    offers = rows(
        db,
        """SELECT o.ApplicationID,o.OfferID id,o.SelectedMajorID major,o.ApprovedDiscountPercent rate,
      o.OfferStatus status,o.ApprovedAt approved,o.IssuedAt issued,o.ResponseDeadline deadline,
      o.RespondedAt responded,o.ExpiredAt expired,o.DiscountAppliedAt applied,o.ScholarshipComponents parts"""
        + join
        + "JOIN web_offers o ON o.ApplicationID=a.ApplicationID WHERE "
        + scope
        + ("" if staff else " AND o.IssuedAt IS NOT NULL"),
        bind,
    )
    for offer in offers:
        parts = offer.pop("parts")
        if isinstance(parts, (str, bytes, bytearray)):
            parts = json.loads(parts)
        offer["components"] = [
            dict(
                id=c["ScholarshipID"],
                name=c["ScholarshipName"],
                category=c["Category"],
                rate=float(c["ApprovedDiscountPercent"]),
            )
            for c in parts
        ]
        if staff:
            offer.update(
                approvedBy=user["name"], issuedBy=user["name"], appliedBy=user["name"]
            )
        lookup[offer.pop("ApplicationID")]["offer"] = offer
    if not staff or aid is not None:
        for a in result:
            get_profile(db, config, user, a)
    return result


def submission_directory(db, user, aid=None):
    """Admin-only summaries. Load profile fields separately for a single submission."""
    if user["role"] != "Administrator":
        raise PermissionError()
    sql = """
        SELECT a.ApplicationID id, a.AdmissionPeriodID period, a.ApplicantID applicantId,
               ap.UserID AS `owner`, a.Status status, a.SubmittedAt submitted,
               a.AssignedAdminID reviewerId, u.FullName reviewerName,
               p.SubmittedName name, c.RoundID AS `round`, f.MajorID firstMajor,
               i.Outcome outcome, o.ApprovedDiscountPercent rate,
               (SELECT GROUP_CONCAT(sa.ScholarshipID) FROM scholarship_award sa
                 WHERE sa.OfferID=o.OfferID) AS awards
          FROM application a
          JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
          LEFT JOIN user u ON u.UserID=a.AssignedAdminID
          LEFT JOIN profile_version p ON p.ApplicationID=a.ApplicationID
          LEFT JOIN application_preference f ON f.ApplicationID=a.ApplicationID AND f.PreferenceRank=1
          LEFT JOIN web_case c ON c.ApplicationID=a.ApplicationID
          LEFT JOIN interview i ON i.ApplicationID=a.ApplicationID
          LEFT JOIN admission_offer o ON o.ApplicationID=a.ApplicationID
         WHERE a.SubmittedAt IS NOT NULL AND a.Status <> 'Draft'"""
    params = ()
    if aid is not None:
        sql += " AND a.ApplicationID=%s"
        params = (ident(aid),)
    result = rows(db, sql + " ORDER BY a.ApplicationID DESC", params)
    for a in result:
        a["prefs"] = [a.pop("firstMajor")]
        rate, awards = a.pop("rate"), a.pop("awards")
        if rate is not None:
            a["offer"] = dict(rate=rate, components=[dict(id=int(s)) for s in (awards or "").split(",") if s])
    return result


def submission_profile(db, user, aid):
    result = submission_directory(db, user, ident(aid))
    if not result:
        raise PermissionError()
    a = result[0]
    a["prefs"] = [r["major"] for r in rows(
        db, "SELECT MajorID major FROM application_preference WHERE ApplicationID=%s ORDER BY PreferenceRank",
        (aid,),
    )]
    # No identity decryption, attachment content, or workflow controls in this projection.
    get_profile(db, None, user, a, read_only=True)
    return a


def staff_lists(db, user):
    accounts = rows(
        db,
        """SELECT DISTINCT u.UserID id,u.FullName name,u.Email email,u.Role AS `role`,u.AccountStatus status
     FROM user u JOIN applicant ap USING(UserID) JOIN application a USING(ApplicantID)
     WHERE a.AssignedAdminID=%s AND a.SubmittedAt IS NOT NULL""",
        (user["id"],),
    )
    logs = rows(
        db,
        """SELECT e.EventType event,e.EventResult result,
       DATE_ADD(e.CreatedAt,INTERVAL 7 HOUR) AS `at`,IF(e.UserID IS NULL,'Guest',CONCAT('User #',e.UserID)) AS `by`
       FROM security_event_log e ORDER BY e.EventID DESC LIMIT 500""",
    )
    return dict(users=accounts, logs=logs, directory=submission_directory(db, user))
