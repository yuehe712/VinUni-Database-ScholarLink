-- NFR06 | Execution plans for the same queries without and with the indexes of 03_indexes.sql.
-- No row is changed. Select the intended schema first, for example: USE scholarlink;
-- Requires MySQL 8.0.18+ and SELECT on the base tables (group installation: owner or DBA account).
-- "Without" hides the index from the optimizer with IGNORE INDEX; no index is dropped.
-- Compare the access type, the rows read and "actual time" (milliseconds, first row..last row).
-- Run the file twice and compare the second run, so both plans read from memory.

SET @staff_id=7;
SET @period_id=4;
SET @as_of='2027-01-12 00:00:00';

-- Fresh statistics, so the optimizer compares real row counts.
ANALYZE LOCAL TABLE application, admission_offer, supporting_document, application_status_history;

-- Q1: assigned cases of one administrator that still need review.
EXPLAIN ANALYZE SELECT ApplicationID,Status,SubmittedAt
FROM application IGNORE INDEX (idx_application_admin_status)
WHERE AssignedAdminID=@staff_id AND Status IN ('Submitted','UnderReview');
EXPLAIN ANALYZE SELECT ApplicationID,Status,SubmittedAt
FROM application
WHERE AssignedAdminID=@staff_id AND Status IN ('Submitted','UnderReview');

-- Q2: applications of one intake and status in submission order.
EXPLAIN ANALYZE SELECT ApplicationID,SubmittedAt
FROM application IGNORE INDEX (idx_application_period_status)
WHERE AdmissionPeriodID=@period_id AND Status='Submitted' ORDER BY SubmittedAt;
EXPLAIN ANALYZE SELECT ApplicationID,SubmittedAt
FROM application
WHERE AdmissionPeriodID=@period_id AND Status='Submitted' ORDER BY SubmittedAt;

-- Q3: issued offers whose response deadline has passed (expiry worker).
EXPLAIN ANALYZE SELECT OfferID,ResponseDeadline
FROM admission_offer IGNORE INDEX (idx_offer_status_deadline)
WHERE OfferStatus='Issued' AND ResponseDeadline<=@as_of;
EXPLAIN ANALYZE SELECT OfferID,ResponseDeadline
FROM admission_offer
WHERE OfferStatus='Issued' AND ResponseDeadline<=@as_of;

-- Q4: pending documents, joined with their application. Both plans use the histogram of 03_indexes.sql.
EXPLAIN ANALYZE SELECT d.DocumentID,d.ApplicationID,a.AssignedAdminID
FROM supporting_document d IGNORE INDEX (idx_document_verification, idx_document_status_app)
JOIN application a USING(ApplicationID)
WHERE d.VerificationStatus='Pending' AND a.Status IN ('Submitted','UnderReview');
EXPLAIN ANALYZE SELECT d.DocumentID,d.ApplicationID,a.AssignedAdminID
FROM supporting_document d
JOIN application a USING(ApplicationID)
WHERE d.VerificationStatus='Pending' AND a.Status IN ('Submitted','UnderReview');

-- Q5: timeline of one application.
EXPLAIN ANALYZE SELECT NewStatus,ChangedAt
FROM application_status_history IGNORE INDEX (idx_history_app_time)
WHERE ApplicationID=700 ORDER BY ChangedAt;
EXPLAIN ANALYZE SELECT NewStatus,ChangedAt
FROM application_status_history
WHERE ApplicationID=700 ORDER BY ChangedAt;
