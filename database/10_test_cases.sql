-- PART A: Schema and Data Integrity Tests

-- PART B: View Validation Tests
-- Read-only checks for the workflow seed (snapshot 2026-12-23). Compare actual and expected.
USE scholarlink;
WITH pending AS (
    SELECT 'Document' AS ItemType, DocumentID AS ItemID, ApplicationID
    FROM supporting_document WHERE VerificationStatus='Pending'
    UNION ALL
    SELECT 'Reference', ReferenceID, ApplicationID FROM applicant_reference WHERE VerificationStatus='Pending'
), eligible AS (
    SELECT p.*, a.AssignedAdminID FROM pending p JOIN application a USING(ApplicationID)
    WHERE a.Status IN ('Submitted','UnderReview') AND a.SubmittedAt IS NOT NULL
), timeline AS (
    SELECT h.*, LAG(NewStatus) OVER w AS PreviousStatus, LAG(ChangedAt) OVER w AS PreviousTime,
           LEAD(HistoryID) OVER w AS NextID
    FROM application_status_history h
    WINDOW w AS (PARTITION BY ApplicationID ORDER BY ChangedAt,HistoryID)
), checks AS (
    SELECT 'Applications' AS test_name, COUNT(*) AS actual, 1500 AS expected FROM vw_application_summary
    UNION ALL SELECT 'Distinct applications', COUNT(DISTINCT ApplicationID),1500 FROM vw_application_summary
    UNION ALL SELECT 'Drafts without preferences',COUNT(*),25 FROM vw_application_summary
        WHERE ApplicationStatus='Draft' AND FirstChoiceMajorID IS NULL
    UNION ALL SELECT 'Submissions',SUM(TotalSubmittedApplications),1439 FROM vw_admission_statistics
    UNION ALL SELECT 'Incorrect status partitions',COUNT(*),0 FROM vw_admission_statistics
        WHERE TotalSubmittedApplications<>SubmittedStatusCount+UnderReviewCount+InterviewCount+
              OfferedCount+RejectedCount+WithdrawnCount OR MajorID IS NULL
    UNION ALL SELECT 'Offers',COUNT(*),331 FROM vw_admission_offer_summary
    UNION ALL SELECT 'Distinct offers',COUNT(DISTINCT OfferID),331 FROM vw_admission_offer_summary
    UNION ALL SELECT 'JSON awards',SUM(JSON_LENGTH(ScholarshipComponents)),456 FROM vw_admission_offer_summary
    UNION ALL SELECT 'Incorrect array lengths',COUNT(*),0 FROM vw_admission_offer_summary
        WHERE NOT (JSON_LENGTH(ScholarshipComponents)<=>AwardCount)
    UNION ALL SELECT 'Subsidy only',COUNT(*),16 FROM vw_admission_offer_summary
        WHERE AwardCount=0 AND ApprovedDiscountPercent=35 AND BaseDiscountPercent=35
    UNION ALL SELECT 'Discount errors',COUNT(*),0 FROM vw_admission_offer_summary WHERE DiscountCheckStatus<>'Valid'
    UNION ALL SELECT 'Allocations',COUNT(*),32 FROM vw_scholarship_slot_availability
    UNION ALL SELECT 'Max slots',SUM(MaxSlots),232 FROM vw_scholarship_slot_availability
    UNION ALL SELECT 'Reserved',SUM(ReservedSlots),5 FROM vw_scholarship_slot_availability
    UNION ALL SELECT 'Consumed',SUM(ConsumedSlots),20 FROM vw_scholarship_slot_availability
    UNION ALL SELECT 'Available',SUM(AvailableSlots),207 FROM vw_scholarship_slot_availability
    UNION ALL SELECT 'Capacity violations',COUNT(*),0 FROM vw_scholarship_slot_availability
        WHERE AvailableSlots<0 OR MaxSlots<>ReservedSlots+ConsumedSlots+AvailableSlots
    UNION ALL SELECT 'Incorrect award links',COUNT(*),0
        FROM scholarship_award w JOIN scholarship s ON s.ScholarshipID=w.ScholarshipID
        JOIN vw_admission_offer_summary o ON o.OfferID=w.OfferID
        LEFT JOIN award_slot l ON l.ScholarshipAwardID=w.ScholarshipAwardID
        LEFT JOIN scholarship_slot b ON b.SlotAllocationID=l.SlotAllocationID
        WHERE (s.CapacityMode='Unlimited' AND l.ScholarshipAwardID IS NOT NULL)
           OR (s.CapacityMode='Limited' AND o.IssuedAt IS NOT NULL AND
              (b.SlotAllocationID IS NULL OR b.CollegeID<>o.CollegeID OR b.ScholarshipID<>w.ScholarshipID
               OR b.AdmissionPeriodID<>o.AdmissionPeriodID))
    UNION ALL SELECT 'Issued cohort',SUM(TotalIssuedOffers),316 FROM vw_acceptance_rate
    UNION ALL SELECT 'Accepted',SUM(AcceptedOffers),239 FROM vw_acceptance_rate
    UNION ALL SELECT 'Acceptance percent',ROUND(100.0*SUM(AcceptedOffers)/NULLIF(SUM(TotalIssuedOffers),0),2),75.63
        FROM vw_acceptance_rate
    UNION ALL SELECT 'Verification items',COUNT(*),372 FROM vw_verification_queue
    UNION ALL SELECT 'Distribution total',SUM(OfferCount),331 FROM vw_discount_distribution
    UNION ALL SELECT 'Users',COUNT(*),1520 FROM `user`
    UNION ALL SELECT 'Applicant identities',COUNT(*),1500 FROM applicant
    UNION ALL SELECT 'New submissions',COUNT(*),30 FROM application WHERE Status='Submitted'
    UNION ALL SELECT 'Active review cases',COUNT(*),40 FROM application WHERE Status='UnderReview'
    UNION ALL SELECT 'Scheduled interviews',COUNT(*),20 FROM interview i JOIN application a USING(ApplicationID)
        WHERE a.Status='Interview' AND i.Outcome IS NULL AND i.ScheduledFor>'2026-12-23 16:00:00'
    UNION ALL SELECT 'Approved offers',COUNT(*),15 FROM admission_offer WHERE OfferStatus='Approved'
    UNION ALL SELECT 'Awaiting response',COUNT(*),20 FROM admission_offer
        WHERE OfferStatus='Issued' AND ResponseDeadline>'2026-12-23 16:00:00'
    UNION ALL SELECT 'Current application history mismatch',COUNT(*),0 FROM application a
        WHERE NOT EXISTS(SELECT 1 FROM application_status_history h WHERE h.ApplicationID=a.ApplicationID
            AND h.NewStatus=a.Status AND h.ChangedAt=a.LastChangedAt AND h.ChangedBy=a.LastChangedBy)
    UNION ALL SELECT 'Offer approval before interview pass',COUNT(*),0 FROM admission_offer o
        JOIN interview i USING(ApplicationID) WHERE i.Outcome<>'Pass' OR i.RecordedAt>o.ApprovedAt
    UNION ALL SELECT 'Offer outside the first eligible preference',COUNT(*),0 FROM admission_offer o JOIN application_preference s USING(PreferenceID)
        JOIN application_preference f ON f.ApplicationID=o.ApplicationID
        WHERE f.EvaluationStatus<>CASE WHEN f.PreferenceRank<s.PreferenceRank THEN 'Ineligible' WHEN f.PreferenceRank=s.PreferenceRank THEN 'Eligible' ELSE 'Pending' END
    UNION ALL SELECT 'Offer lifecycle application mismatch',COUNT(*),0 FROM admission_offer o JOIN application a USING(ApplicationID)
        WHERE (o.OfferStatus='Approved' AND a.Status<>'Interview') OR (o.OfferStatus<>'Approved' AND a.Status<>'Offered')
    UNION ALL SELECT 'Submissions outside period',COUNT(*),0 FROM application a JOIN admission_period y USING(AdmissionPeriodID)
        WHERE DATE(a.SubmittedAt) NOT BETWEEN y.OpeningDate AND y.ClosingDate
    UNION ALL SELECT 'Open cases in a closed period',COUNT(*),0 FROM application a JOIN admission_period y USING(AdmissionPeriodID)
        LEFT JOIN admission_offer o USING(ApplicationID) WHERE y.Status='Closed' AND a.SubmittedAt IS NOT NULL
        AND (a.Status IN ('Submitted','UnderReview','Interview') OR o.OfferStatus IN ('Approved','Issued'))
    UNION ALL SELECT 'Rejections before failed interview',COUNT(*),0 FROM application_status_history h JOIN interview i USING(ApplicationID)
        WHERE h.NewStatus='Rejected' AND i.Outcome='Fail' AND h.ChangedAt<i.RecordedAt
    UNION ALL SELECT 'Pending documents',COUNT(*),303 FROM vw_verification_queue WHERE ItemType='Document'
    UNION ALL SELECT 'Pending references',COUNT(*),69 FROM vw_verification_queue WHERE ItemType='Reference'
    UNION ALL SELECT 'Distinct queue cases',COUNT(DISTINCT ApplicationID),70 FROM vw_verification_queue
    UNION ALL SELECT 'Duplicate queue keys',COUNT(*)-COUNT(DISTINCT ItemType,ItemID),0 FROM vw_verification_queue
    UNION ALL SELECT 'Missing queue items',COUNT(*),0 FROM eligible e LEFT JOIN vw_verification_queue v
        USING(ItemType,ItemID,ApplicationID,AssignedAdminID) WHERE v.ItemID IS NULL
    UNION ALL SELECT 'Unexpected queue items',COUNT(*),0 FROM vw_verification_queue v LEFT JOIN eligible e
        USING(ItemType,ItemID,ApplicationID,AssignedAdminID) WHERE e.ItemID IS NULL OR v.VerificationStatus<>'Pending'
    UNION ALL SELECT 'Draft evidence excluded',COUNT(*),0 FROM vw_verification_queue v JOIN application a USING(ApplicationID)
        WHERE a.Status='Draft'
    UNION ALL SELECT 'Broken history chain',COUNT(*),0 FROM timeline
        WHERE NOT (OldStatus<=>PreviousStatus) OR (PreviousTime IS NULL AND NewStatus<>'Draft') OR PreviousTime>=ChangedAt
    UNION ALL SELECT 'Wrong final event',COUNT(*),0 FROM timeline t JOIN application a USING(ApplicationID)
        WHERE t.NextID IS NULL AND (t.NewStatus<>a.Status OR t.ChangedAt<>a.LastChangedAt OR t.ChangedBy<>a.LastChangedBy)
    -- BR08 permits offers after closing.
    UNION ALL SELECT 'Issue after close in this fixture',COUNT(*),3 FROM admission_offer o JOIN application a USING(ApplicationID)
        JOIN admission_period y USING(AdmissionPeriodID) WHERE DATE(o.IssuedAt)>y.ClosingDate
    UNION ALL SELECT 'Invalid offer timing',COUNT(*),0 FROM admission_offer
        WHERE RespondedAt<IssuedAt OR RespondedAt>ResponseDeadline OR ExpiredAt<ResponseDeadline OR DiscountAppliedAt<RespondedAt
    UNION ALL SELECT 'Invalid document timing',COUNT(*),0 FROM supporting_document d JOIN application a USING(ApplicationID)
        WHERE d.UploadedAt>a.SubmittedAt OR d.VerifiedAt<d.UploadedAt OR d.VerifiedAt<a.SubmittedAt
    UNION ALL SELECT 'Pending offer count',SUM(PendingOffers),20 FROM vw_acceptance_rate
)
SELECT test_name, actual, expected, IF(actual<=>expected,'PASS','FAIL') AS result FROM checks;

-- Examples. The illustrative staff ID must come from a trusted session in production.
SET @staff_id=7;
SELECT ApplicationID, ApplicantName, ApplicationStatus, SubmittedAt FROM vw_application_summary
WHERE AssignedAdminID=@staff_id AND SubmittedAt IS NOT NULL ORDER BY SubmittedAt LIMIT 10;
SELECT ApplicationID, ScheduledFor FROM vw_application_summary
WHERE AssignedAdminID=@staff_id AND ApplicationStatus='Interview' AND Outcome IS NULL AND ScheduledFor>'2026-12-23 16:00:00';
SELECT AcademicYear, DATE_FORMAT(SubmissionDate,'%Y-%m') AS SubmissionMonth,
       SUM(TotalSubmittedApplications) AS Submissions FROM vw_admission_statistics
GROUP BY AcademicYear, DATE_FORMAT(SubmissionDate,'%Y-%m') ORDER BY AcademicYear, SubmissionMonth;
SELECT OfferID, ScholarshipComponents, ApprovedDiscountPercent FROM vw_admission_offer_summary
WHERE AssignedAdminID=@staff_id AND AwardCount>1 LIMIT 5;
SELECT OfferID,ResponseDeadline FROM vw_admission_offer_summary
WHERE AssignedAdminID=@staff_id AND OfferStatus='Issued' AND ResponseDeadline>'2026-12-23 16:00:00' ORDER BY ResponseDeadline;
SELECT SlotAllocationID, MaxSlots, AvailableSlots, CommitmentRate FROM vw_scholarship_slot_availability
WHERE AcademicYear='2026-2027' ORDER BY AvailableSlots;
SELECT y.AcademicYear, COALESCE(SUM(r.TotalIssuedOffers),0) AS IssuedCount,
       ROUND(100.0*SUM(r.AcceptedOffers)/NULLIF(SUM(r.TotalIssuedOffers),0),2) AS AcceptancePct
FROM admission_period y LEFT JOIN vw_acceptance_rate r ON r.AdmissionPeriodID=y.AdmissionPeriodID
GROUP BY y.AcademicYear ORDER BY y.AcademicYear;
-- Historical cutoff, inclusive, for all cohorts combined.
SET @as_of='2026-01-31 23:59:59';
SELECT COUNT(*) AS IssuedByCutoff,
       ROUND(100.0*SUM(CASE WHEN OfferStatus='Accepted' AND RespondedAt<=@as_of THEN 1 ELSE 0 END)
             /NULLIF(COUNT(*),0),2) AS AcceptancePct
FROM admission_offer WHERE IssuedAt<=@as_of;
SELECT ItemType, ItemID, ApplicationID, ItemName FROM vw_verification_queue
WHERE AssignedAdminID=@staff_id ORDER BY ApplicationID, ItemType, ItemID;
SELECT AcademicYear, ApprovedDiscountPercent, SUM(OfferCount) AS Offers,
       DENSE_RANK() OVER (PARTITION BY AcademicYear ORDER BY SUM(OfferCount) DESC) AS FrequencyRank
FROM vw_discount_distribution WHERE DiscountCheckStatus='Valid'
GROUP BY AcademicYear, ApprovedDiscountPercent ORDER BY AcademicYear, FrequencyRank;

-- PART C: Stored Procedure Tests
-- See tests P01-P29, TX01-TX03 and C01-C06 in tests/test_phase3.py.

-- PART D: Trigger Tests
-- See tests TR01-TR46 in tests/test_phase3.py.

-- PART E: Security Tests
-- See tests S01-S13 in tests/test_phase3.py.

-- PART F: Transaction and Concurrency Tests