-- ScholarLink | 06_triggers.sql | MySQL 8.0.18+ / InnoDB
-- Load 01-05 (including seed history) first.
-- Install during a maintenance window: trigger DDL is not transactional.

USE scholarlink;
SET SESSION sql_mode='STRICT_TRANS_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
DELIMITER $$

-- 1. Application audit trail

-- TR01 | BR02, BR26 | Initial event matches the seed history.
DROP TRIGGER IF EXISTS trg_application_after_insert$$
CREATE TRIGGER trg_application_after_insert
AFTER INSERT ON `application`
FOR EACH ROW
BEGIN
    INSERT INTO application_status_history
        (ApplicationID,ChangedBy,OldStatus,NewStatus,ChangedAt,DecisionReason)
    VALUES (NEW.ApplicationID,NEW.LastChangedBy,NULL,NEW.Status,NEW.LastChangedAt,NULL);
END$$

-- TR02 | BR26 | SP08 and SP10 supply the decision reason.
DROP TRIGGER IF EXISTS trg_application_after_update$$
CREATE TRIGGER trg_application_after_update
AFTER UPDATE ON `application`
FOR EACH ROW
BEGIN
    IF OLD.Status <> NEW.Status THEN
        INSERT INTO application_status_history
            (ApplicationID,ChangedBy,OldStatus,NewStatus,ChangedAt,DecisionReason)
        VALUES (NEW.ApplicationID,NEW.LastChangedBy,OLD.Status,NEW.Status,NEW.LastChangedAt,NULLIF(TRIM(@scholarlink_reason),''));
    END IF;
END$$

-- 2. Application integrity
-- TR03 | BR02, BR10-12
DROP TRIGGER IF EXISTS trg_application_before_insert$$
CREATE TRIGGER trg_application_before_insert
BEFORE INSERT ON `application`
FOR EACH ROW
BEGIN
    DECLARE v_owner INT;
    IF NEW.Status<>'Draft' OR NEW.SubmittedAt IS NOT NULL OR NEW.AssignedAdminID IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Create an unassigned draft first';
    END IF;
    SELECT UserID INTO v_owner FROM applicant WHERE ApplicantID=NEW.ApplicantID FOR SHARE;
    IF NOT (v_owner <=> NEW.LastChangedBy) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expected the applicant as actor';
    END IF;
END$$

-- TR04 | BR02, BR04, BR10-12, BR26 | One current assignee per submitted application.
DROP TRIGGER IF EXISTS trg_application_before_update$$
CREATE TRIGGER trg_application_before_update
BEFORE UPDATE ON `application`
FOR EACH ROW
BEGIN
    DECLARE v_owner,v_active,v_event INT;
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID)
       OR NOT (OLD.ApplicantID <=> NEW.ApplicantID)
       OR NOT (OLD.AdmissionPeriodID <=> NEW.AdmissionPeriodID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application identity and intake are immutable';
    END IF;
    IF OLD.Status='Draft' AND NEW.Status='Submitted' THEN
        IF NEW.SubmittedAt IS NULL OR NEW.SubmittedAt<>NEW.LastChangedAt THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Submission requires a matching timestamp';
        END IF;
        SET v_active=NULL;
        SELECT u.UserID INTO v_active FROM administrator d JOIN `user` u USING(UserID)
        WHERE d.UserID=NEW.AssignedAdminID AND u.Role='Administrator'
          AND u.AccountStatus='Active' FOR SHARE;
        IF v_active IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An active administrator is required';
        END IF;
    ELSE
        IF NOT (NEW.SubmittedAt <=> OLD.SubmittedAt) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Submission time is immutable';
        END IF;
        IF NOT (OLD.AssignedAdminID <=> NEW.AssignedAdminID) THEN
            -- A handover is a separate operation, never a state transition.
            IF OLD.SubmittedAt IS NULL OR OLD.Status NOT IN ('Submitted','UnderReview','Interview') OR NEW.Status<>OLD.Status THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only reassign a submitted case in a separate update';
            END IF;
            IF EXISTS (SELECT 1 FROM interview WHERE ApplicationID=OLD.ApplicationID
                        AND Outcome IN ('Pass','Fail')) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Cannot reassign after a final interview outcome';
            END IF;
            -- Prevent reassignment after offer approval.
            IF EXISTS (
                SELECT 1
                FROM admission_offer
                WHERE ApplicationID = OLD.ApplicationID
                AND ApprovedBy IS NOT NULL
            ) THEN
                SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Cannot reassign an application after offer approval';
            END IF;
            SET v_active=NULL;
            SELECT u.UserID INTO v_active FROM administrator d JOIN `user` u USING(UserID)
            WHERE d.UserID=NEW.AssignedAdminID AND u.Role='Administrator'
              AND u.AccountStatus='Active' FOR SHARE;
            IF v_active IS NULL THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An active administrator is required';
            END IF;
        END IF;
    END IF;

    IF NEW.Status=OLD.Status THEN
        IF NOT (OLD.LastChangedAt <=> NEW.LastChangedAt)
           OR NOT (OLD.LastChangedBy <=> NEW.LastChangedBy) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Keep status audit fields unchanged on reassignment';
        END IF;
    ELSE
        IF NOT (
            (OLD.Status='Draft' AND NEW.Status IN ('Submitted','Withdrawn'))
            OR (OLD.Status='Submitted' AND NEW.Status IN ('UnderReview','Withdrawn'))
            OR (OLD.Status='UnderReview' AND NEW.Status IN ('Interview','Rejected','Withdrawn'))
            OR (OLD.Status='Interview' AND NEW.Status IN ('Offered','Rejected','Withdrawn'))
        ) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid application transition';
        END IF;
        IF NEW.LastChangedAt<OLD.LastChangedAt THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Status timestamp cannot move backwards';
        END IF;
        IF NEW.Status IN ('Submitted','Withdrawn') THEN
            SELECT UserID INTO v_owner FROM applicant WHERE ApplicantID=NEW.ApplicantID FOR SHARE;
            IF NOT (v_owner <=> NEW.LastChangedBy) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expected the applicant as actor';
            END IF;
        ELSE
            IF NOT (NEW.LastChangedBy <=> OLD.AssignedAdminID) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Expected the assigned administrator as actor';
            END IF;
            SET v_active=NULL;
            SELECT u.UserID INTO v_active FROM administrator d JOIN `user` u USING(UserID)
            WHERE d.UserID=NEW.AssignedAdminID AND u.Role='Administrator'
              AND u.AccountStatus='Active' FOR SHARE;
            IF v_active IS NULL THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An active administrator is required';
            END IF;
        END IF;
        -- SP09 and SP13 write these rows before updating the application.
        IF NEW.Status='Interview' THEN
            SELECT InterviewID INTO v_event FROM interview
            WHERE ApplicationID=OLD.ApplicationID FOR SHARE;
            IF v_event IS NULL THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Schedule an interview first';
            END IF;
        ELSEIF NEW.Status='Offered' THEN
            SELECT OfferID INTO v_event FROM admission_offer
            WHERE ApplicationID=OLD.ApplicationID AND OfferStatus='Issued'
              AND IssuedBy=NEW.LastChangedBy FOR SHARE;
            IF v_event IS NULL THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Issue the offer first';
            END IF;
        END IF;
    END IF;
END$$

-- 3. Draft profile, guardians, preferences and achievements
-- TR05 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_profile_version_before_insert$$
CREATE TRIGGER trg_profile_version_before_insert
BEFORE INSERT ON `profile_version`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR06 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_profile_version_before_update$$
CREATE TRIGGER trg_profile_version_before_update
BEFORE UPDATE ON `profile_version`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot move a row between profiles';
    END IF;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR07 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_profile_version_before_delete$$
CREATE TRIGGER trg_profile_version_before_delete
BEFORE DELETE ON `profile_version`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR08 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_guardian_version_before_insert$$
CREATE TRIGGER trg_guardian_version_before_insert
BEFORE INSERT ON `guardian_version`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_owner,v_guardian INT;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    SELECT ApplicantID INTO v_owner FROM application WHERE ApplicationID=NEW.ApplicationID FOR SHARE;
    SELECT ApplicantID INTO v_guardian FROM guardian WHERE GuardianID=NEW.GuardianID FOR SHARE;
    IF v_guardian IS NULL OR v_guardian<>v_owner THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Guardian belongs to another applicant';
    END IF;
END$$

-- TR09 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_guardian_version_before_update$$
CREATE TRIGGER trg_guardian_version_before_update
BEFORE UPDATE ON `guardian_version`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_owner,v_guardian INT;
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot move a row between profiles';
    END IF;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    SELECT ApplicantID INTO v_owner FROM application WHERE ApplicationID=NEW.ApplicationID FOR SHARE;
    SELECT ApplicantID INTO v_guardian FROM guardian WHERE GuardianID=NEW.GuardianID FOR SHARE;
    IF v_guardian IS NULL OR v_guardian<>v_owner THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Guardian belongs to another applicant';
    END IF;
END$$

-- TR10 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_guardian_version_before_delete$$
CREATE TRIGGER trg_guardian_version_before_delete
BEFORE DELETE ON `guardian_version`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR11 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_application_preference_before_insert$$
CREATE TRIGGER trg_application_preference_before_insert
BEFORE INSERT ON `application_preference`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    IF NEW.EvaluationStatus<>'Pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'New preferences must be Pending';
    END IF;
END$$

-- TR12 | BR02-03, BR06, BR09, BR20, BR27
DROP TRIGGER IF EXISTS trg_application_preference_before_update$$
CREATE TRIGGER trg_application_preference_before_update
BEFORE UPDATE ON `application_preference`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot move a row between profiles';
    END IF;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    -- BR20: after submission only one final evaluation may be recorded, never a rank or major change.
    IF NOT COALESCE((v_state='Draft' AND NEW.EvaluationStatus='Pending')
        OR (v_state='Interview' AND OLD.EvaluationStatus='Pending' AND NEW.EvaluationStatus<>'Pending'
            AND NEW.PreferenceID=OLD.PreferenceID AND NEW.MajorID=OLD.MajorID
            AND NEW.PreferenceRank=OLD.PreferenceRank
            AND EXISTS(SELECT 1 FROM interview WHERE ApplicationID=NEW.ApplicationID
                       AND Outcome='Pass' AND RecordedBy=NEW.EvaluatedBy)), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR13 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_application_preference_before_delete$$
CREATE TRIGGER trg_application_preference_before_delete
BEFORE DELETE ON `application_preference`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR14 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_academic_record_before_insert$$
CREATE TRIGGER trg_academic_record_before_insert
BEFORE INSERT ON `academic_record`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR15 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_academic_record_before_update$$
CREATE TRIGGER trg_academic_record_before_update
BEFORE UPDATE ON `academic_record`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot move a row between profiles';
    END IF;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR16 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_academic_record_before_delete$$
CREATE TRIGGER trg_academic_record_before_delete
BEFORE DELETE ON `academic_record`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR17 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_extracurricular_activity_before_insert$$
CREATE TRIGGER trg_extracurricular_activity_before_insert
BEFORE INSERT ON `extracurricular_activity`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR18 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_extracurricular_activity_before_update$$
CREATE TRIGGER trg_extracurricular_activity_before_update
BEFORE UPDATE ON `extracurricular_activity`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot move a row between profiles';
    END IF;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR19 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_extracurricular_activity_before_delete$$
CREATE TRIGGER trg_extracurricular_activity_before_delete
BEFORE DELETE ON `extracurricular_activity`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR20 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_award_and_honor_before_insert$$
CREATE TRIGGER trg_award_and_honor_before_insert
BEFORE INSERT ON `award_and_honor`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR21 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_award_and_honor_before_update$$
CREATE TRIGGER trg_award_and_honor_before_update
BEFORE UPDATE ON `award_and_honor`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot move a row between profiles';
    END IF;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR22 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_award_and_honor_before_delete$$
CREATE TRIGGER trg_award_and_honor_before_delete
BEFORE DELETE ON `award_and_honor`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR23 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_standardized_test_result_before_insert$$
CREATE TRIGGER trg_standardized_test_result_before_insert
BEFORE INSERT ON `standardized_test_result`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR24 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_standardized_test_result_before_update$$
CREATE TRIGGER trg_standardized_test_result_before_update
BEFORE UPDATE ON `standardized_test_result`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot move a row between profiles';
    END IF;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR25 | BR02-03, BR06, BR09, BR27
DROP TRIGGER IF EXISTS trg_standardized_test_result_before_delete$$
CREATE TRIGGER trg_standardized_test_result_before_delete
BEFORE DELETE ON `standardized_test_result`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- 4. Verification is the only permitted post-submission evidence edit.
-- TR26 | BR04-06, BR12, BR27
DROP TRIGGER IF EXISTS trg_supporting_document_before_insert$$
CREATE TRIGGER trg_supporting_document_before_insert
BEFORE INSERT ON `supporting_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    IF NEW.VerificationStatus<>'Pending' OR NEW.VerifiedBy IS NOT NULL
       OR NEW.VerifiedAt IS NOT NULL OR NEW.RejectionReason IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Draft evidence must remain pending';
    END IF;
END$$

-- TR27 | BR04-06, BR12, BR27
DROP TRIGGER IF EXISTS trg_supporting_document_before_update$$
CREATE TRIGGER trg_supporting_document_before_update
BEFORE UPDATE ON `supporting_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_admin,v_active INT;
    DECLARE v_submitted DATETIME;
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID)
       OR NOT (OLD.DocumentID <=> NEW.DocumentID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot change evidence identity or parent';
    END IF;
    SELECT Status,AssignedAdminID,SubmittedAt INTO v_state,v_admin,v_submitted
    FROM application WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF v_state='Draft' THEN
        IF NEW.VerificationStatus<>'Pending' OR NEW.VerifiedBy IS NOT NULL
           OR NEW.VerifiedAt IS NOT NULL OR NEW.RejectionReason IS NOT NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Draft evidence must remain pending';
        END IF;
    ELSE
        IF NOT (CAST(OLD.DocumentType AS BINARY) <=> CAST(NEW.DocumentType AS BINARY))
           OR NOT (CAST(OLD.OtherTypeName AS BINARY) <=> CAST(NEW.OtherTypeName AS BINARY))
           OR NOT (CAST(OLD.FileReference AS BINARY) <=> CAST(NEW.FileReference AS BINARY))
           OR NOT (CAST(OLD.UploadedAt AS BINARY) <=> CAST(NEW.UploadedAt AS BINARY)) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Submitted evidence content is immutable';
        END IF;
        IF v_state IS NULL OR v_state NOT IN ('Submitted','UnderReview')
           OR OLD.VerificationStatus<>'Pending' OR NEW.VerificationStatus NOT IN ('Verified','Rejected')
           OR NEW.VerifiedBy IS NULL OR NOT (NEW.VerifiedBy <=> v_admin)
           OR NEW.VerifiedAt IS NULL OR NEW.VerifiedAt<v_submitted OR NEW.VerifiedAt>SYSDATE() THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid verification stage, actor or timestamp';
        END IF;
        IF (NEW.VerificationStatus='Rejected' AND NOT REGEXP_LIKE(COALESCE(NEW.RejectionReason,''),'[^[:space:]]'))
           OR (NEW.VerificationStatus='Verified' AND NEW.RejectionReason IS NOT NULL) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Provide a reason only for rejection';
        END IF;
        SET v_active=NULL;
        SELECT u.UserID INTO v_active FROM administrator d JOIN `user` u USING(UserID)
        WHERE d.UserID=v_admin AND u.Role='Administrator'
          AND u.AccountStatus='Active' FOR SHARE;
        IF v_active IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An active administrator is required';
        END IF;
    END IF;
END$$

-- TR28 | BR04-06, BR12, BR27
DROP TRIGGER IF EXISTS trg_supporting_document_before_delete$$
CREATE TRIGGER trg_supporting_document_before_delete
BEFORE DELETE ON `supporting_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR29 | BR04-06, BR12, BR27
DROP TRIGGER IF EXISTS trg_applicant_reference_before_insert$$
CREATE TRIGGER trg_applicant_reference_before_insert
BEFORE INSERT ON `applicant_reference`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=NEW.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    IF NEW.VerificationStatus<>'Pending' OR NEW.VerifiedBy IS NOT NULL
       OR NEW.VerifiedAt IS NOT NULL OR NEW.RejectionReason IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Draft evidence must remain pending';
    END IF;
END$$

-- TR30 | BR04-06, BR12, BR27
DROP TRIGGER IF EXISTS trg_applicant_reference_before_update$$
CREATE TRIGGER trg_applicant_reference_before_update
BEFORE UPDATE ON `applicant_reference`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_admin,v_active INT;
    DECLARE v_submitted DATETIME;
    IF NOT (OLD.ApplicationID <=> NEW.ApplicationID)
       OR NOT (OLD.ReferenceID <=> NEW.ReferenceID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot change evidence identity or parent';
    END IF;
    SELECT Status,AssignedAdminID,SubmittedAt INTO v_state,v_admin,v_submitted
    FROM application WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF v_state='Draft' THEN
        IF NEW.VerificationStatus<>'Pending' OR NEW.VerifiedBy IS NOT NULL
           OR NEW.VerifiedAt IS NOT NULL OR NEW.RejectionReason IS NOT NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Draft evidence must remain pending';
        END IF;
    ELSE
        IF NOT (CAST(OLD.FullName AS BINARY) <=> CAST(NEW.FullName AS BINARY))
           OR NOT (CAST(OLD.Organization AS BINARY) <=> CAST(NEW.Organization AS BINARY))
           OR NOT (CAST(OLD.Position AS BINARY) <=> CAST(NEW.Position AS BINARY))
           OR NOT (CAST(OLD.Relationship AS BINARY) <=> CAST(NEW.Relationship AS BINARY))
           OR NOT (CAST(OLD.Email AS BINARY) <=> CAST(NEW.Email AS BINARY))
           OR NOT (CAST(OLD.PhoneNumber AS BINARY) <=> CAST(NEW.PhoneNumber AS BINARY)) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Submitted evidence content is immutable';
        END IF;
        IF v_state IS NULL OR v_state NOT IN ('Submitted','UnderReview')
           OR OLD.VerificationStatus<>'Pending' OR NEW.VerificationStatus NOT IN ('Verified','Rejected')
           OR NEW.VerifiedBy IS NULL OR NOT (NEW.VerifiedBy <=> v_admin)
           OR NEW.VerifiedAt IS NULL OR NEW.VerifiedAt<v_submitted OR NEW.VerifiedAt>SYSDATE() THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid verification stage, actor or timestamp';
        END IF;
        IF (NEW.VerificationStatus='Rejected' AND NOT REGEXP_LIKE(COALESCE(NEW.RejectionReason,''),'[^[:space:]]'))
           OR (NEW.VerificationStatus='Verified' AND NEW.RejectionReason IS NOT NULL) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Provide a reason only for rejection';
        END IF;
        SET v_active=NULL;
        SELECT u.UserID INTO v_active FROM administrator d JOIN `user` u USING(UserID)
        WHERE d.UserID=v_admin AND u.Role='Administrator'
          AND u.AccountStatus='Active' FOR SHARE;
        IF v_active IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'An active administrator is required';
        END IF;
    END IF;
END$$

-- TR31 | BR04-06, BR12, BR27
DROP TRIGGER IF EXISTS trg_applicant_reference_before_delete$$
CREATE TRIGGER trg_applicant_reference_before_delete
BEFORE DELETE ON `applicant_reference`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=OLD.ApplicationID FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- 5. Link endpoints must share an editable profile. Check both sides of UPDATE.
-- TR32 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_academic_document_before_insert$$
CREATE TRIGGER trg_academic_document_before_insert
BEFORE INSERT ON `academic_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM academic_record WHERE AcademicRecordID=NEW.AcademicRecordID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=NEW.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR33 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_academic_document_before_update$$
CREATE TRIGGER trg_academic_document_before_update
BEFORE UPDATE ON `academic_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM academic_record WHERE AcademicRecordID=OLD.AcademicRecordID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=OLD.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM academic_record WHERE AcademicRecordID=NEW.AcademicRecordID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=NEW.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR34 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_academic_document_before_delete$$
CREATE TRIGGER trg_academic_document_before_delete
BEFORE DELETE ON `academic_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM academic_record WHERE AcademicRecordID=OLD.AcademicRecordID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=OLD.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR35 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_activity_document_before_insert$$
CREATE TRIGGER trg_activity_document_before_insert
BEFORE INSERT ON `activity_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM extracurricular_activity WHERE ActivityID=NEW.ActivityID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=NEW.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR36 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_activity_document_before_update$$
CREATE TRIGGER trg_activity_document_before_update
BEFORE UPDATE ON `activity_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM extracurricular_activity WHERE ActivityID=OLD.ActivityID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=OLD.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM extracurricular_activity WHERE ActivityID=NEW.ActivityID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=NEW.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR37 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_activity_document_before_delete$$
CREATE TRIGGER trg_activity_document_before_delete
BEFORE DELETE ON `activity_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM extracurricular_activity WHERE ActivityID=OLD.ActivityID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=OLD.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR38 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_award_document_before_insert$$
CREATE TRIGGER trg_award_document_before_insert
BEFORE INSERT ON `award_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM award_and_honor WHERE AwardID=NEW.AwardID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=NEW.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR39 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_award_document_before_update$$
CREATE TRIGGER trg_award_document_before_update
BEFORE UPDATE ON `award_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM award_and_honor WHERE AwardID=OLD.AwardID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=OLD.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM award_and_honor WHERE AwardID=NEW.AwardID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=NEW.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR40 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_award_document_before_delete$$
CREATE TRIGGER trg_award_document_before_delete
BEFORE DELETE ON `award_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM award_and_honor WHERE AwardID=OLD.AwardID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=OLD.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR41 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_test_result_document_before_insert$$
CREATE TRIGGER trg_test_result_document_before_insert
BEFORE INSERT ON `test_result_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM standardized_test_result WHERE TestResultID=NEW.TestResultID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=NEW.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR42 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_test_result_document_before_update$$
CREATE TRIGGER trg_test_result_document_before_update
BEFORE UPDATE ON `test_result_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM standardized_test_result WHERE TestResultID=OLD.TestResultID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=OLD.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM standardized_test_result WHERE TestResultID=NEW.TestResultID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=NEW.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- TR43 | BR05-06, BR27
DROP TRIGGER IF EXISTS trg_test_result_document_before_delete$$
CREATE TRIGGER trg_test_result_document_before_delete
BEFORE DELETE ON `test_result_document`
FOR EACH ROW
BEGIN
    DECLARE v_state VARCHAR(24);
    DECLARE v_app,v_doc INT;
    SET v_app=NULL;
    SET v_doc=NULL;
    SELECT ApplicationID INTO v_app FROM standardized_test_result WHERE TestResultID=OLD.TestResultID FOR SHARE;
    SELECT ApplicationID INTO v_doc FROM supporting_document WHERE DocumentID=OLD.DocumentID FOR SHARE;
    IF v_app IS NULL OR v_doc IS NULL OR v_app<>v_doc THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Evidence endpoints must belong to the same application';
    END IF;
    SET v_state=NULL;
    SELECT Status INTO v_state FROM application
    WHERE ApplicationID=v_app FOR UPDATE;
    IF NOT (v_state <=> 'Draft') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Application is not editable';
    END IF;
END$$

-- 6. Protect shared master data used in historical decisions.
-- TR44 | BR02-03, BR06, BR27
DROP TRIGGER IF EXISTS trg_guardian_before_update$$
CREATE TRIGGER trg_guardian_before_update
BEFORE UPDATE ON `guardian`
FOR EACH ROW
BEGIN
    DECLARE v_hit INT;
    IF NOT (OLD.ApplicantID <=> NEW.ApplicantID)
       OR NOT (OLD.GuardianType <=> NEW.GuardianType) THEN
        SELECT a.ApplicationID INTO v_hit FROM guardian_version g
        JOIN application a ON a.ApplicationID=g.ApplicationID
        WHERE g.GuardianID=OLD.GuardianID AND a.SubmittedAt IS NOT NULL
        LIMIT 1 FOR SHARE;
        IF v_hit IS NOT NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot change guardian ownership or type after submission';
        END IF;
    END IF;
END$$

-- TR45 | BR07, BR20-21, BR27
DROP TRIGGER IF EXISTS trg_major_before_update$$
CREATE TRIGGER trg_major_before_update
BEFORE UPDATE ON `major`
FOR EACH ROW
BEGIN
    DECLARE v_hit INT;
    IF NOT (OLD.CollegeID <=> NEW.CollegeID) THEN
        SELECT a.ApplicationID INTO v_hit FROM application_preference p
        JOIN application a ON a.ApplicationID=p.ApplicationID
        WHERE p.MajorID=OLD.MajorID AND a.SubmittedAt IS NOT NULL
        LIMIT 1 FOR SHARE;
        IF v_hit IS NOT NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot move a major referenced by a submitted application';
        END IF;
    END IF;
END$$

-- TR46 | BR14, BR19, BR21, BR27
DROP TRIGGER IF EXISTS trg_scholarship_before_update$$
CREATE TRIGGER trg_scholarship_before_update
BEFORE UPDATE ON `scholarship`
FOR EACH ROW
BEGIN
    DECLARE v_hit INT;
    IF (NOT (OLD.RuleCode <=> NEW.RuleCode) OR NOT (OLD.Category <=> NEW.Category)
       OR NOT (OLD.DiscountPercent <=> NEW.DiscountPercent)
       OR NOT (OLD.EligibilityScope <=> NEW.EligibilityScope)
       OR NOT (OLD.EligibilityCriteria <=> NEW.EligibilityCriteria)
       OR NOT (OLD.CapacityMode <=> NEW.CapacityMode) OR NOT (OLD.Status <=> NEW.Status))
       AND EXISTS (SELECT 1 FROM scholarship_award w JOIN admission_offer o USING(OfferID)
          JOIN application a USING(ApplicationID)
          WHERE w.ScholarshipID=OLD.ScholarshipID AND o.OfferStatus='Approved' AND a.Status='Interview') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Pending approved offer: create a separate configuration instead';
    END IF;
    IF OLD.CapacityMode<>NEW.CapacityMode AND EXISTS (
        SELECT 1 FROM scholarship_slot WHERE ScholarshipID=OLD.ScholarshipID
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Cannot change capacity mode with existing allocations';
    END IF;
    IF NOT (OLD.Category <=> NEW.Category)
       OR NOT (OLD.RuleCode <=> NEW.RuleCode)
       OR NOT (OLD.CapacityMode <=> NEW.CapacityMode) THEN
        SELECT w.ScholarshipAwardID INTO v_hit FROM scholarship_award w
        WHERE w.ScholarshipID=OLD.ScholarshipID
        LIMIT 1 FOR SHARE;
        IF v_hit IS NOT NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Create a new configuration to change rule, category or capacity mode after award';
        END IF;
    END IF;
END$$

DELIMITER ;
