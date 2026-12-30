-- Apply only once to the isolated copy after 01–07.
ALTER TABLE college ADD COLUMN ShortCode VARCHAR(12) NULL UNIQUE,
  ADD COLUMN ActiveFlag BOOLEAN NOT NULL DEFAULT TRUE;
UPDATE college SET ShortCode=ELT(CollegeID,'CBM','CECS','CHS','CAS') WHERE CollegeID BETWEEN 1 AND 4;
CREATE TABLE web_case (
 ApplicationID INT PRIMARY KEY,
 Curriculum VARCHAR(120) NULL,
 DraftData JSON NULL,
 Revision INT NOT NULL DEFAULT 0,
 Prepared BOOLEAN NOT NULL DEFAULT FALSE,
 FOREIGN KEY(ApplicationID) REFERENCES application(ApplicationID)
) ENGINE=InnoDB;
INSERT INTO web_case(ApplicationID) SELECT ApplicationID FROM application;

CREATE TABLE web_file (
 FileKey CHAR(48) CHARACTER SET ascii COLLATE ascii_bin PRIMARY KEY,
 ApplicationID INT NOT NULL,
 OriginalName VARCHAR(160) NOT NULL,
 MediaType VARCHAR(64) NOT NULL,
 FileBytes MEDIUMBLOB NOT NULL,
 AddedAt DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
 FOREIGN KEY(ApplicationID) REFERENCES application(ApplicationID),
 CHECK (OCTET_LENGTH(FileBytes) BETWEEN 1 AND 5242880)
) ENGINE=InnoDB;

CREATE TABLE web_session (
 SessionHash BINARY(32) PRIMARY KEY, UserID INT NOT NULL,
 LastSeen DATETIME NOT NULL, FOREIGN KEY(UserID) REFERENCES `user`(UserID),
 INDEX(LastSeen)
) ENGINE=InnoDB;
CREATE TABLE web_attempt (
 Bucket BINARY(32) PRIMARY KEY, StartedAt DATETIME NOT NULL, Attempts INT NOT NULL
) ENGINE=InnoDB;
DELIMITER $$
CREATE TRIGGER web_submission_gate BEFORE UPDATE ON application FOR EACH ROW
BEGIN
 IF OLD.Status='Draft' AND NEW.Status='Submitted' THEN
   IF NOT EXISTS (
     SELECT 1 FROM web_case c
     WHERE c.ApplicationID=OLD.ApplicationID AND c.Prepared=TRUE FOR SHARE
   ) THEN
     SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Save a complete application before submitting';
   END IF;
 END IF;
END$$
CREATE TRIGGER web_finish_submission AFTER UPDATE ON application FOR EACH ROW
BEGIN
 IF OLD.Status='Draft' AND NEW.Status='Submitted' THEN
   UPDATE web_case SET Prepared=FALSE, DraftData=NULL WHERE ApplicationID=NEW.ApplicationID;
   DELETE FROM web_file WHERE ApplicationID=NEW.ApplicationID
    AND NOT EXISTS (SELECT 1 FROM supporting_document d
      WHERE d.ApplicationID=NEW.ApplicationID AND d.FileReference=web_file.FileKey);
 END IF;
END$$
DELIMITER ;

-- Separate cohorts keep one row per offer before grouping.
CREATE SQL SECURITY DEFINER VIEW web_submissions AS
 SELECT a.AdmissionPeriodID AS intake, m.CollegeID AS college,
 p.MajorID AS major, DATE(a.SubmittedAt) AS dt, a.Status AS state, COUNT(*) AS n
 FROM application a JOIN application_preference p USING(ApplicationID) JOIN major m USING(MajorID)
 WHERE p.PreferenceRank=1 AND a.SubmittedAt IS NOT NULL
 GROUP BY a.AdmissionPeriodID,m.CollegeID,p.MajorID,DATE(a.SubmittedAt),a.Status;
CREATE SQL SECURITY DEFINER VIEW web_offer_totals AS
 SELECT AdmissionPeriodID AS intake, CollegeID AS college, SelectedMajorID AS major,
 DATE(IssuedAt) AS dt, COALESCE(MeritScholarshipID,0) AS tier, COUNT(*) AS n,
 SUM(OfferStatus='Accepted') AS accepted, SUM(OfferStatus='Declined') AS declined,
 SUM(OfferStatus='Expired') AS expired, SUM(OfferStatus='Issued') AS pending
 FROM vw_admission_offer_summary WHERE IssuedAt IS NOT NULL
 GROUP BY AdmissionPeriodID,CollegeID,SelectedMajorID,DATE(IssuedAt),COALESCE(MeritScholarshipID,0);
CREATE SQL SECURITY DEFINER VIEW web_discounts AS
 SELECT AdmissionPeriodID AS intake, CollegeID AS college, SelectedMajorID AS major,
 DATE(ApprovedAt) AS dt, ApprovedDiscountPercent AS rate, COALESCE(MeritScholarshipID,0) AS tier,
 COUNT(*) AS n FROM vw_admission_offer_summary
 GROUP BY AdmissionPeriodID,CollegeID,SelectedMajorID,DATE(ApprovedAt),ApprovedDiscountPercent,COALESCE(MeritScholarshipID,0);
CREATE SQL SECURITY DEFINER VIEW web_offers AS SELECT * FROM vw_admission_offer_summary;

DELIMITER $$
CREATE PROCEDURE web_lock_draft(IN uid INT, IN aid INT)
SQL SECURITY DEFINER
BEGIN
 DECLARE own INT;
 SELECT a.ApplicantID INTO own FROM application a JOIN applicant p USING(ApplicantID)
 JOIN `user` u ON u.UserID=p.UserID
 WHERE a.ApplicationID=aid AND a.Status='Draft' AND p.UserID=uid AND u.AccountStatus='Active' FOR UPDATE;
 IF own IS NULL THEN SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Draft unavailable or already submitted'; END IF;
 SELECT own AS applicant;
END$$
DELIMITER ;


-- Revoke active sessions even if the web process exits after a password reset.
DELIMITER $$
CREATE TRIGGER web_revoke_sessions AFTER UPDATE ON `user` FOR EACH ROW
BEGIN
 IF NEW.AccountStatus <> 'Active' OR BINARY OLD.PasswordHash <> BINARY NEW.PasswordHash THEN
   DELETE FROM web_session WHERE UserID=NEW.UserID;
 END IF;
END$$
DELIMITER ;
