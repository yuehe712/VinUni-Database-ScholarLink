-- ScholarLink | Run as DBA after 00 and 01-06. See PHASE2.md.
-- Dedicated accounts only. Direct grants are reset on each run. No inherited roles.
USE scholarlink;
SET SESSION sql_mode='STRICT_TRANS_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'scholarlink_applicant'@'localhost';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'scholarlink_admin'@'localhost';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'scholarlink_reporting'@'localhost';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'scholarlink_auth'@'localhost';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'scholarlink_worker'@'localhost';

CREATE OR REPLACE DEFINER='scholarlink_owner'@'localhost' SQL SECURITY DEFINER
VIEW rpt_admission_statistics AS SELECT * FROM vw_admission_statistics;
GRANT SELECT ON scholarlink.rpt_admission_statistics TO 'scholarlink_reporting'@'localhost';

CREATE OR REPLACE DEFINER='scholarlink_owner'@'localhost' SQL SECURITY DEFINER
VIEW rpt_scholarship_slot_availability AS SELECT * FROM vw_scholarship_slot_availability;
GRANT SELECT ON scholarlink.rpt_scholarship_slot_availability TO 'scholarlink_reporting'@'localhost';

CREATE OR REPLACE DEFINER='scholarlink_owner'@'localhost' SQL SECURITY DEFINER
VIEW rpt_acceptance_rate AS SELECT * FROM vw_acceptance_rate;
GRANT SELECT ON scholarlink.rpt_acceptance_rate TO 'scholarlink_reporting'@'localhost';

CREATE OR REPLACE DEFINER='scholarlink_owner'@'localhost' SQL SECURITY DEFINER
VIEW rpt_discount_distribution AS SELECT * FROM vw_discount_distribution;
GRANT SELECT ON scholarlink.rpt_discount_distribution TO 'scholarlink_reporting'@'localhost';

DELIMITER $$

DROP PROCEDURE IF EXISTS sec_register$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_register(IN p_name VARCHAR(120), IN p_email VARCHAR(255), IN p_hash VARCHAR(255))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    IF p_hash IS NULL OR LEFT(BINARY p_hash,10) <> BINARY '$argon2id$' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected Argon2id hash';
    END IF;
    CALL sp_create_account(NULL,'Applicant',p_name,p_email,p_hash,NULL);
END$$

-- FR01, BR01 | Trusted authentication service only. p_actor comes from the signed-in administrator session.
DROP PROCEDURE IF EXISTS sec_create_admin$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_create_admin(IN p_actor INT, IN p_name VARCHAR(120), IN p_email VARCHAR(255),
    IN p_hash VARCHAR(255), IN p_employee VARCHAR(20))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    CALL sp_create_account(p_actor,'Administrator',p_name,p_email,p_hash,p_employee);
    INSERT INTO security_event_log(UserID,EventType,EventResult,TargetResource,CreatedAt)
    SELECT p_actor,'ADMIN_ACCOUNT_CREATED','Success',CONCAT('User:',UserID),UTC_TIMESTAMP()
    FROM `user` WHERE Email=TRIM(p_email);
    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sec_login_lookup$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_login_lookup(IN p_email VARCHAR(255))
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    -- Trusted authentication service only. Never return this result to the browser.
    SELECT UserID, Role, PasswordHash FROM `user`
    WHERE Email=p_email AND AccountStatus='Active';
END$$

DROP PROCEDURE IF EXISTS sec_session_status$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_session_status(IN p_actor INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    SELECT UserID,Role,AccountStatus FROM `user` WHERE UserID=p_actor;
END$$

DROP PROCEDURE IF EXISTS sec_applicant_cases$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_applicant_cases(IN p_actor INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    SELECT s.* FROM application a JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
    JOIN `user` u ON u.UserID=p_actor AND u.AccountStatus='Active' AND u.Role='Applicant'
    JOIN vw_application_summary s ON s.ApplicationID=a.ApplicationID
    WHERE ap.UserID=p_actor;
END$$

DROP PROCEDURE IF EXISTS sec_applicant_identity$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_applicant_identity(IN p_actor INT, IN p_app INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    -- Scoped to the case, but ciphertext and MAC binding belong to APPLICANT.UserID.
    SELECT a.ApplicationID,ap.UserID,ap.IdentityNumberEncrypted,ap.IdentityNumberIV,ap.IdentityNumberMAC
    FROM application a JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
    JOIN `user` u ON u.UserID=p_actor AND u.AccountStatus='Active' AND u.Role='Applicant'
    WHERE a.ApplicationID=p_app AND ap.UserID=p_actor;
END$$

DROP PROCEDURE IF EXISTS sec_admin_cases$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_admin_cases(IN p_actor INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    SELECT s.* FROM application a JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
    JOIN `user` u ON u.UserID=p_actor AND u.AccountStatus='Active' AND u.Role='Administrator'
    JOIN vw_application_summary s ON s.ApplicationID=a.ApplicationID
    WHERE a.AssignedAdminID=p_actor AND a.SubmittedAt IS NOT NULL;
END$$

DROP PROCEDURE IF EXISTS sec_admin_identity$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_admin_identity(IN p_actor INT, IN p_app INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    -- Scoped to the case, but ciphertext and MAC binding belong to APPLICANT.UserID.
    SELECT a.ApplicationID,ap.UserID,ap.IdentityNumberEncrypted,ap.IdentityNumberIV,ap.IdentityNumberMAC
    FROM application a JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
    JOIN `user` u ON u.UserID=p_actor AND u.AccountStatus='Active' AND u.Role='Administrator'
    WHERE a.ApplicationID=p_app AND a.AssignedAdminID=p_actor AND a.SubmittedAt IS NOT NULL;
END$$

DROP PROCEDURE IF EXISTS sec_save_identity$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_save_identity(
    IN p_actor INT, IN p_app INT, IN p_cipher BLOB, IN p_iv BLOB, IN p_mac BLOB, IN p_lookup BLOB)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_owner INT;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    -- Trusted crypto service supplies all four values; never takes them from arbitrary browser input.
    IF NOT COALESCE(OCTET_LENGTH(p_cipher) BETWEEN 16 AND 80 AND MOD(OCTET_LENGTH(p_cipher),16)=0
        AND OCTET_LENGTH(p_iv)=16 AND OCTET_LENGTH(p_mac)=32 AND OCTET_LENGTH(p_lookup)=32,FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid encrypted identity bundle';
    END IF;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID INTO v_owner FROM application WHERE ApplicationID=p_app AND Status='Draft' FOR UPDATE;
    IF v_owner IS NULL OR NOT EXISTS(SELECT 1 FROM applicant ap JOIN `user` u USING(UserID)
        WHERE ap.ApplicantID=v_owner AND ap.UserID=p_actor AND u.Role='Applicant'
          AND u.AccountStatus='Active' FOR UPDATE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Own active draft required';
    END IF;
    -- BR02, BR06: a submitted case shows this identity, so only the same number may be saved again.
    IF EXISTS(SELECT 1 FROM applicant ap JOIN application a USING(ApplicantID)
        WHERE ap.UserID=p_actor AND a.SubmittedAt IS NOT NULL
          AND ap.IdentityNumberLookupHMAC IS NOT NULL AND ap.IdentityNumberLookupHMAC<>p_lookup) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='The ID number is locked after your first submission';
    END IF;
    UPDATE applicant SET IdentityNumberEncrypted=p_cipher,IdentityNumberIV=p_iv,
        IdentityNumberMAC=p_mac,IdentityNumberLookupHMAC=p_lookup WHERE UserID=p_actor;
    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sec_log_event$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_log_event(IN p_actor INT, IN p_event VARCHAR(50), IN p_result VARCHAR(10),
    IN p_resource VARCHAR(255), IN p_ip VARCHAR(45))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    -- Only the trusted auth/event connection may append. Actor derived by server code.
    IF p_event IS NULL OR p_event NOT IN ('LOGIN_SUCCESS','LOGIN_FAILURE','LOGIN_THROTTLED',
      'LOGOUT','SESSION_TIMEOUT','SESSION_REVOKED','PASSWORD_RESET_REQUEST','PASSWORD_RESET_SUCCESS','PASSWORD_RESET_FAILURE',
      'PASSWORD_CHANGE','PASSWORD_CHANGE_FAILURE','ACCOUNT_STATUS_CHANGE','UNAUTHORIZED_ACCESS','IDENTITY_READ','IDENTITY_WRITE')
      OR p_result IS NULL OR p_result NOT IN ('Success','Failure')
      OR (p_event IN ('LOGIN_SUCCESS','PASSWORD_RESET_SUCCESS') AND p_result<>'Success')
      OR (p_event IN ('LOGIN_FAILURE','LOGIN_THROTTLED','PASSWORD_RESET_FAILURE','PASSWORD_CHANGE_FAILURE','UNAUTHORIZED_ACCESS') AND p_result<>'Failure') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid security event';
    END IF;
    IF p_resource IS NOT NULL AND NOT REGEXP_LIKE(p_resource,'^(User|Application|Offer|Document|Identity|Session|PasswordReset|Account|Catalogue|Audit)(:[0-9]{1,20})?$','c') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Use a safe resource type/ID only';
    END IF;
    IF p_ip IS NOT NULL AND INET6_ATON(p_ip) IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid IP address';
    END IF;
    INSERT INTO security_event_log(UserID,EventType,EventResult,TargetResource,IPAddress,CreatedAt)
    VALUES(p_actor,p_event,p_result,p_resource,p_ip,UTC_TIMESTAMP());
END$$

DROP PROCEDURE IF EXISTS sec_admin_queue$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_admin_queue(IN p_actor INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    SELECT q.* FROM vw_verification_queue q
    JOIN application a ON a.ApplicationID=q.ApplicationID
    JOIN `user` u ON u.UserID=a.AssignedAdminID
    WHERE u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active'
      AND a.SubmittedAt IS NOT NULL;
END$$


-- Restricted authentication service. The backend creates random token secrets, hashes them
-- outside MySQL, sends mail, uses a generic response, and revokes sessions after commit.
DROP PROCEDURE IF EXISTS sec_request_reset$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_request_reset(IN p_email VARCHAR(255), IN p_hash BLOB)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_user INT;
    DECLARE v_created DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    IF NOT COALESCE(OCTET_LENGTH(p_hash)=32,FALSE) THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected 32-byte token digest'; END IF;
    SET SESSION time_zone='+00:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT UserID INTO v_user FROM `user` WHERE Email=p_email AND AccountStatus='Active' FOR UPDATE;
    IF v_user IS NOT NULL THEN
        SET v_created=SYSDATE();
        INSERT INTO password_reset_token(UserID,TokenHash,CreatedAt,ExpiresAt)
        VALUES(v_user,p_hash,v_created,DATE_ADD(v_created,INTERVAL 15 MINUTE));
    END IF;
    -- No unknown-user email or token is logged. The auth service never discloses this result to client.
    INSERT INTO security_event_log(UserID,EventType,EventResult,TargetResource,CreatedAt)
    VALUES(v_user,'PASSWORD_RESET_REQUEST','Success','PasswordReset',SYSDATE());
    COMMIT;
    SELECT v_user AS DeliveryUserID;
END$$

DROP PROCEDURE IF EXISTS sec_redeem_reset$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_redeem_reset(IN p_token_hash BLOB, IN p_new_hash VARCHAR(255))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_user,v_active INT;
    DECLARE v_token BIGINT;
    DECLARE v_exp,v_now,v_used DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    IF NOT COALESCE(OCTET_LENGTH(p_token_hash)=32 AND LEFT(BINARY p_new_hash,10)=BINARY '$argon2id$' AND CHAR_LENGTH(p_new_hash)>=40,FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid reset input';
    END IF;
    SET SESSION time_zone='+00:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT UserID INTO v_user FROM password_reset_token WHERE TokenHash=p_token_hash;
    SELECT UserID INTO v_active FROM `user` WHERE UserID=v_user AND AccountStatus='Active' FOR UPDATE;
    IF v_active IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid or expired reset token'; END IF;
    SELECT ResetTokenID,ExpiresAt,UsedAt INTO v_token,v_exp,v_used FROM password_reset_token
       WHERE UserID=v_user AND TokenHash=p_token_hash FOR UPDATE;
    SET v_now=SYSDATE();
    IF v_token IS NULL OR v_used IS NOT NULL OR NOT COALESCE(v_now<v_exp,FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid or expired reset token';
    END IF;
    UPDATE password_reset_token SET UsedAt=v_now WHERE ResetTokenID=v_token AND UsedAt IS NULL;
    IF ROW_COUNT()<>1 THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid or expired reset token'; END IF;
    UPDATE `user` SET PasswordHash=p_new_hash WHERE UserID=v_user;
    DELETE FROM password_reset_token WHERE UserID=v_user AND UsedAt IS NULL;
    INSERT INTO security_event_log(UserID,EventType,EventResult,TargetResource,CreatedAt)
    VALUES(v_user,'PASSWORD_RESET_SUCCESS','Success','PasswordReset',v_now);
    COMMIT;
    SELECT v_user AS UserIDToRevoke;
END$$

DROP PROCEDURE IF EXISTS sec_change_password$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_change_password(IN p_actor INT, IN p_expected_hash VARCHAR(255), IN p_new_hash VARCHAR(255))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_hash VARCHAR(255);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    -- Auth service verifies the supplied old password with Argon2id before calling.
    IF NOT COALESCE(LEFT(BINARY p_new_hash,10)=BINARY '$argon2id$' AND CHAR_LENGTH(p_new_hash)>=40,FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected encoded Argon2id hash';
    END IF;
    SET SESSION time_zone='+00:00';
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT PasswordHash INTO v_hash FROM `user` WHERE UserID=p_actor AND AccountStatus='Active' FOR UPDATE;
    IF v_hash IS NULL OR NOT (BINARY v_hash <=> BINARY p_expected_hash) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Password change denied';
    END IF;
    UPDATE `user` SET PasswordHash=p_new_hash WHERE UserID=p_actor;
    DELETE FROM password_reset_token WHERE UserID=p_actor AND UsedAt IS NULL;
    INSERT INTO security_event_log(UserID,EventType,EventResult,TargetResource,CreatedAt)
    VALUES(p_actor,'PASSWORD_CHANGE','Success','Account',SYSDATE());
    COMMIT;
    SELECT p_actor AS UserIDToRevoke;
END$$

-- Restricted service generates a separate safe event for failed credential operations
-- after a rejected transaction (do not roll back denial events with the business operation).
DROP PROCEDURE IF EXISTS sec_case_detail_core$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_case_detail_core(IN p_actor INT, IN p_app INT, IN p_role VARCHAR(20))
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    DECLARE v_owner,v_admin INT;
    DECLARE v_submitted DATETIME;
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    SET TRANSACTION ISOLATION LEVEL READ COMMITTED;
    START TRANSACTION;
    SELECT ApplicantID,AssignedAdminID,SubmittedAt INTO v_owner,v_admin,v_submitted FROM application WHERE ApplicationID=p_app FOR SHARE;
    IF v_owner IS NULL OR NOT EXISTS(SELECT 1 FROM `user` WHERE UserID=p_actor AND Role=p_role AND AccountStatus='Active' FOR SHARE)
      OR NOT COALESCE((p_role='Applicant' AND EXISTS(SELECT 1 FROM applicant WHERE ApplicantID=v_owner AND UserID=p_actor))
           OR (p_role='Administrator' AND v_admin=p_actor AND v_submitted IS NOT NULL),FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Case access denied';
    END IF;
    SELECT * FROM vw_application_summary WHERE ApplicationID=p_app;
    SELECT * FROM profile_version WHERE ApplicationID=p_app;
    SELECT g.GuardianType,v.* FROM guardian_version v JOIN guardian g USING(GuardianID) WHERE v.ApplicationID=p_app;
    SELECT PreferenceID,ApplicationID,MajorID,PreferenceRank FROM application_preference WHERE ApplicationID=p_app ORDER BY PreferenceRank;
    SELECT * FROM academic_record WHERE ApplicationID=p_app;
    SELECT * FROM extracurricular_activity WHERE ApplicationID=p_app;
    SELECT * FROM award_and_honor WHERE ApplicationID=p_app;
    SELECT * FROM standardized_test_result WHERE ApplicationID=p_app;
    SELECT * FROM supporting_document WHERE ApplicationID=p_app;
    SELECT * FROM applicant_reference WHERE ApplicationID=p_app;
    SELECT l.* FROM academic_document l JOIN academic_record r USING(AcademicRecordID) WHERE r.ApplicationID=p_app;
    SELECT l.* FROM activity_document l JOIN extracurricular_activity r USING(ActivityID) WHERE r.ApplicationID=p_app;
    SELECT l.* FROM award_document l JOIN award_and_honor r USING(AwardID) WHERE r.ApplicationID=p_app;
    SELECT l.* FROM test_result_document l JOIN standardized_test_result r USING(TestResultID) WHERE r.ApplicationID=p_app;
    SELECT * FROM vw_admission_offer_summary WHERE ApplicationID=p_app AND (p_role='Administrator' OR IssuedAt IS NOT NULL);
    IF p_role='Administrator' THEN
        SELECT * FROM application_status_history WHERE ApplicationID=p_app ORDER BY ChangedAt,HistoryID;
        SELECT * FROM interview WHERE ApplicationID=p_app;
        SELECT * FROM admission_offer WHERE ApplicationID=p_app;
        SELECT * FROM application_preference WHERE ApplicationID=p_app ORDER BY PreferenceRank;
    END IF;
    COMMIT;
END$$

DROP PROCEDURE IF EXISTS sec_applicant_detail$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_applicant_detail(IN p_actor INT, IN p_app INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN CALL sec_case_detail_core(p_actor,p_app,'Applicant'); END$$

DROP PROCEDURE IF EXISTS sec_admin_detail$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_admin_detail(IN p_actor INT, IN p_app INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN CALL sec_case_detail_core(p_actor,p_app,'Administrator'); END$$

DROP PROCEDURE IF EXISTS sec_admin_search$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_admin_search(
    IN p_actor INT, IN p_name VARCHAR(120), IN p_applicant INT, IN p_period INT,
    IN p_college INT, IN p_major INT, IN p_status VARCHAR(20), IN p_outcome VARCHAR(16),
    IN p_scholarship INT, IN p_discount_min DECIMAL(5,2), IN p_discount_max DECIMAL(5,2),
    IN p_sort VARCHAR(20), IN p_direction VARCHAR(4))
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    IF NOT COALESCE(p_sort IN ('SubmittedAt','Discount') AND p_direction IN ('ASC','DESC'),FALSE)
       OR (p_status IS NOT NULL AND p_status NOT IN ('Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn'))
       OR (p_outcome IS NOT NULL AND p_outcome NOT IN ('Pass','Fail','Waitlist'))
       OR (p_discount_min IS NOT NULL AND p_discount_max IS NOT NULL AND p_discount_min>p_discount_max) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid search filter or sort';
    END IF;
    SELECT s.*,o.OfferID,o.ApprovedDiscountPercent,o.OfferStatus
    FROM vw_application_summary s
    JOIN `user` u ON u.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active'
    LEFT JOIN admission_offer o ON o.ApplicationID=s.ApplicationID
    WHERE s.AssignedAdminID=p_actor AND s.SubmittedAt IS NOT NULL
      AND (p_name IS NULL OR LOCATE(p_name,s.ApplicantName)>0)
      AND (p_applicant IS NULL OR s.ApplicantID=p_applicant)
      AND (p_period IS NULL OR s.AdmissionPeriodID=p_period)
      AND (p_status IS NULL OR s.ApplicationStatus=p_status)
      AND (p_outcome IS NULL OR (s.Outcome=p_outcome AND (p_outcome<>'Waitlist' OR s.ApplicationStatus='Interview')))
      AND ((p_college IS NULL AND p_major IS NULL) OR EXISTS(
          SELECT 1 FROM application_preference f JOIN major m USING(MajorID)
          WHERE f.ApplicationID=s.ApplicationID AND (p_college IS NULL OR m.CollegeID=p_college)
            AND (p_major IS NULL OR m.MajorID=p_major)))
      AND (p_scholarship IS NULL OR EXISTS(SELECT 1 FROM scholarship_award w WHERE w.OfferID=o.OfferID AND w.ScholarshipID=p_scholarship))
      AND (p_discount_min IS NULL OR o.ApprovedDiscountPercent>=p_discount_min)
      AND (p_discount_max IS NULL OR o.ApprovedDiscountPercent<=p_discount_max)
    ORDER BY CASE WHEN p_sort='SubmittedAt' AND p_direction='ASC' THEN s.SubmittedAt END ASC,
             CASE WHEN p_sort='SubmittedAt' AND p_direction='DESC' THEN s.SubmittedAt END DESC,
             CASE WHEN p_sort='Discount' AND p_direction='ASC' THEN o.ApprovedDiscountPercent END ASC,
             CASE WHEN p_sort='Discount' AND p_direction='DESC' THEN o.ApprovedDiscountPercent END DESC,
             s.ApplicationID;
END$$

DROP PROCEDURE IF EXISTS sec_catalogue_core$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_catalogue_core(IN p_actor INT, IN p_role VARCHAR(20))
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    IF NOT EXISTS(SELECT 1 FROM `user` WHERE UserID=p_actor AND Role=p_role AND AccountStatus='Active') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Catalogue access denied';
    END IF;
    SELECT * FROM college;
    SELECT * FROM major WHERE p_role='Administrator' OR Status='Active';
    -- Current state follows the Vietnam calendar date. Staff can close an intake early.
    SELECT AdmissionPeriodID, AcademicYear, OpeningDate, ClosingDate,
           CASE WHEN Status='Closed' OR DATE(UTC_TIMESTAMP()+INTERVAL 7 HOUR)>ClosingDate THEN 'Closed'
                WHEN DATE(UTC_TIMESTAMP()+INTERVAL 7 HOUR)<OpeningDate THEN 'Planned'
                ELSE 'Open' END AS Status
    FROM admission_period;
    SELECT pm.* FROM admission_period_major pm JOIN major m USING(MajorID) WHERE p_role='Administrator' OR m.Status='Active';
    SELECT * FROM high_school;
    IF p_role='Administrator' THEN
        SELECT * FROM scholarship;
        SELECT * FROM scholarship_major;
        SELECT * FROM vw_scholarship_slot_availability;
    END IF;
END$$

DROP PROCEDURE IF EXISTS sec_applicant_catalogue$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_applicant_catalogue(IN p_actor INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN CALL sec_catalogue_core(p_actor,'Applicant'); END$$

DROP PROCEDURE IF EXISTS sec_admin_catalogue$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_admin_catalogue(IN p_actor INT)
READS SQL DATA SQL SECURITY DEFINER
BEGIN CALL sec_catalogue_core(p_actor,'Administrator'); END$$

-- Only restricted auth connection, after backend staff permission check. Never available to applicant DB account.
DROP PROCEDURE IF EXISTS sec_security_events$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_security_events(IN p_actor INT, IN p_user INT, IN p_from DATETIME, IN p_to DATETIME)
READS SQL DATA SQL SECURITY DEFINER
BEGIN
    IF NOT EXISTS(SELECT 1 FROM administrator d JOIN `user` u USING(UserID)
        WHERE d.UserID=p_actor AND u.Role='Administrator' AND u.AccountStatus='Active')
       OR p_from IS NULL OR p_to IS NULL OR p_from>p_to THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Authorized staff and bounded UTC interval required';
    END IF;
    SELECT * FROM security_event_log WHERE (p_user IS NULL OR UserID=p_user)
       AND CreatedAt>=p_from AND CreatedAt<p_to ORDER BY CreatedAt,EventID;
END$$

DELIMITER ;
-- SP01 public applicant creation remains wrapped. Auth and expiry are separate restricted service accounts.
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_cases TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_identity TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_queue TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_session_status TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_apply_discount TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_evaluate_preference TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_approve_offer TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_cancel_approval TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_issue_offer TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_record_interview_result TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_reject_application TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_schedule_interview TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_set_slot_capacity TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_start_review TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_verify_document TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_verify_reference TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_applicant_cases TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_applicant_identity TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_register TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_save_identity TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_session_status TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_create_application TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_respond_to_offer TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_submit_application TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_withdraw_application TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_draft_write TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_set_preferences TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_copy_prior_profile TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_applicant_detail TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_applicant_catalogue TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_reassign_application TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_save_college TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_save_major TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_save_admission_period TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_set_period_major TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_save_high_school TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_save_scholarship TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_search TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_detail TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_catalogue TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_create_admin TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_login_lookup TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_log_event TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_session_status TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_request_reset TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_redeem_reset TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_change_password TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_security_events TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_set_account_status TO 'scholarlink_auth'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_expire_offers TO 'scholarlink_worker'@'localhost';
SHOW GRANTS FOR 'scholarlink_auth'@'localhost';
SHOW GRANTS FOR 'scholarlink_worker'@'localhost';
SHOW GRANTS FOR 'scholarlink_owner'@'localhost';
SHOW GRANTS FOR 'scholarlink_applicant'@'localhost';
SHOW GRANTS FOR 'scholarlink_admin'@'localhost';
SHOW GRANTS FOR 'scholarlink_reporting'@'localhost';
