-- Select the seeded core database in MySQL Workbench first.
-- Read-only validation queries for an owner or other authorized account.
SELECT VERSION() AS mysql_version, DATABASE() AS selected_schema;
SELECT OldStatus, NewStatus, ChangedAt
FROM application_status_history WHERE ApplicationID=700 ORDER BY ChangedAt,HistoryID;
SELECT AcademicYear,SUM(TotalIssuedOffers) AS Issued,SUM(AcceptedOffers) AS Accepted,
       ROUND(100.0*SUM(AcceptedOffers)/NULLIF(SUM(TotalIssuedOffers),0),2) AS RatePct
FROM rpt_acceptance_rate GROUP BY AcademicYear ORDER BY AcademicYear;
WITH annual AS (
  SELECT AcademicYear, SUM(TotalSubmittedApplications) AS n
  FROM rpt_admission_statistics GROUP BY AcademicYear
)
SELECT AcademicYear, n,
       SUM(n) OVER (ORDER BY AcademicYear ROWS UNBOUNDED PRECEDING) AS running_total
FROM annual ORDER BY AcademicYear;
SELECT OfferStatus, COUNT(*) AS n FROM admission_offer GROUP BY OfferStatus;
SELECT Status, COUNT(*) AS n FROM application GROUP BY Status;
