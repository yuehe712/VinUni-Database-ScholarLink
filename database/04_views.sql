-- ScholarLink | MySQL 8.0.16+ | Run after 01, 02 and 03.
-- Internal views. Only the trusted service may query identifiable rows.
-- Bind the authenticated assignee and require submission for staff case lists.
USE scholarlink;

-- 1. FR05/06/08. Optional rank 1 and interview preserve incomplete drafts.
CREATE OR REPLACE SQL SECURITY INVOKER VIEW vw_application_summary AS
SELECT a.ApplicationID, a.Status AS ApplicationStatus, a.SubmittedAt, a.LastChangedAt,
       a.ApplicantID,
       CASE WHEN a.SubmittedAt IS NULL THEN u.FullName ELSE v.SubmittedName END AS ApplicantName,
       CASE WHEN a.SubmittedAt IS NULL THEN u.Email ELSE v.SubmittedEmail END AS ApplicantEmail,
       a.AdmissionPeriodID, y.AcademicYear, a.AssignedAdminID, staff.FullName AS AdminName,
       m.MajorID AS FirstChoiceMajorID, m.MajorName AS FirstChoiceMajorName,
       c.CollegeID AS FirstChoiceCollegeID, c.CollegeName AS FirstChoiceCollegeName,
       i.InterviewID, i.ScheduledFor, i.Outcome
FROM application a
JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
JOIN `user` u ON u.UserID=ap.UserID
JOIN admission_period y ON y.AdmissionPeriodID=a.AdmissionPeriodID
LEFT JOIN profile_version v ON v.ApplicationID=a.ApplicationID
LEFT JOIN administrator ad ON ad.UserID=a.AssignedAdminID
LEFT JOIN `user` staff ON staff.UserID=ad.UserID
LEFT JOIN application_preference p ON p.ApplicationID=a.ApplicationID AND p.PreferenceRank=1
LEFT JOIN major m ON m.MajorID=p.MajorID
LEFT JOIN college c ON c.CollegeID=m.CollegeID
LEFT JOIN interview i ON i.ApplicationID=a.ApplicationID;

-- 2. FR09 / BR28. Current status of each first-choice submission cohort.
CREATE OR REPLACE SQL SECURITY INVOKER VIEW vw_admission_statistics AS
SELECT AdmissionPeriodID, AcademicYear, FirstChoiceCollegeID AS CollegeID,
       FirstChoiceCollegeName AS CollegeName, FirstChoiceMajorID AS MajorID,
       FirstChoiceMajorName AS MajorName, DATE(SubmittedAt) AS SubmissionDate,
       COUNT(*) AS TotalSubmittedApplications,
       SUM(ApplicationStatus='Submitted') AS SubmittedStatusCount,
       SUM(ApplicationStatus='UnderReview') AS UnderReviewCount,
       SUM(ApplicationStatus='Interview') AS InterviewCount,
       SUM(ApplicationStatus='Offered') AS OfferedCount,
       SUM(ApplicationStatus='Rejected') AS RejectedCount,
       SUM(ApplicationStatus='Withdrawn') AS WithdrawnCount
FROM vw_application_summary
WHERE SubmittedAt IS NOT NULL
GROUP BY AdmissionPeriodID, AcademicYear, FirstChoiceCollegeID, FirstChoiceCollegeName,
         FirstChoiceMajorID, FirstChoiceMajorName, DATE(SubmittedAt);

-- 3. FR05/08/09 / BR18-20. One row per offer, including zero awards.
CREATE OR REPLACE SQL SECURITY INVOKER VIEW vw_admission_offer_summary AS
WITH awards AS (
    SELECT w.OfferID, COUNT(*) AS AwardCount,
           SUM(s.Category='MeritBased') AS MeritComponentCount,
           MAX(CASE WHEN s.Category='MeritBased' THEN s.ScholarshipID END) AS MeritID,
           MAX(CASE WHEN s.Category='MeritBased' THEN s.ScholarshipName END) AS MeritName,
           MAX(CASE WHEN s.Category='MeritBased' THEN w.ApprovedDiscountPercent END) AS MeritRate,
           SUM(CASE WHEN s.Category='SpecialEncouragement'
                    THEN w.ApprovedDiscountPercent ELSE 0 END) AS ExtraRate,
           JSON_ARRAYAGG(JSON_OBJECT(
             'ScholarshipAwardID', w.ScholarshipAwardID, 'ScholarshipID', w.ScholarshipID,
             'ScholarshipName', s.ScholarshipName, 'Category', s.Category,
             'CapacityMode', s.CapacityMode, 'ApprovedDiscountPercent', w.ApprovedDiscountPercent,
             'SlotAllocationID', l.SlotAllocationID)) AS Components
    FROM scholarship_award w
    JOIN scholarship s ON s.ScholarshipID=w.ScholarshipID
    LEFT JOIN award_slot l ON l.ScholarshipAwardID=w.ScholarshipAwardID
    GROUP BY w.OfferID
), terms AS (
    SELECT o.OfferID, o.ApplicationID, a.ApplicantID, a.AssignedAdminID,
           a.AdmissionPeriodID, y.AcademicYear, m.MajorID AS SelectedMajorID,
           m.MajorName AS SelectedMajorName, c.CollegeID, c.CollegeName, p.PreferenceRank,
           o.OfferStatus, o.ApprovedAt, o.IssuedAt, o.ResponseDeadline, o.RespondedAt,
           o.ExpiredAt, o.DiscountAppliedAt, o.DiscountAppliedBy,
           COALESCE(w.AwardCount,0) AS AwardCount,
           COALESCE(w.Components,JSON_ARRAY()) AS ScholarshipComponents,
           COALESCE(w.MeritComponentCount,0) AS MeritComponentCount,
           CASE WHEN w.MeritComponentCount=1 THEN w.MeritID END AS MeritScholarshipID,
           CASE WHEN w.MeritComponentCount=1 THEN w.MeritName END AS MeritScholarshipName,
           CASE WHEN w.MeritComponentCount=1 THEN w.MeritRate END AS MeritDiscountPercent,
           CASE WHEN w.MeritComponentCount>1 THEN NULL ELSE COALESCE(w.MeritRate,35.00) END AS BaseDiscountPercent,
           COALESCE(w.ExtraRate,0.00) AS EncouragementDiscountPercent, o.ApprovedDiscountPercent
    FROM admission_offer o
    JOIN application a ON a.ApplicationID=o.ApplicationID
    JOIN admission_period y ON y.AdmissionPeriodID=a.AdmissionPeriodID
    JOIN application_preference p ON p.PreferenceID=o.PreferenceID AND p.ApplicationID=o.ApplicationID
    JOIN major m ON m.MajorID=p.MajorID
    JOIN college c ON c.CollegeID=m.CollegeID
    LEFT JOIN awards w ON w.OfferID=o.OfferID
), totals AS (
    SELECT t.*, LEAST(100.00,BaseDiscountPercent+EncouragementDiscountPercent) AS CalculatedDiscountPercent
    FROM terms t
)
SELECT x.*, CASE WHEN MeritComponentCount>1 THEN 'MultipleMerit'
                 WHEN ApprovedDiscountPercent NOT BETWEEN 35 AND 100 THEN 'OutOfRange'
                 WHEN ApprovedDiscountPercent<>CalculatedDiscountPercent THEN 'Mismatch'
                 ELSE 'Valid' END AS DiscountCheckStatus
FROM totals x;

-- 4. FR07/09 / BR21-24. Issued means pending. Only a workflow changes state.
CREATE OR REPLACE SQL SECURITY INVOKER VIEW vw_scholarship_slot_availability AS
WITH commitments AS (
    SELECT l.SlotAllocationID, SUM(o.OfferStatus='Issued') AS ReservedSlots,
           SUM(o.OfferStatus='Accepted') AS ConsumedSlots
    FROM award_slot l
    JOIN scholarship_award w ON w.ScholarshipAwardID=l.ScholarshipAwardID
    JOIN admission_offer o ON o.OfferID=w.OfferID
    GROUP BY l.SlotAllocationID
)
SELECT b.SlotAllocationID, b.AdmissionPeriodID, y.AcademicYear, b.CollegeID, c.CollegeName,
       b.ScholarshipID, s.ScholarshipName, b.MaxSlots,
       COALESCE(k.ReservedSlots,0) AS ReservedSlots, COALESCE(k.ConsumedSlots,0) AS ConsumedSlots,
       b.MaxSlots-COALESCE(k.ReservedSlots,0)-COALESCE(k.ConsumedSlots,0) AS AvailableSlots,
       ROUND(100.0*(COALESCE(k.ReservedSlots,0)+COALESCE(k.ConsumedSlots,0))
             /NULLIF(b.MaxSlots,0),2) AS CommitmentRate
FROM scholarship_slot b
JOIN admission_period y ON y.AdmissionPeriodID=b.AdmissionPeriodID
JOIN college c ON c.CollegeID=b.CollegeID
JOIN scholarship s ON s.ScholarshipID=b.ScholarshipID
LEFT JOIN commitments k ON k.SlotAllocationID=b.SlotAllocationID;

-- 5. FR09 / BR28. Current outcomes grouped by issue date and offered major.
CREATE OR REPLACE SQL SECURITY INVOKER VIEW vw_acceptance_rate AS
SELECT a.AdmissionPeriodID, y.AcademicYear, c.CollegeID, c.CollegeName, m.MajorID, m.MajorName,
       DATE(o.IssuedAt) AS IssueDate, COUNT(*) AS TotalIssuedOffers,
       SUM(o.OfferStatus='Accepted') AS AcceptedOffers, SUM(o.OfferStatus='Declined') AS DeclinedOffers,
       SUM(o.OfferStatus='Expired') AS ExpiredOffers, SUM(o.OfferStatus='Issued') AS PendingOffers,
       ROUND(100.0*SUM(o.OfferStatus='Accepted')/NULLIF(COUNT(*),0),2) AS AcceptanceRate
FROM admission_offer o
JOIN application a ON a.ApplicationID=o.ApplicationID
JOIN admission_period y ON y.AdmissionPeriodID=a.AdmissionPeriodID
JOIN application_preference p ON p.PreferenceID=o.PreferenceID AND p.ApplicationID=o.ApplicationID
JOIN major m ON m.MajorID=p.MajorID
JOIN college c ON c.CollegeID=m.CollegeID
WHERE o.IssuedAt IS NOT NULL
GROUP BY a.AdmissionPeriodID, y.AcademicYear, c.CollegeID, c.CollegeName,
         m.MajorID, m.MajorName, DATE(o.IssuedAt);

-- 6. FR10 / BR04-06. ItemType and ItemID together identify a queue entry.
CREATE OR REPLACE SQL SECURITY INVOKER VIEW vw_verification_queue AS
SELECT q.ItemType, q.ItemID, a.ApplicationID, a.ApplicantID, a.AssignedAdminID,
       y.AcademicYear, q.ItemName, q.UploadedAt, q.VerificationStatus
FROM (
    SELECT 'Document' AS ItemType, DocumentID AS ItemID, ApplicationID,
           DocumentType AS ItemName, UploadedAt, VerificationStatus
    FROM supporting_document WHERE VerificationStatus='Pending'
    UNION ALL
    SELECT 'Reference', ReferenceID, ApplicationID, FullName, NULL, VerificationStatus
    FROM applicant_reference WHERE VerificationStatus='Pending'
) q
JOIN application a ON a.ApplicationID=q.ApplicationID
JOIN admission_period y ON y.AdmissionPeriodID=a.AdmissionPeriodID
WHERE a.SubmittedAt IS NOT NULL AND a.Status IN ('Submitted','UnderReview');

-- 7. FR09 / BR18-19,28. All approvals, with outcome and quality filters.
CREATE OR REPLACE SQL SECURITY INVOKER VIEW vw_discount_distribution AS
SELECT AdmissionPeriodID, AcademicYear, CollegeID, CollegeName,
       SelectedMajorID AS MajorID, SelectedMajorName AS MajorName, DATE(ApprovedAt) AS ApprovalDate,
       MeritScholarshipID, MeritScholarshipName, ApprovedDiscountPercent,
       OfferStatus, DiscountCheckStatus, COUNT(*) AS OfferCount
FROM vw_admission_offer_summary
GROUP BY AdmissionPeriodID, AcademicYear, CollegeID, CollegeName, SelectedMajorID,
         SelectedMajorName, DATE(ApprovedAt), MeritScholarshipID, MeritScholarshipName,
         ApprovedDiscountPercent, OfferStatus, DiscountCheckStatus;
