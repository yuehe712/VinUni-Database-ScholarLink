-- ScholarLink | MySQL 8.0.16+ / InnoDB | Install after 01-04, before 06-07.
-- Run as a dedicated least-privilege routine owner. Reapply EXECUTE grants after reinstall.
-- Each CALL owns its transaction. Do not call inside another transaction.
-- Use one consistent session time zone. Retry deadlocks at the service boundary.

USE scholarlink;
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
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    IF NOT COALESCE((p_role IN ('Applicant','Administrator') AND TRIM(p_name)<>'' AND TRIM(p_hash)<>'' AND TRIM(p_email)<>''), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid account inputs';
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
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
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
    SELECT SubmittedName,SubmittedEmail,PhoneNumber,Gender,PersonalEssay
    INTO v_name,v_email,v_phone,v_gender,v_essay FROM profile_version
    WHERE ApplicationID=p_app FOR UPDATE;
    IF NOT COALESCE((TRIM(v_name)<>'' AND v_email LIKE '%_@_%._%' AND TRIM(v_phone)<>'' AND v_gender IS NOT NULL), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Complete name, email, phone and gender first';
    END IF;
    SET v_essay=TRIM(REGEXP_REPLACE(COALESCE(v_essay,''),'[[:space:]]+',' '));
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
    SELECT OpeningDate,ClosingDate INTO v_open,v_close FROM admission_period
    WHERE AdmissionPeriodID=v_period AND Status='Open' FOR SHARE;
    IF NOT COALESCE((v_user IS NOT NULL AND CURRENT_DATE BETWEEN v_open AND v_close), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Assignment unavailable or intake closed';
    END IF;
    UPDATE application SET Status='Submitted',SubmittedAt=NOW(),AssignedAdminID=v_admin,
        LastChangedBy=p_actor,LastChangedAt=NOW() WHERE ApplicationID=p_app;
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
    UPDATE application SET Status='Withdrawn', LastChangedBy=p_actor, LastChangedAt=NOW()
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
    UPDATE application SET Status='UnderReview', LastChangedBy=p_actor, LastChangedAt=NOW()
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
        VerifiedAt=NOW(),RejectionReason=IF(p_decision='Rejected',TRIM(p_reason),NULL)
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
        VerifiedAt=NOW(),RejectionReason=IF(p_decision='Rejected',TRIM(p_reason),NULL)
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
    UPDATE application SET Status='Rejected', LastChangedBy=p_actor, LastChangedAt=NOW()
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
    IF EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND VerificationStatus<>'Verified')
     OR EXISTS(SELECT 1 FROM applicant_reference WHERE ApplicationID=p_app AND VerificationStatus<>'Verified') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Every submitted document and reference must be verified';
    END IF;
    IF NOT COALESCE((p_when>NOW()), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Interview must be in the future';
    END IF;
    INSERT INTO interview(ApplicationID,ScheduledFor,ScheduledAt) VALUES(p_app,p_when,NOW());
    UPDATE application SET Status='Interview', LastChangedBy=p_actor, LastChangedAt=NOW()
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
    UPDATE interview SET Outcome=p_result, RecordedBy=p_actor, RecordedAt=NOW()
    WHERE ApplicationID=p_app AND ScheduledFor<=NOW()
      AND (Outcome IS NULL OR (Outcome='Waitlist' AND p_result IN ('Pass','Fail')));
    IF ROW_COUNT()<>1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Interview not due or decision already final';
    END IF;
    IF p_result='Fail' THEN
        SET @scholarlink_reason='Interview failed';
        UPDATE application SET Status='Rejected', LastChangedBy=p_actor, LastChangedAt=NOW()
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

-- SP12 | BR04, BR12-20, BR24
-- p_awards: JSON_ARRAY(3,9,10) with merit first, or JSON_ARRAY() for subsidy only.
-- p_confirmed=1 attests to manual review of recommendations, graduation, relationship
-- and free-text criteria not encoded in 01. Special rules use the seed catalogue names.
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
    DECLARE v_rate,v_base DECIMAL(5,2);
    DECLARE v_extra DECIMAL(15,2) DEFAULT 0;
    DECLARE v_kind,v_scope VARCHAR(32);
    DECLARE v_title VARCHAR(150);
    DECLARE v_item JSON;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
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
    IF EXISTS(SELECT 1 FROM supporting_document WHERE ApplicationID=p_app AND VerificationStatus<>'Verified')
     OR EXISTS(SELECT 1 FROM applicant_reference WHERE ApplicationID=p_app AND VerificationStatus<>'Verified') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Every submitted document and reference must be verified';
    END IF;
    IF NOT COALESCE((p_confirmed=1 AND JSON_TYPE(p_awards)='ARRAY'), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Confirm eligibility and supply a JSON array of scholarship IDs';
    END IF;
    SELECT MajorID INTO v_major FROM application_preference
    WHERE ApplicationID=p_app AND PreferenceID=p_preference FOR SHARE;
    IF v_major=0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Preference does not belong to application';
    END IF;
    -- Provisional row is invisible outside the transaction until all components pass.
    INSERT INTO admission_offer(ApplicationID,PreferenceID,ApprovedBy,ApprovedAt,ApprovedDiscountPercent)
    VALUES(p_app,p_preference,p_actor,NOW(),35);
    SET v_offer=LAST_INSERT_ID();
    SET v_base=35;
    WHILE v_i<JSON_LENGTH(p_awards) DO
        SET v_item=JSON_EXTRACT(p_awards,CONCAT('$[',v_i,']'));
        IF NOT COALESCE((JSON_TYPE(v_item)='INTEGER' AND CAST(v_item AS SIGNED) BETWEEN 1 AND 2147483647), FALSE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Each scholarship ID must be a positive integer';
        END IF;
        SET v_id=CAST(v_item AS SIGNED);
        SET v_title=NULL;
        SELECT ScholarshipName,Category,EligibilityScope,DiscountPercent
        INTO v_title,v_kind,v_scope,v_rate FROM scholarship
        WHERE ScholarshipID=v_id AND Status='Active' FOR SHARE;
        IF v_title IS NULL THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Unknown or inactive scholarship';
        END IF;
        IF (v_scope='SelectedMajors' OR v_title LIKE 'WIT%' OR v_title LIKE 'Women in Tech%'
            OR v_title LIKE 'Special Academic%') AND NOT EXISTS
            (SELECT 1 FROM scholarship_major WHERE ScholarshipID=v_id AND MajorID=v_major FOR SHARE) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Ineligible major';
        END IF;
        IF (v_title LIKE 'WIT%' OR v_title LIKE 'Women in Tech%') AND NOT EXISTS
            (SELECT 1 FROM profile_version WHERE ApplicationID=p_app AND Gender='Female') THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'WIT eligibility not met';
        END IF;
        IF v_title LIKE 'Vinschool%' AND NOT EXISTS
            (SELECT 1 FROM academic_record r JOIN high_school h USING(HighSchoolID)
             WHERE r.ApplicationID=p_app AND r.GradeLevel=12 AND h.IsVinschool=1) THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Grade 12 Vinschool record required';
        END IF;
        IF v_title LIKE 'Vingroup Family%' AND NOT EXISTS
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

-- SP13 | BR11-12, BR19-24
DROP PROCEDURE IF EXISTS sp_issue_offer$$
CREATE PROCEDURE sp_issue_offer(
    IN p_actor INT,
    IN p_offer INT,
    IN p_deadline DATETIME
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
    DECLARE v_deadline DATETIME;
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
    SELECT m.CollegeID,o.ApprovedDiscountPercent INTO v_college,v_total
    FROM admission_offer o JOIN application_preference f ON f.PreferenceID=o.PreferenceID
    JOIN major m ON m.MajorID=f.MajorID
    WHERE o.OfferID=p_offer AND f.ApplicationID=p_app AND o.ApprovedBy=p_actor FOR SHARE;
    IF NOT COALESCE((v_college IS NOT NULL AND v_total BETWEEN 35 AND 100 AND EXISTS(SELECT 1 FROM interview WHERE ApplicationID=p_app AND Outcome='Pass')), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Invalid approval or interview';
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
        SET v_required=v_required+(v_mode='Limited');
        SET v_prev=v_config;
    END LOOP;
    SELECT COUNT(CASE WHEN s.Category='MeritBased' THEN 1 END),
           LEAST(100,COALESCE(MAX(CASE WHEN s.Category='MeritBased' THEN w.ApprovedDiscountPercent END),35)
              +COALESCE(SUM(CASE WHEN s.Category='SpecialEncouragement' THEN w.ApprovedDiscountPercent END),0))
    INTO v_count,v_expected FROM scholarship_award w JOIN scholarship s USING(ScholarshipID)
    WHERE w.OfferID=p_offer;
    IF v_count>1 OR v_total<>v_expected OR EXISTS(SELECT 1 FROM award_slot l JOIN scholarship_award w USING(ScholarshipAwardID) WHERE w.OfferID=p_offer) THEN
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
    IF NOT COALESCE((p_deadline>NOW()), FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Response deadline must be in the future';
    END IF;
    UPDATE admission_offer SET OfferStatus='Issued',IssuedAt=NOW(),IssuedBy=p_actor,
        ResponseDeadline=p_deadline WHERE OfferID=p_offer;
    UPDATE application SET Status='Offered', LastChangedBy=p_actor, LastChangedAt=NOW()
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
    DECLARE v_deadline DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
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
    UPDATE admission_offer SET OfferStatus=IF(p_action='Accept','Accepted','Declined'),
        RespondedBy=p_actor,RespondedAt=NOW()
    WHERE OfferID=p_offer AND OfferStatus='Issued' AND NOW()<ResponseDeadline;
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
    DECLARE v_deadline DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        SET @scholarlink_reason = NULL;
        RESIGNAL;
    END;

    SET @scholarlink_reason = NULL;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    expiry_loop: LOOP
        SELECT MIN(OfferID) INTO p_offer FROM admission_offer
        WHERE OfferID>v_last AND OfferStatus='Issued' AND ResponseDeadline<=NOW();
        IF p_offer IS NULL THEN LEAVE expiry_loop; END IF;
        SET v_last=p_offer;
        SET v_status=NULL;
        SELECT OfferStatus,ResponseDeadline INTO v_status,v_deadline
        FROM admission_offer WHERE OfferID=p_offer FOR UPDATE;
        IF v_status='Issued' AND v_deadline<=NOW() THEN
            SET v_prev=0;
            slot_loop: LOOP
                SELECT MIN(l.SlotAllocationID) INTO v_slot FROM award_slot l
                JOIN scholarship_award w USING(ScholarshipAwardID)
                WHERE w.OfferID=p_offer AND l.SlotAllocationID>v_prev;
                IF v_slot IS NULL THEN LEAVE slot_loop; END IF;
                SELECT MaxSlots INTO v_limit FROM scholarship_slot WHERE SlotAllocationID=v_slot FOR UPDATE;
                SET v_prev=v_slot;
            END LOOP;
            UPDATE admission_offer SET OfferStatus='Expired',ExpiredAt=NOW()
            WHERE OfferID=p_offer AND OfferStatus='Issued' AND ResponseDeadline<=NOW();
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
    UPDATE admission_offer SET DiscountAppliedBy=p_actor,DiscountAppliedAt=NOW()
    WHERE OfferID=p_offer AND DiscountAppliedAt IS NULL AND DiscountAppliedBy IS NULL;
    IF ROW_COUNT()<>1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Discount already applied';
    END IF;
    SET @scholarlink_reason = NULL;
    COMMIT;

END$$

DELIMITER ;
