-- ScholarLink | MySQL 8.0.18+
-- Run after 01-07 with SELECT access to the four rpt_ views from 07_security.sql.
-- Select the target schema first. For the standard group installation, use USE scholarlink;
-- The web installer creates a separate schema. Select it to report on live web data.
-- This file reads aggregates only. It neither installs nor depends on 08_portal.sql.

-- Optional filters. NULL includes all values. Examples refer to the group seed.
-- Single annual admission period; capacity is shared within each college/intake.
SET @period_id  = NULL;  -- 4 selects intake 2027-2028, 3 selects 2026-2027.
SET @college_id = NULL;  -- 2 selects Engineering and Computer Science.
SET @major_id   = NULL;  -- 4 selects Computer Science. Does not restrict shared slots.
SET @merit_id   = NULL;  -- NULL all, 0 no merit, positive = selected merit ID (offer cohorts only).
SET @date_from = NULL;  -- Inclusive start date; day = same start/end, month = first/last day.
SET @date_to   = NULL;  -- Inclusive end date. Applies to SubmittedAt, ApprovedAt or IssuedAt as labelled.
SET @slot_scholarship_id = NULL;  -- ScholarshipID for report 7 only, e.g. 1 or 2.
SET @trend_end  = NULL;  -- Last day for report 2, e.g. '2026-12-20'. NULL uses latest activity.

-- 1. Intake overview. Aggregate each source before joining to avoid multiplying totals.
-- Applications use the first choice. Offers use the selected major, which may differ.
-- Acceptance is the current number accepted divided by ALL issued offers in the selected cohort.
-- Merit filter applies to offer cohorts only; applications keep their full selected submission cohort.
WITH applications AS (
    SELECT AdmissionPeriodID, AcademicYear,
           SUM(TotalSubmittedApplications) AS Applications,
           SUM(SubmittedStatusCount + UnderReviewCount) AS ReviewQueue
    FROM rpt_admission_statistics
    WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
      AND (@college_id IS NULL OR CollegeID = @college_id)
      AND (@major_id IS NULL OR MajorID = @major_id)
      AND (@date_from IS NULL OR SubmissionDate >= @date_from)
      AND (@date_to IS NULL OR SubmissionDate <= @date_to)
    GROUP BY AdmissionPeriodID, AcademicYear
),
offers AS (
    SELECT AdmissionPeriodID, AcademicYear,
           SUM(TotalIssuedOffers) AS Issued,
           SUM(AcceptedOffers) AS Accepted,
           SUM(PendingOffers) AS AwaitingResponse
    FROM rpt_acceptance_rate
    WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
      AND (@college_id IS NULL OR CollegeID = @college_id)
      AND (@major_id IS NULL OR MajorID = @major_id)
      AND (@date_from IS NULL OR IssueDate >= @date_from)
      AND (@date_to IS NULL OR IssueDate <= @date_to)
      AND (@merit_id IS NULL OR (@merit_id=0 AND MeritScholarshipID IS NULL) OR MeritScholarshipID=@merit_id)
    GROUP BY AdmissionPeriodID, AcademicYear
),
intakes AS (
    SELECT AdmissionPeriodID, AcademicYear FROM applications
    UNION
    SELECT AdmissionPeriodID, AcademicYear FROM offers
)
SELECT i.AdmissionPeriodID, i.AcademicYear,
       COALESCE(a.Applications, 0) AS Applications,
       COALESCE(a.ReviewQueue, 0) AS ReviewQueue,
       COALESCE(o.Issued, 0) AS OffersIssued,
       COALESCE(o.Accepted, 0) AS OffersAccepted,
       COALESCE(o.AwaitingResponse, 0) AS AwaitingResponse,
       ROUND(100.0 * o.Accepted / NULLIF(o.Issued, 0), 2) AS AcceptancePct
FROM intakes i
LEFT JOIN applications a USING (AdmissionPeriodID, AcademicYear)
LEFT JOIN offers o USING (AdmissionPeriodID, AcademicYear)
ORDER BY i.AcademicYear, i.AdmissionPeriodID;

-- 2. Activity over 14 days, 12 Monday-based weeks, 12 months and 3 calendar years.
-- Retain empty dates and offer-only dates. Each frequency covers the same events.
-- Read the frequencies separately. Each cumulative total starts at its first bucket.
-- The last bucket ends on the selected day. Outcomes reflect their current status.
-- Application activity uses submission dates; approvals use approval dates; issued/current accepted use issue dates.
-- Calendar-year trend is not an academic-year cohort: @period_id provides the academic-year filter.
WITH RECURSIVE seq (n) AS (
    SELECT 0
    UNION ALL
    SELECT n + 1 FROM seq WHERE n < 13
),
activity AS (
    SELECT SubmissionDate AS ActivityDate, TotalSubmittedApplications AS Applications,
           0 AS Approvals, 0 AS Issued, 0 AS Accepted
    FROM rpt_admission_statistics
    WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
      AND (@college_id IS NULL OR CollegeID = @college_id)
      AND (@major_id IS NULL OR MajorID = @major_id)
      AND (@date_from IS NULL OR SubmissionDate >= @date_from)
      AND (@date_to IS NULL OR SubmissionDate <= @date_to)

    UNION ALL

    SELECT ApprovalDate, 0, OfferCount, 0, 0
    FROM rpt_discount_distribution
    WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
      AND (@college_id IS NULL OR CollegeID = @college_id)
      AND (@major_id IS NULL OR MajorID = @major_id)
      AND (@date_from IS NULL OR ApprovalDate >= @date_from)
      AND (@date_to IS NULL OR ApprovalDate <= @date_to)
      AND (@merit_id IS NULL OR (@merit_id=0 AND MeritScholarshipID IS NULL) OR MeritScholarshipID=@merit_id)

    UNION ALL

    SELECT IssueDate, 0, 0, TotalIssuedOffers, AcceptedOffers
    FROM rpt_acceptance_rate
    WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
      AND (@college_id IS NULL OR CollegeID = @college_id)
      AND (@major_id IS NULL OR MajorID = @major_id)
      AND (@date_from IS NULL OR IssueDate >= @date_from)
      AND (@date_to IS NULL OR IssueDate <= @date_to)
      AND (@merit_id IS NULL OR (@merit_id=0 AND MeritScholarshipID IS NULL) OR MeritScholarshipID=@merit_id)
),
daily AS (
    SELECT ActivityDate, SUM(Applications) AS Applications,
           SUM(Approvals) AS Approvals, SUM(Issued) AS Issued, SUM(Accepted) AS Accepted
    FROM activity
    GROUP BY ActivityDate
),
anchor_day AS (
    SELECT COALESCE(CAST(@trend_end AS DATE), CAST(@date_to AS DATE), MAX(ActivityDate), CURRENT_DATE) AS EndDay
    FROM daily
),
bucket_starts AS (
    SELECT 'Daily' AS Frequency, EndDay, DATE_SUB(EndDay, INTERVAL n DAY) AS StartDay
    FROM anchor_day CROSS JOIN seq
    UNION ALL
    SELECT 'Weekly', EndDay,
           DATE_SUB(DATE_SUB(EndDay, INTERVAL WEEKDAY(EndDay) DAY), INTERVAL n WEEK)
    FROM anchor_day CROSS JOIN seq WHERE n < 12
    UNION ALL
    SELECT 'Monthly', EndDay,
           DATE_SUB(CAST(DATE_FORMAT(EndDay, '%Y-%m-01') AS DATE), INTERVAL n MONTH)
    FROM anchor_day CROSS JOIN seq WHERE n < 12
    UNION ALL
    SELECT 'Annual', EndDay, DATE_SUB(MAKEDATE(YEAR(EndDay), 1), INTERVAL n YEAR)
    FROM anchor_day CROSS JOIN seq WHERE n < 3
),
buckets AS (
    SELECT Frequency, StartDay,
           COALESCE(
               DATE_SUB(LEAD(StartDay) OVER (PARTITION BY Frequency ORDER BY StartDay),
                        INTERVAL 1 DAY),
               EndDay
           ) AS LastDay
    FROM bucket_starts
),
totals AS (
    -- Aggregate each bucket first. MySQL 8.0.22 returns wrong values when both steps share one SELECT.
    SELECT b.Frequency, b.StartDay, b.LastDay,
           COALESCE(SUM(d.Applications), 0) AS Applications,
           COALESCE(SUM(d.Approvals), 0) AS OffersApproved,
           COALESCE(SUM(d.Issued), 0) AS OffersIssued,
           COALESCE(SUM(d.Accepted), 0) AS OffersAccepted
    FROM buckets b
    LEFT JOIN daily d ON d.ActivityDate BETWEEN b.StartDay AND b.LastDay
    GROUP BY b.Frequency, b.StartDay, b.LastDay
)
SELECT Frequency, StartDay, LastDay, Applications,
       SUM(Applications) OVER (
           PARTITION BY Frequency ORDER BY StartDay ROWS UNBOUNDED PRECEDING
       ) AS RunningApplications,
       OffersApproved, OffersIssued, OffersAccepted,
       ROUND(100.0 * OffersAccepted / NULLIF(OffersIssued, 0), 2) AS AcceptancePct
FROM totals
ORDER BY FIELD(Frequency, 'Daily', 'Weekly', 'Monthly', 'Annual'), StartDay;

-- 3. Current application status by college. Each submitted case occupies one state.
-- Drafts are excluded. These counts describe the current queue, not historical transitions.
SELECT AdmissionPeriodID, AcademicYear, CollegeID, CollegeName,
       SUM(TotalSubmittedApplications) AS Applications,
       SUM(SubmittedStatusCount) AS AwaitingReview,
       SUM(UnderReviewCount) AS UnderReview,
       SUM(InterviewCount) AS Interview,
       SUM(OfferedCount) AS Offered,
       SUM(RejectedCount) AS Rejected,
       SUM(WithdrawnCount) AS Withdrawn
FROM rpt_admission_statistics
WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
  AND (@college_id IS NULL OR CollegeID = @college_id)
  AND (@major_id IS NULL OR MajorID = @major_id)
  AND (@date_from IS NULL OR SubmissionDate >= @date_from)
  AND (@date_to IS NULL OR SubmissionDate <= @date_to)
GROUP BY AdmissionPeriodID, AcademicYear, CollegeID, CollegeName
ORDER BY AcademicYear, CollegeID;

-- 4. First-choice demand. Rank and share are calculated within each filtered intake.
WITH demand AS (
    SELECT AdmissionPeriodID, AcademicYear, CollegeName, MajorID, MajorName,
           SUM(TotalSubmittedApplications) AS FirstChoices
    FROM rpt_admission_statistics
    WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
      AND (@college_id IS NULL OR CollegeID = @college_id)
      AND (@major_id IS NULL OR MajorID = @major_id)
      AND (@date_from IS NULL OR SubmissionDate >= @date_from)
      AND (@date_to IS NULL OR SubmissionDate <= @date_to)
    GROUP BY AdmissionPeriodID, AcademicYear, CollegeName, MajorID, MajorName
)
SELECT AcademicYear, CollegeName, MajorID, MajorName, FirstChoices,
       DENSE_RANK() OVER (
           PARTITION BY AdmissionPeriodID ORDER BY FirstChoices DESC
       ) AS DemandRank,
       ROUND(100.0 * FirstChoices / NULLIF(
           SUM(FirstChoices) OVER (PARTITION BY AdmissionPeriodID), 0
       ), 2) AS SharePct
FROM demand
ORDER BY AcademicYear, DemandRank, MajorID;

-- 5. Offer outcomes by offered major and merit tier. Weight rates by issue volume.
-- Pending, accepted, declined and expired offers together equal all issued offers.
SELECT AdmissionPeriodID, AcademicYear, CollegeName, MajorID, MajorName,
       MeritScholarshipID, COALESCE(MeritScholarshipName,'No merit tier') AS MeritTier,
       SUM(TotalIssuedOffers) AS OffersIssued,
       SUM(AcceptedOffers) AS Accepted,
       SUM(DeclinedOffers) AS Declined,
       SUM(ExpiredOffers) AS Expired,
       SUM(PendingOffers) AS Pending,
       ROUND(100.0 * SUM(AcceptedOffers) / NULLIF(SUM(TotalIssuedOffers), 0), 2)
           AS AcceptancePct
FROM rpt_acceptance_rate
WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
  AND (@college_id IS NULL OR CollegeID = @college_id)
  AND (@major_id IS NULL OR MajorID = @major_id)
  AND (@date_from IS NULL OR IssueDate >= @date_from)
  AND (@date_to IS NULL OR IssueDate <= @date_to)
  AND (@merit_id IS NULL OR (@merit_id=0 AND MeritScholarshipID IS NULL) OR MeritScholarshipID=@merit_id)
GROUP BY AdmissionPeriodID, AcademicYear, CollegeName, MajorID, MajorName, MeritScholarshipID, MeritScholarshipName
ORDER BY AcademicYear, OffersIssued DESC, MajorID, MeritScholarshipID;

-- 6. Approved tuition coverage by merit tier and final percentage.
-- Each offer counts once even if several encouragement awards are combined.
-- A missing merit tier can still include a subsidy or encouragement scholarship.
SELECT AdmissionPeriodID, AcademicYear, MeritScholarshipID,
       COALESCE(MeritScholarshipName, 'No merit tier') AS MeritTier,
       ApprovedDiscountPercent AS TuitionCoveragePct,
       SUM(OfferCount) AS ApprovedOffers,
       SUM(CASE WHEN OfferStatus = 'Accepted' THEN OfferCount ELSE 0 END) AS AcceptedOffers,
       SUM(CASE WHEN DiscountCheckStatus <> 'Valid' THEN OfferCount ELSE 0 END) AS NeedsCheck,
       ROUND(100.0 * SUM(OfferCount) / NULLIF(
           SUM(SUM(OfferCount)) OVER (PARTITION BY AdmissionPeriodID), 0
       ), 2) AS ShareOfApprovalsPct
FROM rpt_discount_distribution
WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
  AND (@college_id IS NULL OR CollegeID = @college_id)
  AND (@major_id IS NULL OR MajorID = @major_id)
  AND (@date_from IS NULL OR ApprovalDate >= @date_from)
  AND (@date_to IS NULL OR ApprovalDate <= @date_to)
  AND (@merit_id IS NULL OR (@merit_id=0 AND MeritScholarshipID IS NULL) OR MeritScholarshipID=@merit_id)
GROUP BY AdmissionPeriodID, AcademicYear, MeritScholarshipID,
         MeritScholarshipName, ApprovedDiscountPercent
ORDER BY AcademicYear, TuitionCoveragePct DESC, MeritTier;

-- 7. Limited scholarship capacity. Slots are shared across majors in each college/intake.
-- Reserved slots await a response. Consumed slots belong to accepted offers.
SELECT AdmissionPeriodID, AcademicYear, CollegeID, CollegeName,
       ScholarshipID, ScholarshipName, MaxSlots, ReservedSlots, ConsumedSlots,
       AvailableSlots, CommitmentRate AS CommittedPct,
       ROUND(100.0 * ConsumedSlots / NULLIF(MaxSlots, 0), 2) AS UsedPct
FROM rpt_scholarship_slot_availability
WHERE (@period_id IS NULL OR AdmissionPeriodID = @period_id)
  AND (@college_id IS NULL OR CollegeID = @college_id)
  AND (@slot_scholarship_id IS NULL OR ScholarshipID = @slot_scholarship_id)
ORDER BY AcademicYear, AvailableSlots, CollegeID, ScholarshipID;
