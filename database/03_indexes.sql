-- Secondary indexes for common queries. PK, UNIQUE and FK columns are already indexed by InnoDB.
USE scholarlink;

-- Review queue: applications of one period by status, oldest first
CREATE INDEX idx_application_period_status ON application (AdmissionPeriodID, Status, SubmittedAt);
-- An administrator's work list
CREATE INDEX idx_application_admin_status ON application (AssignedAdminID, Status);
-- Status timeline of one application
CREATE INDEX idx_history_app_time ON application_status_history (ApplicationID, ChangedAt);
-- Issued offers close to their deadline
CREATE INDEX idx_offer_status_deadline ON admission_offer (OfferStatus, ResponseDeadline);
-- Verification queues
CREATE INDEX idx_document_verification ON supporting_document (VerificationStatus, UploadedAt);
CREATE INDEX idx_reference_verification ON applicant_reference (VerificationStatus, ApplicationID);
-- Upcoming interviews
CREATE INDEX idx_interview_scheduled ON interview (ScheduledFor);
-- Scholarship filtering and user search by name
CREATE INDEX idx_scholarship_status_category ON scholarship (Status, Category);
CREATE INDEX idx_user_fullname ON `user` (FullName);