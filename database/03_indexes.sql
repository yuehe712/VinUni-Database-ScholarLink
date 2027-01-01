USE scholarlink;

-- Application review queue: filter by admission period and status,
-- then sort by submission time.
CREATE INDEX idx_application_period_status
    ON application (AdmissionPeriodID, Status, SubmittedAt);

-- Administrator work queue: find applications assigned to an admin by status.
CREATE INDEX idx_application_admin_status
    ON application (AssignedAdminID, Status);

-- Application status history: retrieve one application's timeline chronologically.
CREATE INDEX idx_history_app_time
    ON application_status_history (ApplicationID, ChangedAt);

-- Admission offers: find offers by status and response deadline.
CREATE INDEX idx_offer_status_deadline
    ON admission_offer (OfferStatus, ResponseDeadline);

-- Supporting-document verification queue.
CREATE INDEX idx_document_verification
    ON supporting_document (VerificationStatus, UploadedAt);

-- Pending documents joined with applications under review (Q4 in 09):
-- covers the join column, so document rows are not read from the table.
CREATE INDEX idx_document_status_app
    ON supporting_document (VerificationStatus, ApplicationID);

-- No index starts with application.Status, so the optimizer needs a histogram
-- to estimate Q4. Repeat this statement after large changes in the data.
ANALYZE TABLE application UPDATE HISTOGRAM ON Status WITH 8 BUCKETS;

-- Applicant-reference verification queue, grouped by application.
CREATE INDEX idx_reference_verification
    ON applicant_reference (VerificationStatus, ApplicationID);

-- Upcoming interviews: ScheduledFor is the interview date/time;
-- ScheduledAt records when the interview was scheduled.
CREATE INDEX idx_interview_scheduled
    ON interview (ScheduledFor);

-- Scholarship filtering by status and category.
CREATE INDEX idx_scholarship_status_category
    ON scholarship (Status, Category);

-- User lookup by full name.
CREATE INDEX idx_user_fullname
    ON `user` (FullName);

-- Password reset token lookup by user and expiration.
CREATE INDEX idx_reset_user_expiry
    ON password_reset_token (UserID, ExpiresAt);

-- Security event history by user and timestamp.
CREATE INDEX idx_event_user_time
    ON security_event_log (UserID, CreatedAt);

-- Security event filtering by type and timestamp.
CREATE INDEX idx_event_type_time
    ON security_event_log (EventType, CreatedAt);
