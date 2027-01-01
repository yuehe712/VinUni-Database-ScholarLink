-- ScholarLink | MySQL 8.0.18+ / InnoDB | Install after 01-04, before 06-07.
-- Run as a dedicated least-privilege routine owner. Reapply EXECUTE grants after reinstall.
-- Each CALL owns its transaction. Do not call inside another transaction.
-- Set Vietnam local time on every workflow connection; SYSDATE() must use real wall-clock time.
-- Do not start MySQL with --sysdate-is-now; retry deadlocks at the service boundary.

USE scholarlink;
SET SESSION sql_mode='STRICT_TRANS_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
DELIMITER $$

-- SP01 | BR01
-- New applicants use the generated UserID as ApplicantID. Existing IDs remain independent.
-- Supply a salted password hash from the service, never plaintext.
DROP PROCEDURE IF EXISTS sp_create_account$$
CREATE PROCEDURE sp_create_account(
    IN p_actor INT,
    IN p_role VARCHAR(24),
    IN p_name VARCHAR(120),
    IN p_email VARCHAR(255),
    IN p_hash VARCHAR(255),
    IN p_employee VARCHAR(20)
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    IF NOT COALESCE((p_role IN ('Applicant','Administrator') AND TRIM(p_name)<>'' AND TRIM(p_hash)<>'' AND TRIM(p_email)<>''), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid account inputs';
    END IF;
    IF LEFT(BINARY p_hash,10) <> BINARY '$argon2id$' OR CHAR_LENGTH(p_hash)<40 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected encoded Argon2id hash';
    END IF;
    IF p_role='Administrator' THEN
        SET v_user = NULL;
        SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
        WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
        IF v_user IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
        END IF;
        IF NOT COALESCE((TRIM(p_employee)<>''), FALSE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Employee ID required';
        END IF;
    ELSEIF p_employee IS NOT NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Applicant cannot have an employee ID';
    END IF;
    INSERT INTO `user`(Email,FullName,PasswordHash,Role) VALUES(TRIM(p_email),TRIM(p_name),p_hash,p_role);
    SET v_user=LAST_INSERT_ID();
    IF p_role='Applicant' THEN
        INSERT INTO applicant(UserID,ApplicantID) VALUES(v_user,v_user);
    ELSE
        INSERT INTO administrator(UserID,EmployeeID) VALUES(v_user,TRIM(p_employee));
    END IF;
    SET @scholarlink_reason = NULL;
    COMMIT;
    SELECT v_user AS UserID, IF(p_role='Applicant',v_user,NULL) AS ApplicantID;
END$$

-- SP02 | BR02, BR09
DROP PROCEDURE IF EXISTS sp_create_application$$
CREATE PROCEDURE sp_create_application(
    IN p_actor INT,
    IN p_period INT
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_owner INT;
    DECLARE v_app INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT a.ApplicantID INTO v_owner FROM applicant a JOIN `user` u ON u.UserID=a.UserID
    WHERE a.UserID=p_actor AND u.Role='Applicant' AND u.AccountStatus='Active' FOR SHARE;
    IF v_owner IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active applicant required';
    END IF;
    INSERT INTO application(ApplicantID,AdmissionPeriodID,LastChangedBy)
    VALUES(v_owner,p_period,p_actor);
    SET v_app=LAST_INSERT_ID();
    INSERT INTO profile_version(ApplicationID,SubmittedName,SubmittedEmail)
    SELECT v_app,FullName,Email FROM `user` WHERE UserID=p_actor;
    SET @scholarlink_reason = NULL;
    COMMIT;
    SELECT v_app AS ApplicationID;
END$$

-- SP03 | BR03-06, BR08-10, BR12, BR24
DROP PROCEDURE IF EXISTS sp_submit_application$$
CREATE PROCEDURE sp_submit_application(
    IN p_actor INT,
    IN p_app INT
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_owner INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE v_name,v_email,v_phone,v_gender VARCHAR(255);
    DECLARE v_essay LONGTEXT;
    DECLARE v_n,v_primary,v_bad,v_rank,v_valid,v_gate INT;
    DECLARE v_open,v_close DATE;
    DECLARE v_submitted_at DATETIME;
    DECLARE v_cv,v_identity INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SELECT a.ApplicantID INTO v_owner FROM applicant a JOIN `user` u ON u.UserID=a.UserID
    WHERE a.UserID=p_actor AND u.Role='Applicant' AND u.AccountStatus='Active' FOR SHARE;
    IF v_owner IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active applicant required';
    END IF;
    IF NOT COALESCE((v_owner=v_applicant AND v_state IN ('Draft')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM applicant WHERE UserID=p_actor
        AND IdentityNumberEncrypted IS NOT NULL AND IdentityNumberLookupHMAC IS NOT NULL) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Supply your protected identification first';
    END IF;
    SELECT u.FullName,u.Email,p.PhoneNumber,p.Gender,p.PersonalEssay
    INTO v_name,v_email,v_phone,v_gender,v_essay FROM profile_version p
    JOIN `user` u ON u.UserID=p_actor WHERE p.ApplicationID=p_app FOR UPDATE;
    IF NOT COALESCE((TRIM(v_name)<>'' AND v_email LIKE '%_@_%._%' AND TRIM(v_phone)<>'' AND v_gender IS NOT NULL), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Complete name, email, phone and gender first';
    END IF;
    SET v_essay=TRIM(REGEXP_REPLACE(COALESCE(v_essay,''),'[[:space:]]+',' '));
    IF v_essay='' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Personal essay required';
    END IF;
    IF CHAR_LENGTH(v_essay)-CHAR_LENGTH(REPLACE(v_essay,' ',''))>=400 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Essay exceeds 400 words';
    END IF;
    SELECT COUNT(*),SUM(g.GuardianType='Primary'),
           SUM(g.ApplicantID<>v_owner OR TRIM(x.FullName)='' OR TRIM(x.PhoneNumber)=''
               OR TRIM(x.RelationshipType)='' OR (x.IsVingroupEmployee=1 AND TRIM(x.VingroupOrganization)=''))
    INTO v_n,v_primary,v_bad FROM guardian_version x JOIN guardian g USING(GuardianID)
    WHERE x.ApplicationID=p_app;
    IF NOT COALESCE((v_n BETWEEN 1 AND 2 AND v_primary=1 AND v_bad=0), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Check guardian ownership, primary guardian and details';
    END IF;
    -- The dates open and close an intake. A stored Closed status is an early closure by staff.
    -- Lock intake before checking programme membership; catalogue edits lock the same parent.
    SELECT OpeningDate,ClosingDate INTO v_open,v_close FROM admission_period
    WHERE AdmissionPeriodID=v_period AND Status<>'Closed' FOR SHARE;
    IF v_open IS NULL OR v_close IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Intake is not open';
    END IF;
    SELECT COUNT(*),MAX(f.PreferenceRank),COUNT(m.MajorID)
    INTO v_n,v_rank,v_valid FROM application_preference f
    LEFT JOIN admission_period_major pm ON pm.MajorID=f.MajorID AND pm.AdmissionPeriodID=v_period
    LEFT JOIN major m ON m.MajorID=pm.MajorID AND m.Status='Active'
    WHERE f.ApplicationID=p_app FOR SHARE;
    IF NOT COALESCE((v_n BETWEEN 1 AND 3 AND v_rank=v_n AND v_valid=v_n), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Rank 1 to 3 available majors consecutively from 1';
    END IF;
    IF EXISTS (SELECT 1 FROM extracurricular_activity e WHERE e.ApplicationID=p_app
        AND NOT EXISTS (SELECT 1 FROM activity_document l WHERE l.ActivityID=e.ActivityID)) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Each activity needs evidence';
    END IF;
    IF EXISTS (SELECT 1 FROM academic_document l JOIN academic_record e USING(AcademicRecordID)
        JOIN supporting_document d USING(DocumentID)
        WHERE (e.ApplicationID=p_app OR d.ApplicationID=p_app) AND e.ApplicationID<>d.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cross-profile link in academic_document';
    END IF;
    IF EXISTS (SELECT 1 FROM activity_document l JOIN extracurricular_activity e USING(ActivityID)
        JOIN supporting_document d USING(DocumentID)
        WHERE (e.ApplicationID=p_app OR d.ApplicationID=p_app) AND e.ApplicationID<>d.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cross-profile link in activity_document';
    END IF;
    IF EXISTS (SELECT 1 FROM award_document l JOIN award_and_honor e USING(AwardID)
        JOIN supporting_document d USING(DocumentID)
        WHERE (e.ApplicationID=p_app OR d.ApplicationID=p_app) AND e.ApplicationID<>d.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cross-profile link in award_document';
    END IF;
    IF EXISTS (SELECT 1 FROM test_result_document l JOIN standardized_test_result e USING(TestResultID)
        JOIN supporting_document d USING(DocumentID)
        WHERE (e.ApplicationID=p_app OR d.ApplicationID=p_app) AND e.ApplicationID<>d.ApplicationID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cross-profile link in test_result_document';
    END IF;
    SELECT COALESCE(SUM(DocumentType='CV'),0),
           COALESCE(SUM(DocumentType='IdentityDocument'),0)
      INTO v_cv,v_identity FROM supporting_document WHERE ApplicationID=p_app;
    IF v_cv<>1 OR v_identity<>1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Exactly one CV and one IdentityDocument required';
    END IF;
    IF EXISTS (SELECT 1 FROM supporting_document WHERE ApplicationID=p_app
        AND (VerificationStatus<>'Pending' OR TRIM(FileReference)=''))
     OR EXISTS (SELECT 1 FROM applicant_reference WHERE ApplicationID=p_app AND VerificationStatus<>'Pending') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Draft evidence must be pending and files must be present';
    END IF;

    -- Serialize competing assignment decisions on the first administrator row.
    SELECT UserID INTO v_gate FROM administrator ORDER BY UserID LIMIT 1 FOR UPDATE;
    SET v_admin=NULL;
    SELECT d.UserID INTO v_admin FROM administrator d JOIN `user` u USING(UserID)
    WHERE u.AccountStatus='Active' AND u.Role='Administrator'
    ORDER BY (SELECT COUNT(*) FROM application a WHERE a.AssignedAdminID=d.UserID
              AND a.Status IN ('Submitted','UnderReview','Interview')), d.UserID LIMIT 1;
    IF v_gate IS NULL OR v_admin IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No active administrator';
    END IF;
    SELECT UserID INTO v_user FROM `user` WHERE UserID=v_admin AND AccountStatus='Active' FOR SHARE;
    SET v_submitted_at=SYSDATE();
    IF NOT COALESCE((v_user IS NOT NULL AND DATE(v_submitted_at) BETWEEN v_open AND v_close), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Assignment unavailable or intake closed';
    END IF;
    UPDATE profile_version SET SubmittedName=v_name,SubmittedEmail=v_email WHERE ApplicationID=p_app;
    UPDATE application SET Status='Submitted',SubmittedAt=v_submitted_at,AssignedAdminID=v_admin,
        LastChangedBy=p_actor,LastChangedAt=v_submitted_at WHERE ApplicationID=p_app;
    SET @scholarlink_reason = NULL;
    COMMIT;
    SELECT v_admin AS AssignedAdminID;
END$$

-- SP04 | BR04, BR11
DROP PROCEDURE IF EXISTS sp_withdraw_application$$
CREATE PROCEDURE sp_withdraw_application(
    IN p_actor INT,
    IN p_app INT
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_owner INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SELECT a.ApplicantID INTO v_owner FROM applicant a JOIN `user` u ON u.UserID=a.UserID
    WHERE a.UserID=p_actor AND u.Role='Applicant' AND u.AccountStatus='Active' FOR SHARE;
    IF v_owner IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active applicant required';
    END IF;
    IF NOT COALESCE((v_owner=v_applicant AND v_state IN ('Draft','Submitted','UnderReview','Interview')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    IF EXISTS (SELECT 1 FROM admission_offer WHERE ApplicationID=p_app AND IssuedAt IS NOT NULL) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Offer already issued';
    END IF;
    UPDATE application SET Status='Withdrawn', LastChangedBy=p_actor, LastChangedAt=SYSDATE()
    WHERE ApplicationID=p_app;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP05 | BR11-12
DROP PROCEDURE IF EXISTS sp_start_review$$
CREATE PROCEDURE sp_start_review(
    IN p_actor INT,
    IN p_app INT
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('Submitted')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    UPDATE application SET Status='UnderReview', LastChangedBy=p_actor, LastChangedAt=SYSDATE()
    WHERE ApplicationID=p_app;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP06 | BR04-06, BR12
DROP PROCEDURE IF EXISTS sp_verify_document$$
CREATE PROCEDURE sp_verify_document(
    IN p_actor INT,
    IN p_app INT,
    IN p_item INT,
    IN p_decision VARCHAR(16),
    IN p_reason VARCHAR(500)
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('Submitted','UnderReview')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    IF NOT COALESCE((p_decision IN ('Verified','Rejected') AND (p_decision='Verified' OR TRIM(p_reason)<>'')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Supply Verified or Rejected and a reason for rejection';
    END IF;
    UPDATE supporting_document SET VerificationStatus=p_decision, VerifiedBy=p_actor,
        VerifiedAt=SYSDATE(),RejectionReason=IF(p_decision='Rejected',TRIM(p_reason),NULL)
    WHERE DocumentID=p_item AND ApplicationID=p_app AND VerificationStatus='Pending';
    IF ROW_COUNT()<>1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No matching pending document';
    END IF;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP07 | BR04-06, BR12
DROP PROCEDURE IF EXISTS sp_verify_reference$$
CREATE PROCEDURE sp_verify_reference(
    IN p_actor INT,
    IN p_app INT,
    IN p_item INT,
    IN p_decision VARCHAR(16),
    IN p_reason VARCHAR(500)
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('Submitted','UnderReview')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    IF NOT COALESCE((p_decision IN ('Verified','Rejected') AND (p_decision='Verified' OR TRIM(p_reason)<>'')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Supply Verified or Rejected and a reason for rejection';
    END IF;
    UPDATE applicant_reference SET VerificationStatus=p_decision, VerifiedBy=p_actor,
        VerifiedAt=SYSDATE(),RejectionReason=IF(p_decision='Rejected',TRIM(p_reason),NULL)
    WHERE ReferenceID=p_item AND ApplicationID=p_app AND VerificationStatus='Pending';
    IF ROW_COUNT()<>1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No matching pending reference';
    END IF;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP08 | BR11-12, BR26
DROP PROCEDURE IF EXISTS sp_reject_application$$
CREATE PROCEDURE sp_reject_application(
    IN p_actor INT,
    IN p_app INT,
    IN p_reason VARCHAR(500)
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('UnderReview','Interview')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    IF NOT COALESCE((TRIM(p_reason)<>''), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Decision reason required';
    END IF;
    IF EXISTS(SELECT 1 FROM admission_offer WHERE ApplicationID=p_app) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Offer already approved';
    END IF;
    SET @scholarlink_reason=TRIM(p_reason);
    UPDATE application SET Status='Rejected', LastChangedBy=p_actor, LastChangedAt=SYSDATE()
    WHERE ApplicationID=p_app;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP09 | BR05-06, BR11-12
DROP PROCEDURE IF EXISTS sp_schedule_interview$$
CREATE PROCEDURE sp_schedule_interview(
    IN p_actor INT,
    IN p_app INT,
    IN p_when DATETIME
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('UnderReview')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    -- Independently enforce mandatory counts; never pass an empty evidence set.
    IF (SELECT COUNT(*) FROM supporting_document WHERE ApplicationID=p_app AND DocumentType='CV')<>1
       OR (SELECT COUNT(*) FROM supporting_document WHERE ApplicationID=p_app AND DocumentType='IdentityDocument')<>1
       OR EXISTS (SELECT 1 FROM extracurricular_activity e
           WHERE e.ApplicationID=p_app AND NOT EXISTS (
               SELECT 1 FROM activity_document l JOIN supporting_document d USING(DocumentID)
               WHERE l.ActivityID=e.ActivityID AND d.ApplicationID=p_app AND d.VerificationStatus='Verified'))
    THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Required CV, identity or activity evidence is missing or unverified';
    END IF;
    IF EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND VerificationStatus<>'Verified')
     OR EXISTS(SELECT 1 FROM applicant_reference WHERE ApplicationID=p_app AND VerificationStatus<>'Verified') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Every submitted document and reference must be verified';
    END IF;
    IF NOT COALESCE((p_when>SYSDATE()), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Interview must be in the future';
    END IF;
    INSERT INTO interview(ApplicationID,ScheduledFor,ScheduledAt) VALUES(p_app,p_when,SYSDATE());
    UPDATE application SET Status='Interview', LastChangedBy=p_actor, LastChangedAt=SYSDATE()
    WHERE ApplicationID=p_app;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP10 | BR11-12, BR16
DROP PROCEDURE IF EXISTS sp_record_interview_result$$
CREATE PROCEDURE sp_record_interview_result(
    IN p_actor INT,
    IN p_app INT,
    IN p_result VARCHAR(16)
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('Interview')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    IF NOT COALESCE((p_result IN ('Pass','Fail','Waitlist')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid outcome';
    END IF;
    UPDATE interview SET Outcome=p_result, RecordedBy=p_actor, RecordedAt=SYSDATE()
    WHERE ApplicationID=p_app AND ScheduledFor<=SYSDATE()
      AND (Outcome IS NULL OR (Outcome='Waitlist' AND p_result IN ('Pass','Fail')));
    IF ROW_COUNT()<>1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Interview not due or decision already final';
    END IF;
    IF p_result='Fail' THEN
        SET @scholarlink_reason='Interview failed';
        UPDATE application SET Status='Rejected', LastChangedBy=p_actor, LastChangedAt=SYSDATE()
        WHERE ApplicationID=p_app;
    END IF;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP11 | BR21, BR23-24
DROP PROCEDURE IF EXISTS sp_set_slot_capacity$$
CREATE PROCEDURE sp_set_slot_capacity(
    IN p_actor INT,
    IN p_college INT,
    IN p_scholarship INT,
    IN p_period INT,
    IN p_max INT
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user,v_slot,v_used,v_config INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_max>=0), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Capacity must be nonnegative';
    END IF;
    SELECT ScholarshipID INTO v_config FROM scholarship
    WHERE ScholarshipID=p_scholarship AND CapacityMode='Limited' FOR SHARE;
    IF v_config IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Limited scholarship required';
    END IF;
    INSERT INTO scholarship_slot(CollegeID,ScholarshipID,AdmissionPeriodID,MaxSlots)
    VALUES(p_college,p_scholarship,p_period,p_max)
    ON DUPLICATE KEY UPDATE MaxSlots=MaxSlots;
    SELECT SlotAllocationID INTO v_slot FROM scholarship_slot
    WHERE CollegeID=p_college AND ScholarshipID=p_scholarship AND AdmissionPeriodID=p_period FOR UPDATE;
    SELECT COUNT(*) INTO v_used FROM award_slot l
    JOIN scholarship_award w USING(ScholarshipAwardID)
    JOIN admission_offer o ON o.OfferID=w.OfferID
    WHERE l.SlotAllocationID=v_slot AND o.OfferStatus IN ('Issued','Accepted');
    IF p_max<v_used THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Capacity below reserved plus consumed places';
    END IF;
    UPDATE scholarship_slot SET MaxSlots=p_max WHERE SlotAllocationID=v_slot;
    SET @scholarlink_reason = NULL;
    COMMIT;
    SELECT v_slot AS SlotAllocationID;
END$$

-- BR20 | Record the next preference's admission eligibility before scholarship evaluation.
-- The preference triggers in 06 protect these columns; only the administrator role may execute (07).
-- p_reason records the admission assessment (not scholarship eligibility or slot availability).
-- Each evaluated preference is final. Cancelling an unissued approval does not reset it.
DROP PROCEDURE IF EXISTS sp_evaluate_preference$$
CREATE PROCEDURE sp_evaluate_preference(
    IN p_actor INT,
    IN p_app INT,
    IN p_preference INT,
    IN p_decision VARCHAR(16),
    IN p_reason VARCHAR(500)
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_admin,v_actor,v_rank INT DEFAULT NULL;
    DECLARE v_state,v_evaluation VARCHAR(24);
    DECLARE v_now DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    -- Serialize preference decisions, approval, cancellation and issuance per application.
    SELECT AssignedAdminID,Status INTO v_admin,v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL OR NOT COALESCE(p_actor=v_admin AND v_state='Interview',FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Unauthorized application or invalid stage';
    END IF;
    IF NOT EXISTS(SELECT 1 FROM interview WHERE ApplicationID=p_app
                  AND Outcome='Pass' AND RecordedBy=p_actor) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Interview pass required';
    END IF;
    IF EXISTS(SELECT 1 FROM admission_offer WHERE ApplicationID=p_app) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Offer already approved';
    END IF;
    IF NOT COALESCE(p_decision IN ('Eligible','Ineligible') AND TRIM(p_reason)<>'',FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Admission decision and reason required';
    END IF;

    SELECT PreferenceRank,EvaluationStatus INTO v_rank,v_evaluation
    FROM application_preference
    WHERE ApplicationID=p_app AND PreferenceID=p_preference FOR UPDATE;
    IF v_rank IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Preference does not belong to application';
    END IF;
    IF v_evaluation<>'Pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Preference decision already recorded';
    END IF;
    IF EXISTS(SELECT 1 FROM application_preference
              WHERE ApplicationID=p_app AND EvaluationStatus='Eligible') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='An eligible preference has already been selected';
    END IF;
    IF EXISTS(SELECT 1 FROM application_preference WHERE ApplicationID=p_app
              AND PreferenceRank<v_rank AND EvaluationStatus<>'Ineligible') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evaluate higher-ranked preferences first';
    END IF;
    SET v_now=SYSDATE();
    UPDATE application_preference
    SET EvaluationStatus=p_decision, EvaluationReason=TRIM(p_reason),
        EvaluatedBy=p_actor, EvaluatedAt=v_now
    WHERE ApplicationID=p_app AND PreferenceID=p_preference;

    IF p_decision='Ineligible' AND NOT EXISTS(
        SELECT 1 FROM application_preference
        WHERE ApplicationID=p_app AND EvaluationStatus<>'Ineligible'
    ) THEN
        SET @scholarlink_reason='All submitted major preferences are ineligible for admission';
        UPDATE application SET Status='Rejected',LastChangedBy=p_actor,LastChangedAt=v_now
        WHERE ApplicationID=p_app;
        SET v_state='Rejected';
    END IF;
    SET @scholarlink_reason = NULL;
    COMMIT;
    SELECT p_preference AS PreferenceID,
           IF(p_decision='Eligible','Eligible','Ineligible') AS EvaluationStatus,
           v_state AS ApplicationStatus;
END$$

-- SP12 | BR04, BR12-20, BR24
-- p_awards: JSON_ARRAY(3,9,10) with merit first, or JSON_ARRAY() for subsidy only.
-- p_confirmed=1 attests to manual review of recommendations, graduation, relationship
-- and free-text criteria not encoded in 01. Special rules use the stable scholarship RuleCode.
DROP PROCEDURE IF EXISTS sp_approve_offer$$
CREATE PROCEDURE sp_approve_offer(
    IN p_actor INT,
    IN p_app INT,
    IN p_preference INT,
    IN p_awards JSON,
    IN p_confirmed TINYINT
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE v_major,v_offer,v_i,v_id,v_merits INT DEFAULT 0;
    DECLARE v_rank,v_evaluator INT DEFAULT NULL;
    DECLARE v_evaluation VARCHAR(16);
    DECLARE v_rate,v_base DECIMAL(5,2);
    DECLARE v_extra DECIMAL(15,2) DEFAULT 0;
    DECLARE v_kind,v_scope VARCHAR(32);
    DECLARE v_title VARCHAR(150);
    DECLARE v_rule VARCHAR(32);
    DECLARE v_item JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('Interview')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    IF NOT COALESCE((EXISTS(SELECT 1 FROM interview WHERE ApplicationID=p_app AND Outcome='Pass' AND RecordedBy=p_actor)), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Interview pass required';
    END IF;
    -- Independently enforce mandatory counts; never pass an empty evidence set.
    IF (SELECT COUNT(*) FROM supporting_document WHERE ApplicationID=p_app AND DocumentType='CV')<>1
       OR (SELECT COUNT(*) FROM supporting_document WHERE ApplicationID=p_app AND DocumentType='IdentityDocument')<>1
       OR EXISTS (SELECT 1 FROM extracurricular_activity e
           WHERE e.ApplicationID=p_app AND NOT EXISTS (
               SELECT 1 FROM activity_document l JOIN supporting_document d USING(DocumentID)
               WHERE l.ActivityID=e.ActivityID AND d.ApplicationID=p_app AND d.VerificationStatus='Verified'))
    THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Required CV, identity or activity evidence is missing or unverified';
    END IF;
    IF EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND VerificationStatus<>'Verified')
     OR EXISTS(SELECT 1 FROM applicant_reference WHERE ApplicationID=p_app AND VerificationStatus<>'Verified') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Every submitted document and reference must be verified';
    END IF;
    IF NOT COALESCE((p_confirmed=1 AND JSON_TYPE(p_awards)='ARRAY'), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Confirm eligibility and supply a JSON array of scholarship IDs';
    END IF;
    SELECT MajorID,PreferenceRank,EvaluationStatus,EvaluatedBy
    INTO v_major,v_rank,v_evaluation,v_evaluator
    FROM application_preference
    WHERE ApplicationID=p_app AND PreferenceID=p_preference FOR SHARE;
    IF v_rank IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Preference does not belong to application';
    END IF;
    -- BR20: only the first eligible preference may receive an offer.
    IF NOT COALESCE(v_evaluation='Eligible' AND v_evaluator=p_actor,FALSE)
       OR EXISTS(SELECT 1 FROM application_preference WHERE ApplicationID=p_app
                 AND PreferenceRank<v_rank AND EvaluationStatus<>'Ineligible')
       OR EXISTS(SELECT 1 FROM application_preference WHERE ApplicationID=p_app
                 AND PreferenceRank>v_rank AND EvaluationStatus<>'Pending') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Approve only the first eligible ranked preference';
    END IF;
    -- Provisional row is invisible outside the transaction until all components pass.
    INSERT INTO admission_offer(ApplicationID,PreferenceID,ApprovedBy,ApprovedAt,ApprovedDiscountPercent)
    VALUES(p_app,p_preference,p_actor,SYSDATE(),35);
    SET v_offer=LAST_INSERT_ID();
    SET v_base=35;
    WHILE v_i<JSON_LENGTH(p_awards) DO
        SET v_item=JSON_EXTRACT(p_awards,CONCAT('$[',v_i,']'));
        IF NOT COALESCE((JSON_TYPE(v_item)='INTEGER' AND CAST(v_item AS SIGNED) BETWEEN 1 AND 2147483647), FALSE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Each scholarship ID must be a positive integer';
        END IF;
        SET v_id=CAST(v_item AS SIGNED);
        SET v_title=NULL;
        SELECT ScholarshipName,Category,EligibilityScope,DiscountPercent,RuleCode
        INTO v_title,v_kind,v_scope,v_rate,v_rule FROM scholarship
        WHERE ScholarshipID=v_id AND Status='Active' FOR SHARE;
        IF v_title IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unknown or inactive scholarship';
        END IF;
        IF (v_scope='SelectedMajors' OR v_rule IN ('WomenInTech','SpecialAcademic')) AND NOT EXISTS
            (SELECT 1 FROM scholarship_major WHERE ScholarshipID=v_id AND MajorID=v_major FOR SHARE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ineligible major';
        END IF;
        IF v_rule='WomenInTech' AND NOT EXISTS
            (SELECT 1 FROM profile_version WHERE ApplicationID=p_app AND Gender='Female') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'WIT eligibility not met';
        END IF;
        -- Vinschool graduation is an assigned-admin assessment of verified evidence.
        -- p_confirmed=1 attests to each selected component; a Grade 12 row is not proof of graduation.
        IF v_rule='VingroupFamily' AND NOT EXISTS
            (SELECT 1 FROM guardian_version WHERE ApplicationID=p_app AND IsVingroupEmployee=1
             AND TRIM(VingroupOrganization)<>'' AND RelationshipType IN ('Mother','Father','Parent')) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Qualifying parent record required';
        END IF;
        IF v_kind='MeritBased' THEN
            SET v_merits=v_merits+1;
            IF v_merits>1 OR v_i<>0 THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='At most one merit award, listed first';
            END IF;
            SET v_base=v_rate;
        ELSE
            SET v_extra=v_extra+v_rate;
        END IF;
        IF v_kind='SpecialEncouragement' AND EXISTS (
            SELECT 1 FROM scholarship_award w JOIN scholarship k USING(ScholarshipID)
            WHERE w.OfferID=v_offer AND k.RuleCode=v_rule
        ) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Duplicate encouragement type';
        END IF;
        INSERT INTO scholarship_award(OfferID,ScholarshipID,ApprovedDiscountPercent)
        VALUES(v_offer,v_id,v_rate);
        SET v_i=v_i+1;
    END WHILE;
    IF v_base+v_extra<35 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Discount below minimum';
    END IF;
    UPDATE admission_offer SET ApprovedDiscountPercent=LEAST(100,v_base+v_extra) WHERE OfferID=v_offer;
    SET @scholarlink_reason = NULL;
    COMMIT;
    SELECT v_offer AS OfferID, LEAST(100,v_base+v_extra) AS ApprovedDiscountPercent;
END$$

-- BR11, BR19-20 | Withdraw an approval that has not been issued.
-- Admission eligibility decisions remain unchanged; reapproval is restricted to the same eligible preference.
DROP PROCEDURE IF EXISTS sp_cancel_approval$$
CREATE PROCEDURE sp_cancel_approval(IN p_actor INT, IN p_offer INT)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor,v_app,v_admin,v_approver INT;
    DECLARE v_state,v_offer_status VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicationID INTO v_app FROM admission_offer WHERE OfferID=p_offer;
    SELECT AssignedAdminID,Status INTO v_admin,v_state FROM application WHERE ApplicationID=v_app FOR UPDATE;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;
    SELECT OfferStatus,ApprovedBy INTO v_offer_status,v_approver
    FROM admission_offer WHERE OfferID=p_offer AND ApplicationID=v_app FOR UPDATE;
    IF NOT COALESCE(p_actor=v_admin AND p_actor=v_approver AND v_state='Interview',FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Unauthorized application or invalid stage';
    END IF;
    IF NOT COALESCE(v_offer_status='Approved',FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Only an approval that has not been issued can be cancelled';
    END IF;
    DELETE FROM scholarship_award WHERE OfferID=p_offer;
    DELETE FROM admission_offer WHERE OfferID=p_offer;
    INSERT INTO security_event_log(UserID,EventType,EventResult,TargetResource,CreatedAt)
    VALUES(p_actor,'OFFER_APPROVAL_CANCELLED','Success',CONCAT('Application:',v_app),UTC_TIMESTAMP());
    COMMIT;
END$$

-- SP13 | BR11-12, BR19-24
DROP PROCEDURE IF EXISTS sp_issue_offer$$
CREATE PROCEDURE sp_issue_offer(
    IN p_actor INT,
    IN p_offer INT
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE p_app,v_slot,v_limit,v_prev INT;
    DECLARE v_status VARCHAR(20);
    DECLARE v_deadline,v_issued_at DATETIME;
    DECLARE v_major INT;
    DECLARE v_rank,v_evaluator INT DEFAULT NULL;
    DECLARE v_evaluation VARCHAR(16);
    DECLARE v_used INT;
    DECLARE v_college,v_config,v_required,v_award,v_count INT;
    DECLARE v_mode VARCHAR(16);
    DECLARE v_total,v_expected DECIMAL(8,2);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicationID INTO p_app FROM admission_offer WHERE OfferID=p_offer;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('Interview')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    SELECT OfferStatus,ResponseDeadline INTO v_status,v_deadline
    FROM admission_offer WHERE OfferID=p_offer AND ApplicationID=p_app FOR UPDATE;
    IF NOT COALESCE((v_status='Approved'), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Offer must be Approved';
    END IF;
    SELECT m.CollegeID,o.ApprovedDiscountPercent,m.MajorID,
           f.PreferenceRank,f.EvaluationStatus,f.EvaluatedBy
    INTO v_college,v_total,v_major,v_rank,v_evaluation,v_evaluator
    FROM admission_offer o JOIN application_preference f ON f.PreferenceID=o.PreferenceID
    JOIN major m ON m.MajorID=f.MajorID
    WHERE o.OfferID=p_offer AND f.ApplicationID=p_app AND o.ApprovedBy=p_actor FOR SHARE;
    IF NOT COALESCE((v_college IS NOT NULL AND v_total BETWEEN 35 AND 100 AND EXISTS(SELECT 1 FROM interview WHERE ApplicationID=p_app AND Outcome='Pass' AND RecordedBy=p_actor)), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid approval or interview';
    END IF;
    -- BR20: recheck the admitted preference inside the issuance transaction.
    IF NOT COALESCE(v_rank IS NOT NULL AND v_evaluation='Eligible' AND v_evaluator=p_actor,FALSE)
       OR EXISTS(SELECT 1 FROM application_preference WHERE ApplicationID=p_app
                 AND PreferenceRank<v_rank AND EvaluationStatus<>'Ineligible')
       OR EXISTS(SELECT 1 FROM application_preference WHERE ApplicationID=p_app
                 AND PreferenceRank>v_rank AND EvaluationStatus<>'Pending') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Issue only the first eligible ranked preference';
    END IF;

    -- Independently enforce mandatory counts; never pass an empty evidence set.
    IF (SELECT COUNT(*) FROM supporting_document WHERE ApplicationID=p_app AND DocumentType='CV')<>1
       OR (SELECT COUNT(*) FROM supporting_document WHERE ApplicationID=p_app AND DocumentType='IdentityDocument')<>1
       OR EXISTS (SELECT 1 FROM extracurricular_activity e
           WHERE e.ApplicationID=p_app AND NOT EXISTS (
               SELECT 1 FROM activity_document l JOIN supporting_document d USING(DocumentID)
               WHERE l.ActivityID=e.ActivityID AND d.ApplicationID=p_app AND d.VerificationStatus='Verified'))
    THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Required CV, identity or activity evidence is missing or unverified';
    END IF;
    IF EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND VerificationStatus<>'Verified')
     OR EXISTS(SELECT 1 FROM applicant_reference WHERE ApplicationID=p_app AND VerificationStatus<>'Verified') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Every submitted document and reference must be verified';
    END IF;
    -- Stabilize catalogue terms before discovering the matching annual allocations.
    SET v_prev=0;
    SET v_required=0;
    config_loop: LOOP
        SELECT MIN(ScholarshipID) INTO v_config FROM scholarship_award
        WHERE OfferID=p_offer AND ScholarshipID>v_prev;
        IF v_config IS NULL THEN LEAVE config_loop; END IF;
        SET v_mode=NULL;
        SELECT s.CapacityMode INTO v_mode FROM scholarship s
        JOIN scholarship_award w ON w.ScholarshipID=s.ScholarshipID
        WHERE w.OfferID=p_offer AND s.ScholarshipID=v_config AND s.Status='Active'
          AND s.DiscountPercent=w.ApprovedDiscountPercent FOR SHARE;
        IF v_mode IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Inactive or changed scholarship terms';
        END IF;
        IF EXISTS(SELECT 1 FROM scholarship s WHERE s.ScholarshipID=v_config AND s.EligibilityScope='SelectedMajors')
           AND NOT EXISTS(SELECT 1 FROM scholarship_major WHERE ScholarshipID=v_config AND MajorID=v_major FOR SHARE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Scholarship scope no longer matches admitted major';
        END IF;
        IF EXISTS(SELECT 1 FROM scholarship WHERE ScholarshipID=v_config AND RuleCode='WomenInTech')
           AND NOT EXISTS(SELECT 1 FROM profile_version WHERE ApplicationID=p_app AND Gender='Female') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='WIT eligibility no longer met';
        END IF;
        IF EXISTS(SELECT 1 FROM scholarship WHERE ScholarshipID=v_config AND RuleCode='VingroupFamily')
           AND NOT EXISTS(SELECT 1 FROM guardian_version WHERE ApplicationID=p_app AND IsVingroupEmployee=1
                AND TRIM(VingroupOrganization)<>'' AND RelationshipType IN ('Mother','Father','Parent')) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Qualifying parent record required';
        END IF;
        SET v_required=v_required+(v_mode='Limited');
        SET v_prev=v_config;
    END LOOP;
    SELECT COUNT(CASE WHEN s.Category='MeritBased' THEN 1 END),
           LEAST(100,COALESCE(MAX(CASE WHEN s.Category='MeritBased' THEN w.ApprovedDiscountPercent END),35)
              +COALESCE(SUM(CASE WHEN s.Category='SpecialEncouragement' THEN w.ApprovedDiscountPercent END),0))
    INTO v_count,v_expected FROM scholarship_award w JOIN scholarship s USING(ScholarshipID)
    WHERE w.OfferID=p_offer;
    IF v_count>1 OR v_total<>v_expected OR EXISTS(SELECT 1 FROM award_slot l JOIN scholarship_award w USING(ScholarshipAwardID) WHERE w.OfferID=p_offer)
       OR EXISTS(SELECT 1 FROM scholarship_award w JOIN scholarship s USING(ScholarshipID)
          WHERE w.OfferID=p_offer AND s.Category='SpecialEncouragement'
          GROUP BY s.RuleCode HAVING COUNT(*)>1) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Inconsistent award total or pre-existing reservations';
    END IF;

    SET v_prev=0;
    SET v_count=0;
    allocation_loop: LOOP
        SELECT MIN(b.SlotAllocationID) INTO v_slot FROM scholarship_slot b
        JOIN scholarship_award w USING(ScholarshipID) JOIN scholarship s USING(ScholarshipID)
        WHERE w.OfferID=p_offer AND b.CollegeID=v_college AND b.AdmissionPeriodID=v_period
          AND s.CapacityMode='Limited' AND b.SlotAllocationID>v_prev;
        IF v_slot IS NULL THEN LEAVE allocation_loop; END IF;
        SELECT MaxSlots,ScholarshipID INTO v_limit,v_config FROM scholarship_slot
        WHERE SlotAllocationID=v_slot FOR UPDATE;
        SELECT COUNT(*) INTO v_used FROM award_slot l
        JOIN scholarship_award w USING(ScholarshipAwardID)
        JOIN admission_offer o ON o.OfferID=w.OfferID
        WHERE l.SlotAllocationID=v_slot AND o.OfferStatus IN ('Issued','Accepted');
        IF v_used>=v_limit THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Insufficient scholarship capacity';
        END IF;
        SELECT ScholarshipAwardID INTO v_award FROM scholarship_award
        WHERE OfferID=p_offer AND ScholarshipID=v_config;
        INSERT INTO award_slot(ScholarshipAwardID,SlotAllocationID) VALUES(v_award,v_slot);
        SET v_count=v_count+1;
        SET v_prev=v_slot;
    END LOOP;
    IF v_count<>v_required THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Missing annual allocation for a limited award';
    END IF;
    SET v_issued_at=SYSDATE();
    SET v_deadline=DATE_ADD(v_issued_at,INTERVAL 14 DAY);
    UPDATE admission_offer SET OfferStatus='Issued',IssuedAt=v_issued_at,IssuedBy=p_actor,
        ResponseDeadline=v_deadline WHERE OfferID=p_offer;
    UPDATE application SET Status='Offered', LastChangedBy=p_actor, LastChangedAt=v_issued_at
    WHERE ApplicationID=p_app;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP14 | BR04, BR22-24, BR26
DROP PROCEDURE IF EXISTS sp_respond_to_offer$$
CREATE PROCEDURE sp_respond_to_offer(
    IN p_actor INT,
    IN p_offer INT,
    IN p_action VARCHAR(12)
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_owner INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE p_app,v_slot,v_limit,v_prev INT;
    DECLARE v_status VARCHAR(20);
    DECLARE v_deadline,v_responded_at DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicationID INTO p_app FROM admission_offer WHERE OfferID=p_offer;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SELECT a.ApplicantID INTO v_owner FROM applicant a JOIN `user` u ON u.UserID=a.UserID
    WHERE a.UserID=p_actor AND u.Role='Applicant' AND u.AccountStatus='Active' FOR SHARE;
    IF v_owner IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active applicant required';
    END IF;
    IF NOT COALESCE((v_owner=v_applicant AND v_state IN ('Offered')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    SELECT OfferStatus,ResponseDeadline INTO v_status,v_deadline
    FROM admission_offer WHERE OfferID=p_offer AND ApplicationID=p_app FOR UPDATE;
    IF NOT COALESCE((v_status='Issued'), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Offer must be Issued';
    END IF;
    IF NOT COALESCE((p_action IN ('Accept','Decline')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Use Accept or Decline';
    END IF;
    SET v_prev=0;
    slot_loop: LOOP
        SELECT MIN(l.SlotAllocationID) INTO v_slot FROM award_slot l
        JOIN scholarship_award w USING(ScholarshipAwardID)
        WHERE w.OfferID=p_offer AND l.SlotAllocationID>v_prev;
        IF v_slot IS NULL THEN LEAVE slot_loop; END IF;
        SELECT MaxSlots INTO v_limit FROM scholarship_slot WHERE SlotAllocationID=v_slot FOR UPDATE;
        SET v_prev=v_slot;
    END LOOP;
    SET v_responded_at=SYSDATE();
    UPDATE admission_offer SET OfferStatus=IF(p_action='Accept','Accepted','Declined'),
        RespondedBy=p_actor,RespondedAt=v_responded_at
    WHERE OfferID=p_offer AND OfferStatus='Issued' AND v_responded_at<ResponseDeadline;
    IF ROW_COUNT()<>1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Response deadline reached or offer already answered';
    END IF;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

-- SP15 | BR22-24, BR26
-- Schedule CALL sp_expire_offers() externally. One transaction per offer, safe to resume.
DROP PROCEDURE IF EXISTS sp_expire_offers$$
CREATE PROCEDURE sp_expire_offers()
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE p_offer,v_prev,v_slot,v_limit INT;
    DECLARE v_last,v_expired INT DEFAULT 0;
    DECLARE v_status VARCHAR(20);
    DECLARE v_deadline,v_expired_at DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    expiry_loop: LOOP
        SELECT MIN(OfferID) INTO p_offer FROM admission_offer
        WHERE OfferID>v_last AND OfferStatus='Issued' AND ResponseDeadline<=SYSDATE();
        IF p_offer IS NULL THEN LEAVE expiry_loop; END IF;
        SET v_last=p_offer;
        SET v_status=NULL;
        SELECT OfferStatus,ResponseDeadline INTO v_status,v_deadline
        FROM admission_offer WHERE OfferID=p_offer FOR UPDATE;
        IF v_status='Issued' AND v_deadline<=SYSDATE() THEN
            SET v_prev=0;
            slot_loop: LOOP
                SELECT MIN(l.SlotAllocationID) INTO v_slot FROM award_slot l
                JOIN scholarship_award w USING(ScholarshipAwardID)
                WHERE w.OfferID=p_offer AND l.SlotAllocationID>v_prev;
                IF v_slot IS NULL THEN LEAVE slot_loop; END IF;
                SELECT MaxSlots INTO v_limit FROM scholarship_slot WHERE SlotAllocationID=v_slot FOR UPDATE;
                SET v_prev=v_slot;
            END LOOP;
            SET v_expired_at=SYSDATE();
            UPDATE admission_offer SET OfferStatus='Expired',ExpiredAt=v_expired_at
            WHERE OfferID=p_offer AND OfferStatus='Issued' AND ResponseDeadline<=v_expired_at;
            SET v_expired=v_expired+ROW_COUNT();
        END IF;
        COMMIT;
        SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
        START TRANSACTION;
    END LOOP;
    SET @scholarlink_reason = NULL;
    COMMIT;
    SELECT v_expired AS ExpiredOffers;
END$$

-- SP16 | BR12, BR25
DROP PROCEDURE IF EXISTS sp_apply_discount$$
CREATE PROCEDURE sp_apply_discount(
    IN p_actor INT,
    IN p_offer INT
)
MODIFIES SQL DATA
SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_admin INT;
    DECLARE v_applicant INT;
    DECLARE v_period INT;
    DECLARE v_state VARCHAR(24);
    DECLARE p_app INT;
    DECLARE v_status VARCHAR(20);
    DECLARE v_deadline DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET SESSION time_zone = '+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicationID INTO p_app FROM admission_offer WHERE OfferID=p_offer;
    SELECT ApplicantID, AssignedAdminID, AdmissionPeriodID, Status
    INTO v_applicant, v_admin, v_period, v_state
    FROM application WHERE ApplicationID=p_app FOR UPDATE;
    SET v_user = NULL;
    SELECT u.UserID INTO v_user FROM administrator d JOIN `user` u ON u.UserID=d.UserID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_user IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Active administrator required';
    END IF;
    IF NOT COALESCE((p_actor=v_admin AND v_state IN ('Offered')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unauthorized application or invalid stage';
    END IF;
    SELECT OfferStatus,ResponseDeadline INTO v_status,v_deadline
    FROM admission_offer WHERE OfferID=p_offer AND ApplicationID=p_app FOR UPDATE;
    IF NOT COALESCE((v_status='Accepted'), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Offer must be Accepted';
    END IF;
    UPDATE admission_offer SET DiscountAppliedBy=p_actor,DiscountAppliedAt=SYSDATE()
    WHERE OfferID=p_offer AND DiscountAppliedAt IS NULL AND DiscountAppliedBy IS NULL;
    IF ROW_COUNT()<>1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Discount already applied';
    END IF;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$


-- Additional controlled interfaces; existing SP01–SP16 names retained.
-- All calls own their transaction; no untrusted direct DML.
DROP PROCEDURE IF EXISTS sp_reassign_application$$
CREATE PROCEDURE sp_reassign_application(IN p_actor INT, IN p_app INT, IN p_new_admin INT)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor,v_old INT;
    DECLARE v_status VARCHAR(24);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT AssignedAdminID,Status INTO v_old,v_status FROM application WHERE ApplicationID=p_app FOR UPDATE;
    IF v_old IS NULL OR NOT (v_old <=> p_actor) OR v_status NOT IN ('Submitted','UnderReview','Interview')
       OR p_new_admin IS NULL OR p_new_admin=v_old
       OR EXISTS(SELECT 1 FROM interview WHERE ApplicationID=p_app AND Outcome IN ('Pass','Fail')) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Only active pre-final assigned cases may be reassigned';
    END IF;
    SET v_actor=NULL;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;
    IF NOT EXISTS (SELECT 1 FROM administrator d JOIN `user` u USING(UserID)
        WHERE d.UserID=p_new_admin AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='New assignee must be active';
    END IF;
    UPDATE application SET AssignedAdminID=p_new_admin WHERE ApplicationID=p_app;
    -- No fake status-history entry: approved design stores current assignment only.

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_draft_write$$
CREATE PROCEDURE sp_draft_write(IN p_actor INT, IN p_app INT, IN p_entity VARCHAR(40), IN p_op VARCHAR(12), IN p_row INT, IN p_related INT, IN p_data JSON)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_owner,v_result INT;
    DECLARE v_guardian_type VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_owner=NULL;
    SELECT ApplicantID INTO v_owner FROM application WHERE ApplicationID=p_app AND Status='Draft' FOR UPDATE;
    IF v_owner IS NULL OR NOT EXISTS(SELECT 1 FROM applicant a JOIN `user` u USING(UserID)
        WHERE a.ApplicantID=v_owner AND a.UserID=p_actor AND u.Role='Applicant'
          AND u.AccountStatus='Active' FOR SHARE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Own active draft required';
    END IF;
    IF p_entity IS NULL OR p_op IS NULL OR p_op NOT IN ('Create','Update','Delete','Save','Link','Unlink') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid draft operation';
    END IF;
    IF p_op IN ('Create','Update','Save') AND NOT COALESCE(JSON_TYPE(p_data)='OBJECT',FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected a JSON object';
    END IF;
    -- An invalid ENUM value raises error 1265 with a warning SQLSTATE, which skips the rollback handler.
    -- Check these values before any write.
    IF p_op IN ('Create','Update','Save') AND NOT COALESCE(CASE p_entity
        WHEN 'profile_version' THEN JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Gender')) COLLATE utf8mb4_0900_ai_ci
            IN ('null','Female','Male','Other','Undisclosed')
        WHEN 'award_and_honor' THEN JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.AwardLevel')) COLLATE utf8mb4_0900_ai_ci
            IN ('null','School','District','Provincial','National','International')
        WHEN 'supporting_document' THEN JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.DocumentType')) COLLATE utf8mb4_0900_ai_ci
            IN ('null','Transcript','Certificate','TestScore','ActivityProof','IdentityDocument','CV','Other')
        END,TRUE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Choose a value from the allowed list';
    END IF;
    SET v_result=p_row;
    IF p_entity='profile_version' THEN
        IF p_op<>'Save' THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Profile uses Save'; END IF;
        UPDATE profile_version SET
            `PreferredName`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PreferredName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PreferredName')) END,
            `Gender`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Gender'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Gender')) END,
            `PhoneNumber`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PhoneNumber'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PhoneNumber')) END,
            `CurrentCountry`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.CurrentCountry'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.CurrentCountry')) END,
            `CurrentProvinceOrCity`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.CurrentProvinceOrCity'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.CurrentProvinceOrCity')) END,
            `CurrentWardOrCommune`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.CurrentWardOrCommune'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.CurrentWardOrCommune')) END,
            `CurrentStreetAddress`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.CurrentStreetAddress'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.CurrentStreetAddress')) END,
            `PermanentCountry`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PermanentCountry'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PermanentCountry')) END,
            `PermanentProvinceOrCity`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PermanentProvinceOrCity'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PermanentProvinceOrCity')) END,
            `PermanentWardOrCommune`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PermanentWardOrCommune'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PermanentWardOrCommune')) END,
            `PermanentStreetAddress`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PermanentStreetAddress'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PermanentStreetAddress')) END,
            `Ethnicity`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Ethnicity'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Ethnicity')) END,
            `Religion`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Religion'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Religion')) END,
            `PersonalEssay`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PersonalEssay'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PersonalEssay')) END
        WHERE ApplicationID=p_app;
        SET v_result=p_app;
    ELSEIF p_entity='guardian_version' THEN
        IF p_op='Delete' THEN
            DELETE FROM guardian_version WHERE ApplicationID=p_app AND GuardianID=p_row;
            IF ROW_COUNT()<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Guardian version not found'; END IF;
        ELSEIF p_op='Save' THEN
            SET v_guardian_type=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.GuardianType'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.GuardianType')) END;
            IF NOT COALESCE(v_guardian_type IN ('Primary','Secondary'),FALSE) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected Primary or Secondary guardian';
            END IF;
            INSERT INTO guardian(ApplicantID,GuardianType) VALUES(v_owner,v_guardian_type)
            ON DUPLICATE KEY UPDATE GuardianID=LAST_INSERT_ID(GuardianID);
            SET v_result=LAST_INSERT_ID();
            INSERT INTO guardian_version(ApplicationID,GuardianID,`FullName`,`RelationshipType`,`Email`,`PhoneNumber`,`JobRole`,`IsVingroupEmployee`,`VingroupOrganization`)
            VALUES(p_app,v_result,CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.FullName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.FullName')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.RelationshipType'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.RelationshipType')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Email'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Email')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PhoneNumber'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PhoneNumber')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.JobRole'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.JobRole')) END,
            COALESCE(CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.IsVingroupEmployee'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.IsVingroupEmployee')) END,0),
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.VingroupOrganization'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.VingroupOrganization')) END)
            ON DUPLICATE KEY UPDATE `FullName`=VALUES(`FullName`), `RelationshipType`=VALUES(`RelationshipType`), `Email`=VALUES(`Email`), `PhoneNumber`=VALUES(`PhoneNumber`), `JobRole`=VALUES(`JobRole`), `IsVingroupEmployee`=VALUES(`IsVingroupEmployee`), `VingroupOrganization`=VALUES(`VingroupOrganization`);
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Guardian version uses Save or Delete';
        END IF;
    ELSEIF p_entity='academic_record' THEN
        IF p_op='Create' THEN
            INSERT INTO academic_record(ApplicationID,`HighSchoolID`,`GradeLevel`,`Semester`,`GPA`,`GPAScale`)
            VALUES(p_app,CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.HighSchoolID'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.HighSchoolID')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.GradeLevel'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.GradeLevel')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Semester'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Semester')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.GPA'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.GPA')) END,
            COALESCE(CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.GPAScale'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.GPAScale')) END,10));
            SET v_result=LAST_INSERT_ID();
        ELSEIF p_op IN ('Update','Delete') THEN
            IF NOT EXISTS (SELECT 1 FROM academic_record WHERE ApplicationID=p_app AND AcademicRecordID=p_row) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft item not found';
            END IF;
            IF p_op='Update' THEN
                UPDATE academic_record SET `HighSchoolID`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.HighSchoolID'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.HighSchoolID')) END,
            `GradeLevel`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.GradeLevel'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.GradeLevel')) END,
            `Semester`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Semester'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Semester')) END,
            `GPA`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.GPA'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.GPA')) END,
            `GPAScale`=COALESCE(CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.GPAScale'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.GPAScale')) END,10)
                WHERE ApplicationID=p_app AND AcademicRecordID=p_row;
            ELSE
                DELETE FROM academic_record WHERE ApplicationID=p_app AND AcademicRecordID=p_row;
            END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected Create, Update or Delete';
        END IF;
    ELSEIF p_entity='extracurricular_activity' THEN
        IF p_op='Create' THEN
            INSERT INTO extracurricular_activity(ApplicationID,`ActivityName`,`Organization`,`Role`,`StartDate`,`EndDate`,`Description`,`Achievements`)
            VALUES(p_app,CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ActivityName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ActivityName')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Organization'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Organization')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Role'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Role')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.StartDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.StartDate')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.EndDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.EndDate')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Description'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Description')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Achievements'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Achievements')) END);
            SET v_result=LAST_INSERT_ID();
        ELSEIF p_op IN ('Update','Delete') THEN
            IF NOT EXISTS (SELECT 1 FROM extracurricular_activity WHERE ApplicationID=p_app AND ActivityID=p_row) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft item not found';
            END IF;
            IF p_op='Update' THEN
                UPDATE extracurricular_activity SET `ActivityName`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ActivityName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ActivityName')) END,
            `Organization`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Organization'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Organization')) END,
            `Role`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Role'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Role')) END,
            `StartDate`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.StartDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.StartDate')) END,
            `EndDate`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.EndDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.EndDate')) END,
            `Description`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Description'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Description')) END,
            `Achievements`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Achievements'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Achievements')) END
                WHERE ApplicationID=p_app AND ActivityID=p_row;
            ELSE
                DELETE FROM extracurricular_activity WHERE ApplicationID=p_app AND ActivityID=p_row;
            END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected Create, Update or Delete';
        END IF;
    ELSEIF p_entity='award_and_honor' THEN
        IF p_op='Create' THEN
            INSERT INTO award_and_honor(ApplicationID,`AwardName`,`IssuingOrganization`,`ReceivedDate`,`AwardLevel`,`Description`)
            VALUES(p_app,CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.AwardName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.AwardName')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.IssuingOrganization'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.IssuingOrganization')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ReceivedDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ReceivedDate')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.AwardLevel'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.AwardLevel')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Description'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Description')) END);
            SET v_result=LAST_INSERT_ID();
        ELSEIF p_op IN ('Update','Delete') THEN
            IF NOT EXISTS (SELECT 1 FROM award_and_honor WHERE ApplicationID=p_app AND AwardID=p_row) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft item not found';
            END IF;
            IF p_op='Update' THEN
                UPDATE award_and_honor SET `AwardName`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.AwardName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.AwardName')) END,
            `IssuingOrganization`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.IssuingOrganization'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.IssuingOrganization')) END,
            `ReceivedDate`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ReceivedDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ReceivedDate')) END,
            `AwardLevel`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.AwardLevel'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.AwardLevel')) END,
            `Description`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Description'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Description')) END
                WHERE ApplicationID=p_app AND AwardID=p_row;
            ELSE
                DELETE FROM award_and_honor WHERE ApplicationID=p_app AND AwardID=p_row;
            END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected Create, Update or Delete';
        END IF;
    ELSEIF p_entity='standardized_test_result' THEN
        IF p_op='Create' THEN
            INSERT INTO standardized_test_result(ApplicationID,`TestName`,`ScoreOrLevel`,`ScoreScale`,`ObtainedDate`,`ExpirationDate`)
            VALUES(p_app,CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.TestName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.TestName')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ScoreOrLevel'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ScoreOrLevel')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ScoreScale'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ScoreScale')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ObtainedDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ObtainedDate')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ExpirationDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ExpirationDate')) END);
            SET v_result=LAST_INSERT_ID();
        ELSEIF p_op IN ('Update','Delete') THEN
            IF NOT EXISTS (SELECT 1 FROM standardized_test_result WHERE ApplicationID=p_app AND TestResultID=p_row) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft item not found';
            END IF;
            IF p_op='Update' THEN
                UPDATE standardized_test_result SET `TestName`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.TestName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.TestName')) END,
            `ScoreOrLevel`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ScoreOrLevel'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ScoreOrLevel')) END,
            `ScoreScale`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ScoreScale'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ScoreScale')) END,
            `ObtainedDate`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ObtainedDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ObtainedDate')) END,
            `ExpirationDate`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.ExpirationDate'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.ExpirationDate')) END
                WHERE ApplicationID=p_app AND TestResultID=p_row;
            ELSE
                DELETE FROM standardized_test_result WHERE ApplicationID=p_app AND TestResultID=p_row;
            END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected Create, Update or Delete';
        END IF;
    ELSEIF p_entity='supporting_document' THEN
        IF p_op='Create' THEN
            INSERT INTO supporting_document(ApplicationID,`DocumentType`,`OtherTypeName`,`FileReference`)
            VALUES(p_app,CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.DocumentType'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.DocumentType')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.OtherTypeName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.OtherTypeName')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.FileReference'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.FileReference')) END);
            SET v_result=LAST_INSERT_ID();
        ELSEIF p_op IN ('Update','Delete') THEN
            IF NOT EXISTS (SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND DocumentID=p_row) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft item not found';
            END IF;
            IF p_op='Update' THEN
                UPDATE supporting_document SET `DocumentType`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.DocumentType'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.DocumentType')) END,
            `OtherTypeName`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.OtherTypeName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.OtherTypeName')) END,
            `FileReference`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.FileReference'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.FileReference')) END
                WHERE ApplicationID=p_app AND DocumentID=p_row;
            ELSE
                DELETE FROM supporting_document WHERE ApplicationID=p_app AND DocumentID=p_row;
            END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected Create, Update or Delete';
        END IF;
    ELSEIF p_entity='applicant_reference' THEN
        IF p_op='Create' THEN
            INSERT INTO applicant_reference(ApplicationID,`FullName`,`Organization`,`Position`,`Relationship`,`Email`,`PhoneNumber`)
            VALUES(p_app,CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.FullName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.FullName')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Organization'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Organization')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Position'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Position')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Relationship'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Relationship')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Email'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Email')) END,
            CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PhoneNumber'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PhoneNumber')) END);
            SET v_result=LAST_INSERT_ID();
        ELSEIF p_op IN ('Update','Delete') THEN
            IF NOT EXISTS (SELECT 1 FROM applicant_reference WHERE ApplicationID=p_app AND ReferenceID=p_row) THEN
                SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft item not found';
            END IF;
            IF p_op='Update' THEN
                UPDATE applicant_reference SET `FullName`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.FullName'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.FullName')) END,
            `Organization`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Organization'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Organization')) END,
            `Position`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Position'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Position')) END,
            `Relationship`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Relationship'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Relationship')) END,
            `Email`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.Email'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.Email')) END,
            `PhoneNumber`=CASE WHEN JSON_TYPE(JSON_EXTRACT(p_data,'$.PhoneNumber'))='NULL' THEN NULL ELSE JSON_UNQUOTE(JSON_EXTRACT(p_data,'$.PhoneNumber')) END
                WHERE ApplicationID=p_app AND ReferenceID=p_row;
            ELSE
                DELETE FROM applicant_reference WHERE ApplicationID=p_app AND ReferenceID=p_row;
            END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected Create, Update or Delete';
        END IF;
    ELSEIF p_entity='academic_document' THEN
        IF NOT EXISTS(SELECT 1 FROM academic_record WHERE ApplicationID=p_app AND AcademicRecordID=p_row)
           OR NOT EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND DocumentID=p_related) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence endpoints must belong to own draft';
        END IF;
        IF p_op='Link' THEN
            INSERT INTO academic_document(AcademicRecordID,DocumentID) VALUES(p_row,p_related);
        ELSEIF p_op='Unlink' THEN
            DELETE FROM academic_document WHERE AcademicRecordID=p_row AND DocumentID=p_related;
            IF ROW_COUNT()<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence link not found'; END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence links use Link or Unlink';
        END IF;
    ELSEIF p_entity='activity_document' THEN
        IF NOT EXISTS(SELECT 1 FROM extracurricular_activity WHERE ApplicationID=p_app AND ActivityID=p_row)
           OR NOT EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND DocumentID=p_related) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence endpoints must belong to own draft';
        END IF;
        IF p_op='Link' THEN
            INSERT INTO activity_document(ActivityID,DocumentID) VALUES(p_row,p_related);
        ELSEIF p_op='Unlink' THEN
            DELETE FROM activity_document WHERE ActivityID=p_row AND DocumentID=p_related;
            IF ROW_COUNT()<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence link not found'; END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence links use Link or Unlink';
        END IF;
    ELSEIF p_entity='award_document' THEN
        IF NOT EXISTS(SELECT 1 FROM award_and_honor WHERE ApplicationID=p_app AND AwardID=p_row)
           OR NOT EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND DocumentID=p_related) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence endpoints must belong to own draft';
        END IF;
        IF p_op='Link' THEN
            INSERT INTO award_document(AwardID,DocumentID) VALUES(p_row,p_related);
        ELSEIF p_op='Unlink' THEN
            DELETE FROM award_document WHERE AwardID=p_row AND DocumentID=p_related;
            IF ROW_COUNT()<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence link not found'; END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence links use Link or Unlink';
        END IF;
    ELSEIF p_entity='test_result_document' THEN
        IF NOT EXISTS(SELECT 1 FROM standardized_test_result WHERE ApplicationID=p_app AND TestResultID=p_row)
           OR NOT EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND DocumentID=p_related) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence endpoints must belong to own draft';
        END IF;
        IF p_op='Link' THEN
            INSERT INTO test_result_document(TestResultID,DocumentID) VALUES(p_row,p_related);
        ELSEIF p_op='Unlink' THEN
            DELETE FROM test_result_document WHERE TestResultID=p_row AND DocumentID=p_related;
            IF ROW_COUNT()<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence link not found'; END IF;
        ELSE SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Evidence links use Link or Unlink';
        END IF;
    ELSE
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Unsupported draft entity';
    END IF;
    SELECT v_result AS ItemID;

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_set_preferences$$
CREATE PROCEDURE sp_set_preferences(IN p_actor INT, IN p_app INT, IN p_majors JSON)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_owner,v_period,v_major INT;
    DECLARE v_i INT DEFAULT 0;
    DECLARE v_item JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_owner=NULL;
    SELECT ApplicantID INTO v_owner FROM application WHERE ApplicationID=p_app AND Status='Draft' FOR UPDATE;
    IF v_owner IS NULL OR NOT EXISTS(SELECT 1 FROM applicant a JOIN `user` u USING(UserID)
        WHERE a.ApplicantID=v_owner AND a.UserID=p_actor AND u.Role='Applicant'
          AND u.AccountStatus='Active' FOR SHARE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Own active draft required';
    END IF;

    IF NOT COALESCE(JSON_TYPE(p_majors)='ARRAY' AND JSON_LENGTH(p_majors)<=3,FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Supply zero to three ranked major IDs';
    END IF;
    SELECT AdmissionPeriodID INTO v_period FROM application WHERE ApplicationID=p_app;
    DELETE FROM application_preference WHERE ApplicationID=p_app;
    WHILE v_i<JSON_LENGTH(p_majors) DO
        SET v_item=JSON_EXTRACT(p_majors,CONCAT('$[',v_i,']'));
        IF NOT COALESCE(JSON_TYPE(v_item)='INTEGER' AND CAST(v_item AS SIGNED) BETWEEN 1 AND 2147483647,FALSE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected positive integer major IDs';
        END IF;
        SET v_major=CAST(v_item AS SIGNED);
        IF NOT EXISTS(SELECT 1 FROM admission_period_major pm JOIN major m USING(MajorID)
           WHERE pm.AdmissionPeriodID=v_period AND m.MajorID=v_major AND m.Status='Active' FOR SHARE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Major unavailable in intake';
        END IF;
        INSERT INTO application_preference(ApplicationID,MajorID,PreferenceRank) VALUES(p_app,v_major,v_i+1);
        SET v_i=v_i+1;
    END WHILE;

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_copy_prior_profile$$
CREATE PROCEDURE sp_copy_prior_profile(IN p_actor INT, IN p_source INT, IN p_app INT)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_owner,v_lock INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    IF p_source IS NULL OR p_app IS NULL OR p_source=p_app THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Choose a distinct earlier application';
    END IF;
    SELECT ApplicationID INTO v_lock FROM application WHERE ApplicationID=LEAST(p_source,p_app) FOR UPDATE;
    SET v_lock=NULL;
    SELECT ApplicationID INTO v_lock FROM application WHERE ApplicationID=GREATEST(p_source,p_app) FOR UPDATE;
    SET v_owner=NULL;
    SELECT ApplicantID INTO v_owner FROM application WHERE ApplicationID=p_app AND Status='Draft' FOR UPDATE;
    IF v_owner IS NULL OR NOT EXISTS(SELECT 1 FROM applicant a JOIN `user` u USING(UserID)
        WHERE a.ApplicantID=v_owner AND a.UserID=p_actor AND u.Role='Applicant'
          AND u.AccountStatus='Active' FOR SHARE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Own active draft required';
    END IF;
    IF NOT EXISTS(SELECT 1 FROM application olda JOIN admission_period oldp ON oldp.AdmissionPeriodID=olda.AdmissionPeriodID
        JOIN application newa ON newa.ApplicationID=p_app JOIN admission_period newp ON newp.AdmissionPeriodID=newa.AdmissionPeriodID
        WHERE olda.ApplicationID=p_source AND olda.ApplicantID=v_owner AND olda.SubmittedAt IS NOT NULL
          AND oldp.OpeningDate<newp.OpeningDate) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Source must be own earlier submitted application';
    END IF;
    IF EXISTS(SELECT 1 FROM guardian_version WHERE ApplicationID=p_app)
       OR EXISTS(SELECT 1 FROM academic_record WHERE ApplicationID=p_app)
       OR EXISTS(SELECT 1 FROM extracurricular_activity WHERE ApplicationID=p_app)
       OR EXISTS(SELECT 1 FROM award_and_honor WHERE ApplicationID=p_app)
       OR EXISTS(SELECT 1 FROM standardized_test_result WHERE ApplicationID=p_app)
       OR EXISTS(SELECT 1 FROM applicant_reference WHERE ApplicationID=p_app)
       OR EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app)
       OR EXISTS(SELECT 1 FROM application_preference WHERE ApplicationID=p_app) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Copy into a draft before adding items';
    END IF;
    UPDATE profile_version d JOIN profile_version src ON src.ApplicationID=p_source
    SET d.`PreferredName`=src.`PreferredName`,
        d.`Gender`=src.`Gender`,
        d.`PhoneNumber`=src.`PhoneNumber`,
        d.`CurrentCountry`=src.`CurrentCountry`,
        d.`CurrentProvinceOrCity`=src.`CurrentProvinceOrCity`,
        d.`CurrentWardOrCommune`=src.`CurrentWardOrCommune`,
        d.`CurrentStreetAddress`=src.`CurrentStreetAddress`,
        d.`PermanentCountry`=src.`PermanentCountry`,
        d.`PermanentProvinceOrCity`=src.`PermanentProvinceOrCity`,
        d.`PermanentWardOrCommune`=src.`PermanentWardOrCommune`,
        d.`PermanentStreetAddress`=src.`PermanentStreetAddress`,
        d.`Ethnicity`=src.`Ethnicity`,
        d.`Religion`=src.`Religion`,
        d.`PersonalEssay`=src.`PersonalEssay`
    WHERE d.ApplicationID=p_app;
    INSERT INTO guardian_version(ApplicationID,`GuardianID`,`FullName`,`RelationshipType`,`Email`,`PhoneNumber`,`JobRole`,`IsVingroupEmployee`,`VingroupOrganization`) SELECT p_app,`GuardianID`,`FullName`,`RelationshipType`,`Email`,`PhoneNumber`,`JobRole`,`IsVingroupEmployee`,`VingroupOrganization` FROM guardian_version WHERE ApplicationID=p_source;
    INSERT INTO academic_record(ApplicationID,`HighSchoolID`,`GradeLevel`,`Semester`,`GPA`,`GPAScale`) SELECT p_app,`HighSchoolID`,`GradeLevel`,`Semester`,`GPA`,`GPAScale` FROM academic_record WHERE ApplicationID=p_source;
    INSERT INTO extracurricular_activity(ApplicationID,`ActivityName`,`Organization`,`Role`,`StartDate`,`EndDate`,`Description`,`Achievements`) SELECT p_app,`ActivityName`,`Organization`,`Role`,`StartDate`,`EndDate`,`Description`,`Achievements` FROM extracurricular_activity WHERE ApplicationID=p_source;
    INSERT INTO award_and_honor(ApplicationID,`AwardName`,`IssuingOrganization`,`ReceivedDate`,`AwardLevel`,`Description`) SELECT p_app,`AwardName`,`IssuingOrganization`,`ReceivedDate`,`AwardLevel`,`Description` FROM award_and_honor WHERE ApplicationID=p_source;
    INSERT INTO standardized_test_result(ApplicationID,`TestName`,`ScoreOrLevel`,`ScoreScale`,`ObtainedDate`,`ExpirationDate`) SELECT p_app,`TestName`,`ScoreOrLevel`,`ScoreScale`,`ObtainedDate`,`ExpirationDate` FROM standardized_test_result WHERE ApplicationID=p_source;
    INSERT INTO applicant_reference(ApplicationID,`FullName`,`Organization`,`Position`,`Relationship`,`Email`,`PhoneNumber`) SELECT p_app,`FullName`,`Organization`,`Position`,`Relationship`,`Email`,`PhoneNumber` FROM applicant_reference WHERE ApplicationID=p_source;
    -- Files must be newly uploaded/copied by authorized storage service with fresh references; no verification reused.

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_save_college$$
CREATE PROCEDURE sp_save_college(IN p_actor INT, IN p_id INT, IN p_name VARCHAR(100))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_actor=NULL;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;

    IF NOT COALESCE(TRIM(p_name)<>'',FALSE) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='College name required'; END IF;
    IF p_id IS NULL THEN INSERT INTO college(CollegeName) VALUES(TRIM(p_name)); SET p_id=LAST_INSERT_ID();
    ELSE
        IF NOT EXISTS(SELECT 1 FROM college WHERE CollegeID=p_id FOR UPDATE) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='College not found'; END IF;
        UPDATE college SET CollegeName=TRIM(p_name) WHERE CollegeID=p_id;
    END IF;
    SELECT p_id AS CollegeID;

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_save_major$$
CREATE PROCEDURE sp_save_major(IN p_actor INT, IN p_id INT, IN p_college INT, IN p_name VARCHAR(100), IN p_status VARCHAR(16))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_actor=NULL;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;

    IF NOT COALESCE(TRIM(p_name)<>'' AND p_status IN ('Active','Inactive'),FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid major details';
    END IF;
    IF p_id IS NULL THEN INSERT INTO major(CollegeID,MajorName,Status) VALUES(p_college,TRIM(p_name),p_status); SET p_id=LAST_INSERT_ID();
    ELSE
        IF NOT EXISTS(SELECT 1 FROM major WHERE MajorID=p_id FOR UPDATE) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Major not found'; END IF;
        UPDATE major SET CollegeID=p_college,MajorName=TRIM(p_name),Status=p_status WHERE MajorID=p_id;
    END IF;
    SELECT p_id AS MajorID;

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_save_admission_period$$
CREATE PROCEDURE sp_save_admission_period(IN p_actor INT, IN p_id INT, IN p_year CHAR(9), IN p_status VARCHAR(16))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor INT;
    DECLARE v_old_year CHAR(9);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_actor=NULL;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;

    IF NOT COALESCE(p_year REGEXP '^[0-9]{4}-[0-9]{4}$' AND CAST(RIGHT(p_year,4) AS UNSIGNED)=CAST(LEFT(p_year,4) AS UNSIGNED)+1
       AND p_status IN ('Planned','Open','Closed'),FALSE) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid academic year or period status'; END IF;
    IF p_id IS NULL THEN
        INSERT INTO admission_period(AcademicYear,OpeningDate,ClosingDate,Status)
        VALUES(p_year,CONCAT(CAST(LEFT(p_year,4) AS UNSIGNED)-1,'-10-15'),CONCAT(LEFT(p_year,4),'-08-15'),p_status);
        SET p_id=LAST_INSERT_ID();
    ELSE
        SELECT AcademicYear INTO v_old_year FROM admission_period WHERE AdmissionPeriodID=p_id FOR UPDATE;
        IF v_old_year IS NULL OR v_old_year<>p_year THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Annual intake identity is immutable'; END IF;
        UPDATE admission_period SET Status=p_status WHERE AdmissionPeriodID=p_id;
    END IF;
    SELECT p_id AS AdmissionPeriodID;

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_set_period_major$$
CREATE PROCEDURE sp_set_period_major(IN p_actor INT, IN p_period INT, IN p_major INT, IN p_available TINYINT)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_actor=NULL;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;

    IF NOT COALESCE(p_available IN (0,1),FALSE)
       OR NOT EXISTS(SELECT 1 FROM admission_period WHERE AdmissionPeriodID=p_period FOR UPDATE)
       OR NOT EXISTS(SELECT 1 FROM major WHERE MajorID=p_major FOR SHARE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid period or major';
    END IF;
    IF p_available=1 THEN
        INSERT INTO admission_period_major(AdmissionPeriodID,MajorID) VALUES(p_period,p_major)
        ON DUPLICATE KEY UPDATE MajorID=MajorID;
    ELSE
        IF EXISTS(SELECT 1 FROM application a JOIN application_preference f USING(ApplicationID)
           WHERE a.AdmissionPeriodID=p_period AND f.MajorID=p_major AND a.SubmittedAt IS NOT NULL) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Annual major referenced by submitted case';
        END IF;
        DELETE FROM admission_period_major WHERE AdmissionPeriodID=p_period AND MajorID=p_major;
    END IF;

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_save_high_school$$
CREATE PROCEDURE sp_save_high_school(IN p_actor INT, IN p_id INT, IN p_name VARCHAR(150), IN p_country VARCHAR(60), IN p_city VARCHAR(80), IN p_vin TINYINT)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor,v_old INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_actor=NULL;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;

    IF NOT COALESCE(TRIM(p_name)<>'' AND TRIM(p_country)<>'' AND TRIM(p_city)<>'' AND p_vin IN (0,1),FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid school details';
    END IF;
    IF p_id IS NULL THEN
        INSERT INTO high_school(SchoolName,Country,City,IsVinschool) VALUES(TRIM(p_name),TRIM(p_country),TRIM(p_city),p_vin);
        SET p_id=LAST_INSERT_ID();
    ELSE
        SELECT IsVinschool INTO v_old FROM high_school WHERE HighSchoolID=p_id FOR UPDATE;
        IF v_old IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='School not found'; END IF;
        IF v_old<>p_vin AND EXISTS(SELECT 1 FROM academic_record r JOIN application a USING(ApplicationID) WHERE r.HighSchoolID=p_id AND a.SubmittedAt IS NOT NULL) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Cannot change classification used by a submitted record';
        END IF;
        UPDATE high_school SET SchoolName=TRIM(p_name),Country=TRIM(p_country),City=TRIM(p_city),IsVinschool=p_vin WHERE HighSchoolID=p_id;
    END IF;
    SELECT p_id AS HighSchoolID;

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_save_scholarship$$
CREATE PROCEDURE sp_save_scholarship(IN p_actor INT, IN p_id INT, IN p_name VARCHAR(150), IN p_rule VARCHAR(32), IN p_rate DECIMAL(5,2), IN p_scope VARCHAR(24), IN p_criteria TEXT, IN p_mode VARCHAR(16), IN p_status VARCHAR(16), IN p_major_ids JSON)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor,v_major INT;
    DECLARE v_i INT DEFAULT 0;
    DECLARE v_category VARCHAR(24);
    DECLARE v_item JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_actor=NULL;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;

    IF NOT COALESCE(TRIM(p_name)<>'' AND TRIM(p_criteria)<>'' AND p_rule IN
           ('PresidentsExcellence','ProvostsMerit','DeansDistinction','DisciplinesHonor','SpecialAcademic','WomenInTech','VinschoolVinUni','VingroupFamily')
       AND p_rate>0 AND p_rate<=100 AND p_scope IN ('AllMajors','SelectedMajors')
       AND p_mode IN ('Limited','Unlimited') AND p_status IN ('Draft','Active','Inactive')
       AND JSON_TYPE(p_major_ids)='ARRAY',FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid scholarship configuration';
    END IF;
    SET v_category=IF(p_rule IN ('PresidentsExcellence','ProvostsMerit','DeansDistinction','DisciplinesHonor'),'MeritBased','SpecialEncouragement');
    IF (p_scope='AllMajors' AND JSON_LENGTH(p_major_ids)<>0)
       OR (p_scope='SelectedMajors' AND JSON_LENGTH(p_major_ids)=0 AND p_status='Active') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active SelectedMajors needs explicit majors; AllMajors must have no links';
    END IF;
    IF p_id IS NULL THEN
        INSERT INTO scholarship(ScholarshipName,Category,RuleCode,DiscountPercent,EligibilityScope,EligibilityCriteria,CapacityMode,Status)
        VALUES(TRIM(p_name),v_category,p_rule,p_rate,p_scope,p_criteria,p_mode,p_status);
        SET p_id=LAST_INSERT_ID();
    ELSE
        IF NOT EXISTS(SELECT 1 FROM scholarship WHERE ScholarshipID=p_id FOR UPDATE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Scholarship not found';
        END IF;
        IF EXISTS(SELECT 1 FROM scholarship_award w JOIN admission_offer o USING(OfferID)
            JOIN application a USING(ApplicationID) WHERE w.ScholarshipID=p_id AND o.OfferStatus='Approved' AND a.Status='Interview') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Pending approval: create a new configuration rather than edit this one';
        END IF;
        UPDATE scholarship SET ScholarshipName=TRIM(p_name),Category=v_category,RuleCode=p_rule,
            DiscountPercent=p_rate,EligibilityScope=p_scope,EligibilityCriteria=p_criteria,CapacityMode=p_mode,Status=p_status
        WHERE ScholarshipID=p_id;
        DELETE FROM scholarship_major WHERE ScholarshipID=p_id;
    END IF;
    WHILE v_i<JSON_LENGTH(p_major_ids) DO
        SET v_item=JSON_EXTRACT(p_major_ids,CONCAT('$[',v_i,']'));
        IF NOT COALESCE(JSON_TYPE(v_item)='INTEGER' AND CAST(v_item AS SIGNED) BETWEEN 1 AND 2147483647,FALSE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected positive integer major IDs';
        END IF;
        SET v_major=CAST(v_item AS SIGNED);
        IF NOT EXISTS(SELECT 1 FROM major WHERE MajorID=v_major AND (Status='Active' OR p_status<>'Active') FOR SHARE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Major not available';
        END IF;
        INSERT INTO scholarship_major(ScholarshipID,MajorID) VALUES(p_id,v_major);
        SET v_i=v_i+1;
    END WHILE;
    SELECT p_id AS ScholarshipID;

    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sp_set_account_status$$
CREATE PROCEDURE sp_set_account_status(IN p_actor INT, IN p_user INT, IN p_status VARCHAR(16))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_actor INT;
    DECLARE v_old VARCHAR(16);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET SESSION time_zone='+07:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SET v_actor=NULL;
    SELECT d.UserID INTO v_actor FROM administrator d JOIN `user` u USING(UserID)
    WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active' FOR SHARE;
    IF v_actor IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Active administrator required'; END IF;

    IF NOT COALESCE(p_status IN ('Active','Suspended','Deactivated'),FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid account status';
    END IF;
    SELECT AccountStatus INTO v_old FROM `user` WHERE UserID=p_user FOR UPDATE;
    IF v_old IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Account not found'; END IF;
    -- Only the active assignee can act on a case, so open work must be finished or reassigned first.
    IF p_status<>'Active' AND EXISTS(SELECT 1 FROM application a LEFT JOIN admission_offer o USING(ApplicationID)
        WHERE a.AssignedAdminID=p_user AND (a.Status IN ('Submitted','UnderReview','Interview')
          OR (o.OfferStatus='Accepted' AND o.DiscountAppliedAt IS NULL))) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Reassign or finish the open cases of this administrator first';
    END IF;
    IF v_old<>p_status THEN
        UPDATE `user` SET AccountStatus=p_status WHERE UserID=p_user;
        IF p_status<>'Active' THEN DELETE FROM password_reset_token WHERE UserID=p_user AND UsedAt IS NULL; END IF;
        INSERT INTO security_event_log(UserID,EventType,EventResult,TargetResource,CreatedAt)
        VALUES(p_actor,'ACCOUNT_STATUS_CHANGE','Success',CONCAT('User:',p_user),UTC_TIMESTAMP());
    END IF;

    COMMIT;
END$$

DELIMITER ;
