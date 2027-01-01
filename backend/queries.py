"""Read models. Case details are restricted to their owner or assigned administrator."""

import json
from .db import rows, one, ident
from .identity import mask, read_identity
from .profiles import blank, reopen_tests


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
        """SELECT AdmissionPeriodID id,AcademicYear name,OpeningDate AS `start`,ClosingDate AS `end`,
        CASE WHEN Status='Closed' OR CURRENT_DATE>ClosingDate THEN 'Closed'
             WHEN CURRENT_DATE<OpeningDate THEN 'Planned' ELSE 'Open' END status
        FROM admission_period ORDER BY AcademicYear""",
    )
    available = rows(
        db, "SELECT AdmissionPeriodID period,MajorID major FROM admission_period_major"
    )
    for p in periods:
        p["majors"] = [x["major"] for x in available if x["period"] == p["id"]]
    scholarships = []
    if staff:
        scholarships = rows(
            db,
            """SELECT ScholarshipID id,ScholarshipName name,Category category,DiscountPercent rate,
           EligibilityCriteria criteria,CapacityMode capacity,Status status,RuleCode ruleCode,EligibilityScope scope FROM scholarship ORDER BY ScholarshipID""",
        )
        link = rows(db, "SELECT ScholarshipID,MajorID FROM scholarship_major")
        for s in scholarships:
            s["majors"] = [x["MajorID"] for x in link if x["ScholarshipID"] == s["id"]]
    return dict(
        colleges=colleges, majors=majors, periods=periods, scholarships=scholarships
    )


def reports(db):
    base = "intake AS period,college,major,dt AS `date`,n"
    submissions = rows(
        db,
        "SELECT "
        + base
        + """,state AS status,
          SUM(n) OVER(PARTITION BY intake,major ORDER BY dt RANGE UNBOUNDED PRECEDING) AS majorRunningTotal
          FROM web_submissions""",
    )
    offers = rows(
        db,
        "SELECT "
        + base
        + ",tier,accepted,declined,expired,pending FROM web_offer_totals",
    )
    awards = rows(db, "SELECT " + base + ",tier,rate FROM web_discounts")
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
           PhoneNumber phone,CurrentCountry currentCountry,CurrentProvinceOrCity currentProvinceOrCity,CurrentWardOrCommune currentWardOrCommune,CurrentStreetAddress currentStreetAddress,PermanentCountry permanentCountry,PermanentProvinceOrCity permanentProvinceOrCity,PermanentWardOrCommune permanentWardOrCommune,PermanentStreetAddress permanentStreetAddress,Ethnicity ethnicity,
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
            """SELECT TestName name,ScoreOrLevel score,ScoreScale scale,ObtainedDate AS `date`,ExpirationDate expiry
          FROM standardized_test_result WHERE ApplicationID=%s ORDER BY TestResultID"""
        )
        for x in p["tests"]:
            x["scale"] = f"{x['scale'].normalize():f}" if x["scale"] else ""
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
            """SELECT d.DocumentID id, d.DocumentType AS `type`,d.OtherTypeName AS other,
          COALESCE(f.OriginalName,SUBSTRING_INDEX(d.FileReference,'/',-1)) name,
          f.FileKey IS NOT NULL AS downloadable,f.FileKey fileKey,d.VerificationStatus status,d.VerifiedAt AS `at`,
          u.FullName AS `by`,d.RejectionReason reason FROM supporting_document d LEFT JOIN user u ON u.UserID=d.VerifiedBy
          LEFT JOIN web_file f ON f.ApplicationID=d.ApplicationID AND f.FileKey=d.FileReference
          WHERE d.ApplicationID=%s ORDER BY d.DocumentID"""
        )
        by_doc = {d["id"]: d for d in docs}
        if by_doc and user["role"] == "Administrator":
            for table, key, source, label in [
                (
                    "activity_document",
                    "ActivityID",
                    "extracurricular_activity",
                    "e.ActivityName",
                ),
                ("award_document", "AwardID", "award_and_honor", "e.AwardName"),
                (
                    "test_result_document",
                    "TestResultID",
                    "standardized_test_result",
                    "e.TestName",
                ),
                (
                    "academic_document",
                    "AcademicRecordID",
                    "academic_record",
                    "CONCAT('Grade ',e.GradeLevel,' / ',e.Semester)",
                ),
            ]:
                for link in query(
                    f"SELECT x.DocumentID,{label} AS label FROM {table} x JOIN {source} e USING({key}) WHERE e.ApplicationID=%s ORDER BY x.{key}"
                ):
                    if link["DocumentID"] in by_doc:
                        by_doc[link["DocumentID"]].setdefault("related", []).append(
                            link["label"]
                        )
        p["docs"] = [dict(name=d["name"], type=d["type"], other=d["other"]) for d in docs]
        for shown, d in zip(p["docs"], docs):
            key = d.pop("fileKey")
            if key and user["role"] == "Applicant":
                shown["key"] = key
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
            reopen_tests(p)
            p = {k: ("" if v is None else v) for k, v in p.items()}
    if not read_only:
        text = read_identity(db, config, user, aid)
        p["identityMask"] = mask(text)
        if user["role"] == "Applicant":
            p["identity"] = text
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
     i.ScheduledFor AS `when`,i.RecordedAt recorded,(SELECT FullName FROM user WHERE UserID=i.RecordedBy) recordedBy,i.Outcome outcome, a.AssignedAdminID reviewerId,(SELECT FullName FROM user WHERE UserID=a.AssignedAdminID) reviewerName,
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
        for e in rows(
            db,
            """SELECT f.ApplicationID,f.MajorID major,f.EvaluationStatus decision,f.EvaluationReason reason,f.EvaluatedAt AS `at`,u.FullName AS `by`"""
            + join
            + " JOIN application_preference f ON f.ApplicationID=a.ApplicationID JOIN user u ON u.UserID=f.EvaluatedBy WHERE "
            + scope
            + " ORDER BY f.PreferenceRank",
            bind,
        ):
            lookup[e.pop("ApplicationID")].setdefault("evaluations", []).append(e)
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
    actors = (
        """ ,(SELECT FullName FROM user WHERE UserID=original.ApprovedBy) approvedBy,
                 (SELECT FullName FROM user WHERE UserID=original.IssuedBy) issuedBy,
                 (SELECT FullName FROM user WHERE UserID=original.DiscountAppliedBy) appliedBy """
        if staff
        else ""
    )
    issuer = (
        " JOIN admission_offer original ON original.OfferID=o.OfferID " if staff else ""
    )
    offers = rows(
        db,
        """SELECT o.ApplicationID,o.OfferID id,o.SelectedMajorID major,o.ApprovedDiscountPercent rate,
      o.OfferStatus status,o.ApprovedAt approved,o.IssuedAt issued,o.ResponseDeadline deadline,
      o.RespondedAt responded,o.ExpiredAt expired,o.DiscountAppliedAt applied,o.ScholarshipComponents parts"""
        + actors
        + join
        + "JOIN web_offers o ON o.ApplicationID=a.ApplicationID "
        + issuer
        + " WHERE "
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
        lookup[offer.pop("ApplicationID")]["offer"] = offer
    if not staff or aid is not None:
        for a in result:
            get_profile(db, config, user, a)
    return result


def staff_lists(db, user):
    accounts = rows(
        db,
        """SELECT DISTINCT u.UserID id,u.FullName name,u.Email email,u.Role AS `role`,u.AccountStatus status
     FROM user u JOIN applicant ap USING(UserID) JOIN application a USING(ApplicantID)
     WHERE a.AssignedAdminID=%s AND a.SubmittedAt IS NOT NULL""",
        (user["id"],),
    )
    reviewers = rows(
        db,
        """SELECT d.UserID id,u.FullName name FROM administrator d JOIN user u USING(UserID)
    WHERE u.AccountStatus='Active' AND u.Role='Administrator' ORDER BY u.FullName,d.UserID""",
    )
    return dict(users=accounts, reviewers=reviewers)
