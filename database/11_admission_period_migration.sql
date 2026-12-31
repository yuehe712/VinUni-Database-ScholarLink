-- ScholarLink | MySQL 8.0.18+ | BR08 calendar migration for an EXISTING database.
-- New installations do not need this file: 01_schema.sql and 02_seed_data.sql already hold the corrected calendar.
-- Preferred use: python -m backend.migrate_admission_periods. It runs this file and also refreshes the three
-- stored procedures that use the calendar. To run it alone, back up and select the target schema first.
-- Window for AcademicYear YYYY-YYYY+1: October 15 of YYYY-1 through August 15 of YYYY, both inclusive.
-- Keeps every row, ID and submission timestamp. Safe to run again.
-- MySQL commits DDL implicitly, so ck_admission_period_3 is replaced outside the data transaction.
-- If the data transaction fails it is rolled back and the previous check is restored.
SET SESSION time_zone='+07:00';
SET SESSION sql_mode='STRICT_TRANS_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';
DROP PROCEDURE IF EXISTS sl_migrate_admission_periods;
DELIMITER $$
CREATE PROCEDURE sl_migrate_admission_periods()
MODIFIES SQL DATA
BEGIN
    DECLARE v_today DATE DEFAULT DATE(SYSDATE());
    DECLARE v_first,v_dropped BOOLEAN DEFAULT FALSE;
    DECLARE v_apps,v_apps_after,v_target,v_prior INT;
    DECLARE v_stamp,v_stamp_after DECIMAL(40,0);
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        IF v_dropped AND v_first THEN
          BEGIN
            -- Rows from any other earlier calendar cannot satisfy it; running the file again then completes the change.
            DECLARE CONTINUE HANDLER FOR SQLEXCEPTION BEGIN END;
            ALTER TABLE admission_period ADD CONSTRAINT ck_admission_period_3 CHECK (MONTH(OpeningDate)=3 AND DAYOFMONTH(OpeningDate)=15
                AND MONTH(ClosingDate)=8 AND DAYOFMONTH(ClosingDate)=15
                AND YEAR(OpeningDate)=YEAR(ClosingDate)
                AND YEAR(OpeningDate)=CAST(SUBSTRING(AcademicYear,1,4) AS UNSIGNED)
                AND CAST(SUBSTRING(AcademicYear,6,4) AS UNSIGNED)=YEAR(OpeningDate)+1);
          END;
        END IF;
        RESIGNAL;
    END;

    -- Preserve the documented period IDs. Stop before any change if they mean something else here.
    IF (SELECT COUNT(*) FROM admission_period WHERE (AdmissionPeriodID,AcademicYear) IN
        ((1,'2024-2025'),(2,'2025-2026'),(3,'2026-2027')))<>3 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Expected admission periods 1-3 were not found';
    END IF;

    -- True only on the first run, while any row still uses other dates.
    SET v_first=EXISTS(SELECT 1 FROM admission_period
        WHERE OpeningDate<>CONCAT(CAST(LEFT(AcademicYear,4) AS UNSIGNED)-1,'-10-15')
           OR ClosingDate<>CONCAT(LEFT(AcademicYear,4),'-08-15'));
    IF v_first AND EXISTS(SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
        WHERE CONSTRAINT_SCHEMA=DATABASE() AND TABLE_NAME='admission_period' AND CONSTRAINT_NAME='ck_admission_period_3') THEN
        ALTER TABLE admission_period DROP CHECK ck_admission_period_3;
        SET v_dropped=TRUE;
    END IF;

    DROP TEMPORARY TABLE IF EXISTS sl_period_before;
    DROP TEMPORARY TABLE IF EXISTS sl_period_map;
    CREATE TEMPORARY TABLE sl_period_before (AdmissionPeriodID INT PRIMARY KEY, Applications INT NOT NULL, Submitted INT NOT NULL);
    CREATE TEMPORARY TABLE sl_period_map (
        ApplicationID INT PRIMARY KEY, ApplicantID INT NOT NULL, SubmittedAt DATETIME NOT NULL,
        OldPeriodID INT NOT NULL, NewPeriodID INT NULL, Result VARCHAR(60) NOT NULL);

    START TRANSACTION;
    SELECT COUNT(*) INTO v_prior FROM admission_period FOR UPDATE;
    SELECT COUNT(*),COALESCE(SUM(CRC32(CONCAT_WS('|',ApplicationID,ApplicantID,Status,SubmittedAt))),0)
    INTO v_apps,v_stamp FROM application FOR UPDATE;
    INSERT INTO sl_period_before
    SELECT AdmissionPeriodID,COUNT(*),COUNT(SubmittedAt) FROM application GROUP BY AdmissionPeriodID;

    -- 1. Dates of every existing period. Status is reset only on the first run, so a later early closure is kept.
    UPDATE admission_period
    SET OpeningDate=CONCAT(CAST(LEFT(AcademicYear,4) AS UNSIGNED)-1,'-10-15'),
        ClosingDate=CONCAT(LEFT(AcademicYear,4),'-08-15');
    UPDATE admission_period
    SET Status=CASE WHEN v_today>ClosingDate THEN 'Closed'
                    WHEN v_first AND v_today>=OpeningDate THEN 'Open' ELSE Status END;

    -- 2. Academic year 2027-2028 with the majors of the preceding intake. ID 4 when it is free.
    IF NOT EXISTS(SELECT 1 FROM admission_period WHERE AcademicYear='2027-2028') THEN
        SET v_target=IF(EXISTS(SELECT 1 FROM admission_period WHERE AdmissionPeriodID=4),NULL,4);
        INSERT INTO admission_period(AdmissionPeriodID,AcademicYear,OpeningDate,ClosingDate,Status)
        VALUES(v_target,'2027-2028','2026-10-15','2027-08-15',
               CASE WHEN v_today>'2027-08-15' THEN 'Closed' WHEN v_today<'2026-10-15' THEN 'Planned' ELSE 'Open' END);
        SELECT AdmissionPeriodID INTO v_target FROM admission_period WHERE AcademicYear='2027-2028';
        INSERT INTO admission_period_major(AdmissionPeriodID,MajorID)
        SELECT v_target,pm.MajorID FROM admission_period_major pm JOIN major m USING(MajorID)
        WHERE pm.AdmissionPeriodID=3 AND m.Status='Active';
    END IF;

    -- 3. Match each submission to the window containing its Vietnam submission date.
    INSERT INTO sl_period_map
    SELECT a.ApplicationID,a.ApplicantID,a.SubmittedAt,a.AdmissionPeriodID,y.AdmissionPeriodID,
        CASE WHEN y.AdmissionPeriodID IS NULL THEN 'Outside all windows'
             WHEN y.AdmissionPeriodID=a.AdmissionPeriodID THEN 'Already correct'
             WHEN EXISTS(SELECT 1 FROM application o WHERE o.ApplicantID=a.ApplicantID AND o.AdmissionPeriodID=y.AdmissionPeriodID)
                 THEN 'Not moved: applicant already has that intake'
             WHEN EXISTS(SELECT 1 FROM application_preference f WHERE f.ApplicationID=a.ApplicationID AND NOT EXISTS(
                 SELECT 1 FROM admission_period_major pm WHERE pm.AdmissionPeriodID=y.AdmissionPeriodID AND pm.MajorID=f.MajorID))
                 THEN 'Not moved: major not offered in that intake'
             WHEN EXISTS(SELECT 1 FROM admission_offer o JOIN scholarship_award w USING(OfferID)
                 JOIN award_slot l USING(ScholarshipAwardID) WHERE o.ApplicationID=a.ApplicationID)
                 THEN 'Not moved: holds an annual scholarship slot'
             ELSE 'Reassigned' END
    FROM application a LEFT JOIN admission_period y ON DATE(a.SubmittedAt) BETWEEN y.OpeningDate AND y.ClosingDate
    WHERE a.SubmittedAt IS NOT NULL;
    -- Runtime users may never move an application, so TR04 blocks it. The Python runner lifts TR04 only when needed.
    IF EXISTS(SELECT 1 FROM sl_period_map WHERE Result='Reassigned')
       AND EXISTS(SELECT 1 FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA=DATABASE()
                  AND TRIGGER_NAME='trg_application_before_update') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Reassignment needed: use python -m backend.migrate_admission_periods';
    END IF;
    UPDATE application a JOIN sl_period_map p USING(ApplicationID)
    SET a.AdmissionPeriodID=p.NewPeriodID WHERE p.Result='Reassigned';

    -- 4. Verify before commit.
    SELECT COUNT(*),COALESCE(SUM(CRC32(CONCAT_WS('|',ApplicationID,ApplicantID,Status,SubmittedAt))),0)
    INTO v_apps_after,v_stamp_after FROM application;
    IF v_apps<>v_apps_after OR v_stamp<>v_stamp_after THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Application records changed unexpectedly';
    END IF;
    IF EXISTS(SELECT 1 FROM scholarship_award w JOIN award_slot l USING(ScholarshipAwardID)
        JOIN scholarship_slot b USING(SlotAllocationID) JOIN admission_offer o ON o.OfferID=w.OfferID
        JOIN application a USING(ApplicationID) WHERE b.AdmissionPeriodID<>a.AdmissionPeriodID) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='An award would use a slot from another intake';
    END IF;
    COMMIT;

    IF NOT EXISTS(SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
        WHERE CONSTRAINT_SCHEMA=DATABASE() AND TABLE_NAME='admission_period' AND CONSTRAINT_NAME='ck_admission_period_3') THEN
        SET v_first=FALSE;
        ALTER TABLE admission_period ADD CONSTRAINT ck_admission_period_3 CHECK (MONTH(OpeningDate)=10 AND DAYOFMONTH(OpeningDate)=15
            AND MONTH(ClosingDate)=8 AND DAYOFMONTH(ClosingDate)=15
            AND YEAR(ClosingDate)=YEAR(OpeningDate)+1
            AND YEAR(ClosingDate)=CAST(SUBSTRING(AcademicYear,1,4) AS UNSIGNED)
            AND CAST(SUBSTRING(AcademicYear,6,4) AS UNSIGNED)=YEAR(ClosingDate)+1);
    END IF;

    -- Results: periods, application counts before and after, mapping summary, submissions left as recorded.
    SELECT AdmissionPeriodID,AcademicYear,OpeningDate,ClosingDate,Status FROM admission_period ORDER BY AcademicYear;
    SELECT y.AdmissionPeriodID,y.AcademicYear,COALESCE(b.Applications,0) AS ApplicationsBefore,COUNT(a.ApplicationID) AS ApplicationsAfter,
           COALESCE(b.Submitted,0) AS SubmittedBefore,COUNT(a.SubmittedAt) AS SubmittedAfter
    FROM admission_period y LEFT JOIN sl_period_before b USING(AdmissionPeriodID)
    LEFT JOIN application a ON a.AdmissionPeriodID=y.AdmissionPeriodID
    GROUP BY y.AdmissionPeriodID,y.AcademicYear,b.Applications,b.Submitted ORDER BY y.AcademicYear;
    SELECT Result,COUNT(*) AS Applications FROM sl_period_map GROUP BY Result ORDER BY Result;
    SELECT p.ApplicationID,p.ApplicantID,y.AcademicYear AS RecordedIntake,p.SubmittedAt,a.Status,p.Result
    FROM sl_period_map p JOIN application a USING(ApplicationID) JOIN admission_period y ON y.AdmissionPeriodID=p.OldPeriodID
    WHERE p.Result NOT IN ('Already correct','Reassigned') ORDER BY p.ApplicationID;
    DROP TEMPORARY TABLE sl_period_before;
    DROP TEMPORARY TABLE sl_period_map;
END$$
DELIMITER ;
CALL sl_migrate_admission_periods();
DROP PROCEDURE sl_migrate_admission_periods;
