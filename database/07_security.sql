-- ScholarLink | Run as DBA after 00 and 01-06. See PHASE2.md.
-- Dedicated accounts only. Direct grants are reset on each run. No inherited roles.
USE scholarlink;
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'scholarlink_applicant'@'localhost';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'scholarlink_admin'@'localhost';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM 'scholarlink_reporting'@'localhost';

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
    -- An empty result denies access. Verify MAC in the service before decryption.
    SELECT p.ApplicationID,p.IdentityNumberEncrypted,p.IdentityNumberIV,p.IdentityNumberMAC
    FROM application a JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
    JOIN `user` u ON u.UserID=p_actor AND u.AccountStatus='Active' AND u.Role='Applicant'
    JOIN profile_version p ON p.ApplicationID=a.ApplicationID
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
    -- An empty result denies access. Verify MAC in the service before decryption.
    SELECT p.ApplicationID,p.IdentityNumberEncrypted,p.IdentityNumberIV,p.IdentityNumberMAC
    FROM application a JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
    JOIN `user` u ON u.UserID=p_actor AND u.AccountStatus='Active' AND u.Role='Administrator'
    JOIN profile_version p ON p.ApplicationID=a.ApplicationID
    WHERE a.ApplicationID=p_app AND a.AssignedAdminID=p_actor AND a.SubmittedAt IS NOT NULL;
END$$

DROP PROCEDURE IF EXISTS sec_save_identity$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_save_identity(IN p_actor INT, IN p_app INT, IN p_cipher BLOB, IN p_iv BLOB, IN p_mac BLOB)
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    IF NOT COALESCE(OCTET_LENGTH(p_cipher)=16 AND OCTET_LENGTH(p_iv)=16
                     AND OCTET_LENGTH(p_mac)=32,FALSE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid identity bundle';
    END IF;
    -- Caller must start a transaction. Lock application separately for TR06.
    IF @@session.autocommit <> 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Start a transaction first';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM application a
    JOIN applicant ap ON ap.ApplicantID=a.ApplicantID
    JOIN `user` u ON u.UserID=ap.UserID
    WHERE a.ApplicationID=p_app AND ap.UserID=p_actor AND u.Role='Applicant'
      AND u.AccountStatus='Active' AND a.Status='Draft' FOR UPDATE) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft access denied';
    END IF;
    UPDATE profile_version SET IdentityNumberEncrypted=p_cipher,IdentityNumberIV=p_iv,IdentityNumberMAC=p_mac
    WHERE ApplicationID=p_app;
    IF ROW_COUNT() <> 1 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft update denied or unchanged';
    END IF;
END$$

DROP PROCEDURE IF EXISTS sec_log_event$$
CREATE DEFINER='scholarlink_owner'@'localhost' PROCEDURE sec_log_event(IN p_actor INT, IN p_event VARCHAR(50), IN p_result VARCHAR(10),
    IN p_resource VARCHAR(255), IN p_ip VARCHAR(45))
MODIFIES SQL DATA SQL SECURITY DEFINER
BEGIN
    IF p_event IS NULL OR p_event NOT IN ('LOGIN_SUCCESS','LOGIN_FAILURE','LOGIN_THROTTLED',
      'LOGOUT','SESSION_TIMEOUT','SESSION_REVOKED','PASSWORD_RESET_REQUEST','PASSWORD_RESET_SUCCESS',
      'PASSWORD_CHANGE','ACCOUNT_STATUS_CHANGE','UNAUTHORIZED_ACCESS','IDENTITY_READ','IDENTITY_WRITE')
      OR p_result IS NULL OR p_result NOT IN ('Success','Failure') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Invalid security event';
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

DELIMITER ;
-- SP01 is wrapped. SP15 is reserved for owner maintenance.
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_cases TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_identity TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_admin_queue TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_log_event TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_session_status TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_apply_discount TO 'scholarlink_admin'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_approve_offer TO 'scholarlink_admin'@'localhost';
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
GRANT EXECUTE ON PROCEDURE scholarlink.sec_log_event TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_login_lookup TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_register TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_save_identity TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sec_session_status TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_create_application TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_respond_to_offer TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_submit_application TO 'scholarlink_applicant'@'localhost';
GRANT EXECUTE ON PROCEDURE scholarlink.sp_withdraw_application TO 'scholarlink_applicant'@'localhost';
SHOW GRANTS FOR 'scholarlink_owner'@'localhost';
SHOW GRANTS FOR 'scholarlink_applicant'@'localhost';
SHOW GRANTS FOR 'scholarlink_admin'@'localhost';
SHOW GRANTS FOR 'scholarlink_reporting'@'localhost';
