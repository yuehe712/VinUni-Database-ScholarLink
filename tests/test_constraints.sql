-- Phase 3, Tasks 1–2. Run ONLY on the disposable scholarlink server.
-- mysql --init-command="SET @phase3_isolated=1" ... < tests/test_constraints.sql
-- All fixture DML is rolled back, including trigger history. Auto-increment gaps are harmless.
-- The two temporary testing routines are removed on normal completion; no original SQL is altered.
USE scholarlink;
SET SESSION time_zone='+07:00';
SET SESSION sql_mode='STRICT_TRANS_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
CREATE TEMPORARY TABLE phase3_constraint_results (
    TestID VARCHAR(20) PRIMARY KEY, Scenario VARCHAR(160), Expected VARCHAR(60),
    Actual VARCHAR(100), Status VARCHAR(8)
) ENGINE=MEMORY;
DELIMITER $$
CREATE PROCEDURE phase3_constraint_check(IN tid VARCHAR(20), IN scenario VARCHAR(160), IN stmt TEXT, IN expected INT)
BEGIN
    DECLARE got INT DEFAULT 0;
    SET @phase3_stmt=stmt;
    PREPARE phase3_p FROM @phase3_stmt;
    SAVEPOINT phase3_case;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION, 1265
            GET DIAGNOSTICS CONDITION 1 got=MYSQL_ERRNO;
        EXECUTE phase3_p;
    END;
    ROLLBACK TO SAVEPOINT phase3_case;
    RELEASE SAVEPOINT phase3_case;
    DEALLOCATE PREPARE phase3_p;
    INSERT INTO phase3_constraint_results VALUES(tid,scenario,IF(expected=0,'Success',CONCAT('MySQL errno ',expected)),
        IF(got=0,'Success',CONCAT('MySQL errno ',got)),IF(got=expected,'PASS','FAIL'));
END$$
CREATE PROCEDURE phase3_constraint_run()
BEGIN
    DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
    IF NOT (@phase3_isolated <=> 1) OR (SELECT COUNT(*) FROM application)<>1500 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Refusing: confirm fresh isolated seeded test instance';
    END IF;
    START TRANSACTION;
    SET @tag=REPLACE(UUID(),'-','');
    INSERT INTO `user`(Email,FullName,PasswordHash,Role) VALUES(CONCAT(@tag,'@phase3.invalid'),'Phase3 SQL fixture','not-a-login-hash','Applicant');
    SET @u=LAST_INSERT_ID();
    INSERT INTO applicant(UserID,ApplicantID) VALUES(@u,@u);
    SET @period=(SELECT MIN(AdmissionPeriodID) FROM admission_period);
    SET @major=(SELECT MIN(MajorID) FROM major);
    SET @school=(SELECT MIN(HighSchoolID) FROM high_school);
    SET @college=(SELECT CollegeID FROM major WHERE MajorID=@major);
    INSERT INTO application(ApplicantID,AdmissionPeriodID,LastChangedBy) VALUES(@u,@period,@u);
    SET @app=LAST_INSERT_ID();
    INSERT INTO profile_version(ApplicationID) VALUES(@app);
    INSERT INTO supporting_document(ApplicationID,DocumentType,FileReference) VALUES(@app,'CV',CONCAT('phase3/',@tag));
    SET @doc=LAST_INSERT_ID();
    INSERT INTO academic_record(ApplicationID,HighSchoolID,GradeLevel,Semester,GPA,GPAScale) VALUES(@app,@school,9,1,5,10);
    SET @record=LAST_INSERT_ID();
    INSERT INTO academic_document VALUES(@record,@doc);
    INSERT INTO application_preference(ApplicationID,MajorID,PreferenceRank) VALUES(@app,@major,1);
    SET @pref=LAST_INSERT_ID();
    SET @sch=(SELECT MIN(ScholarshipID) FROM scholarship WHERE CapacityMode='Limited');
    SET @slot=(SELECT MIN(SlotAllocationID) FROM scholarship_slot);
    SET @offer=(SELECT MIN(OfferID) FROM admission_offer WHERE IssuedAt IS NOT NULL);
    SET @otherdoc=(SELECT MIN(DocumentID) FROM supporting_document WHERE ApplicationID<>@app);
    SET @otheruser=(SELECT MIN(UserID) FROM applicant WHERE UserID<>@u AND IdentityNumberLookupHMAC IS NOT NULL);

    CALL phase3_constraint_check('DC01','Duplicate primary key','INSERT INTO college(CollegeID,CollegeName) VALUES(@college,CONCAT(@tag," college"))',1062);
    CALL phase3_constraint_check('DC02','Duplicate email','INSERT INTO `user`(Email,FullName,PasswordHash,Role) SELECT Email,"Duplicate","x","Applicant" FROM `user` WHERE UserID=@u',1062);
    CALL phase3_constraint_check('DC03','Mandatory name NULL','INSERT INTO college(CollegeName) VALUES(NULL)',1048);
    CALL phase3_constraint_check('DC04','Invalid account status ENUM','UPDATE `user` SET AccountStatus="Invalid" WHERE UserID=@u',1265);
    CALL phase3_constraint_check('DC05','GPA below zero','UPDATE academic_record SET GPA=-0.01 WHERE AcademicRecordID=@record',3819);
    CALL phase3_constraint_check('DC06','GPA above scale','UPDATE academic_record SET GPA=10.01 WHERE AcademicRecordID=@record',3819);
    CALL phase3_constraint_check('DC07','GPA lower boundary','UPDATE academic_record SET GPA=0 WHERE AcademicRecordID=@record',0);
    CALL phase3_constraint_check('DC08','GPA upper boundary','UPDATE academic_record SET GPA=10 WHERE AcademicRecordID=@record',0);
    CALL phase3_constraint_check('DC09','Zero GPA scale','UPDATE academic_record SET GPAScale=0 WHERE AcademicRecordID=@record',3819);
    CALL phase3_constraint_check('DC10','Rank zero','UPDATE application_preference SET PreferenceRank=0 WHERE PreferenceID=@pref',3819);
    CALL phase3_constraint_check('DC11','Rank four','UPDATE application_preference SET PreferenceRank=4 WHERE PreferenceID=@pref',3819);
    CALL phase3_constraint_check('DC12','Rank three allowed in draft','UPDATE application_preference SET PreferenceRank=3 WHERE PreferenceID=@pref',0);
    CALL phase3_constraint_check('DC13','Duplicate preference major','INSERT INTO application_preference(ApplicationID,MajorID,PreferenceRank) VALUES(@app,@major,2)',1062);
    CALL phase3_constraint_check('DC14','Duplicate annual application','INSERT INTO application(ApplicantID,AdmissionPeriodID,LastChangedBy) VALUES(@u,@period,@u)',1062);
    CALL phase3_constraint_check('DC15','Negative MaxSlots','UPDATE scholarship_slot SET MaxSlots=-1 WHERE SlotAllocationID=@slot',3819);
    CALL phase3_constraint_check('DC16','Zero capacity DDL boundary (owner only)','UPDATE scholarship_slot SET MaxSlots=0 WHERE SlotAllocationID=@slot',0);
    CALL phase3_constraint_check('DC17','Partial identity bundle','UPDATE applicant SET IdentityNumberEncrypted=REPEAT("x",16) WHERE UserID=@u',3819);
    CALL phase3_constraint_check('DC18','Full bundle shape accepted','UPDATE applicant SET IdentityNumberEncrypted=REPEAT("x",16),IdentityNumberIV=REPEAT("i",16),IdentityNumberMAC=REPEAT("m",32),IdentityNumberLookupHMAC=UNHEX(SHA2(@tag,256)) WHERE UserID=@u',0);
    CALL phase3_constraint_check('DC19','Duplicate identity lookup digest','UPDATE applicant a JOIN applicant b ON b.UserID=@otheruser SET a.IdentityNumberEncrypted=b.IdentityNumberEncrypted,a.IdentityNumberIV=b.IdentityNumberIV,a.IdentityNumberMAC=b.IdentityNumberMAC,a.IdentityNumberLookupHMAC=b.IdentityNumberLookupHMAC WHERE a.UserID=@u',1062);
    CALL phase3_constraint_check('DC20','Invalid calendar dates','INSERT INTO admission_period(AcademicYear,OpeningDate,ClosingDate) VALUES("2090-2091","2089-10-14","2090-08-15")',3819);
    CALL phase3_constraint_check('DC21','Exact calendar boundaries','INSERT INTO admission_period(AcademicYear,OpeningDate,ClosingDate) VALUES("2090-2091","2089-10-15","2090-08-15")',0);
    CALL phase3_constraint_check('DC22','Offer discount below floor','UPDATE admission_offer SET ApprovedDiscountPercent=34.99 WHERE OfferID=@offer',3819);
    CALL phase3_constraint_check('DC23','Offer discount above ceiling','UPDATE admission_offer SET ApprovedDiscountPercent=100.01 WHERE OfferID=@offer',3819);
    CALL phase3_constraint_check('DC24','Offer discount upper boundary','UPDATE admission_offer SET ApprovedDiscountPercent=100 WHERE OfferID=@offer',0);
    CALL phase3_constraint_check('DC25','Invalid offer deadline','UPDATE admission_offer SET ResponseDeadline=DATE_ADD(IssuedAt,INTERVAL 13 DAY) WHERE OfferID=@offer',3819);
    CALL phase3_constraint_check('DC26','Invalid token expiry interval','INSERT INTO password_reset_token(UserID,TokenHash,CreatedAt,ExpiresAt) VALUES(@u,UNHEX(SHA2(@tag,256)),NOW(),DATE_ADD(NOW(),INTERVAL 14 MINUTE))',3819);
    CALL phase3_constraint_check('DC27','Invalid activity date order','INSERT INTO extracurricular_activity(ApplicationID,ActivityName,StartDate,EndDate) VALUES(@app,"Test","2026-02-01","2026-01-01")',3819);
    CALL phase3_constraint_check('DC28','Invalid standardized-test expiry','INSERT INTO standardized_test_result(ApplicationID,TestName,ScoreOrLevel,ObtainedDate,ExpirationDate) VALUES(@app,"IELTS","7","2026-02-01","2026-01-01")',3819);
    CALL phase3_constraint_check('RI01','Nonexistent college FK','INSERT INTO major(CollegeID,MajorName) VALUES(-1,@tag)',1452);
    CALL phase3_constraint_check('RI02','Nonexistent school FK','UPDATE academic_record SET HighSchoolID=-1 WHERE AcademicRecordID=@record',1452);
    CALL phase3_constraint_check('RI03','Nonexistent period FK','INSERT INTO admission_period_major VALUES(-1,@major)',1452);
    CALL phase3_constraint_check('RI04','Referenced college deletion restricted','DELETE FROM college WHERE CollegeID=@college',1451);
    CALL phase3_constraint_check('RI05','Referenced document deletion restricted','DELETE FROM supporting_document WHERE DocumentID=@doc',1451);
    CALL phase3_constraint_check('RI06','Cross-profile evidence link rejected','INSERT INTO academic_document VALUES(@record,@otherdoc)',1644);
    CALL phase3_constraint_check('RI07','Duplicate link composite PK','INSERT INTO academic_document VALUES(@record,@doc)',1062);
    CALL phase3_constraint_check('RI08','Referenced applicant user deletion restricted','DELETE FROM `user` WHERE UserID=@u',1451);
    CALL phase3_constraint_check('RI09','Bad slot allocation FK','UPDATE award_slot SET SlotAllocationID=-1 LIMIT 1',1452);
    DELETE FROM academic_record WHERE AcademicRecordID=@record;
    INSERT INTO phase3_constraint_results VALUES('RI10','Child link cascades on unused draft academic record deletion','Zero linked rows',
        CONCAT((SELECT COUNT(*) FROM academic_document WHERE AcademicRecordID=@record),' linked rows'),
        IF(NOT EXISTS(SELECT 1 FROM academic_document WHERE AcademicRecordID=@record),'PASS','FAIL'));
    ROLLBACK;
END$$
DELIMITER ;
CALL phase3_constraint_run();
DROP PROCEDURE phase3_constraint_run;
DROP PROCEDURE phase3_constraint_check;
SELECT * FROM phase3_constraint_results ORDER BY TestID;
SELECT Status,COUNT(*) AS TestCount FROM phase3_constraint_results GROUP BY Status;
-- Raise a terminal SQL error on any assertion failure (NOT NULL deliberately rejects NULL).
CREATE TEMPORARY TABLE phase3_constraint_gate (Passed INT NOT NULL);
INSERT INTO phase3_constraint_gate SELECT IF(COUNT(*)=0,1,NULL) FROM phase3_constraint_results WHERE Status='FAIL';
DROP TEMPORARY TABLE phase3_constraint_gate;
DROP TEMPORARY TABLE phase3_constraint_results;
