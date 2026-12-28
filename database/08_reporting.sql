-- Apply only once to the isolated copy after 01–07.
ALTER TABLE college ADD COLUMN ShortCode VARCHAR(12) NULL UNIQUE,
  ADD COLUMN ActiveFlag BOOLEAN NOT NULL DEFAULT TRUE;
UPDATE college SET ShortCode=ELT(CollegeID,'CBM','CECS','CHS','CAS') WHERE CollegeID BETWEEN 1 AND 4;
ALTER TABLE scholarship ADD COLUMN StartsOn DATE NULL, ADD COLUMN EndsOn DATE NULL,
  ADD COLUMN Archived BOOLEAN NOT NULL DEFAULT FALSE,
  ADD CONSTRAINT ck_scholarship_dates CHECK (StartsOn IS NULL OR EndsOn IS NULL OR EndsOn>=StartsOn);
ALTER TABLE supporting_document MODIFY DocumentType
  ENUM('Transcript','Certificate','TestScore','ActivityProof','IdentityDocument','CV') NOT NULL;
ALTER TABLE standardized_test_result MODIFY TestName VARCHAR(80) NOT NULL;

CREATE TABLE admission_round (
 RoundID INT PRIMARY KEY AUTO_INCREMENT,
 AdmissionPeriodID INT NOT NULL,
 RoundName VARCHAR(100) NOT NULL,
 OpeningDate DATE NOT NULL, ClosingDate DATE NOT NULL,
 Status ENUM('Planned','Open','Closed') NOT NULL,
 FOREIGN KEY (AdmissionPeriodID) REFERENCES admission_period(AdmissionPeriodID),
 UNIQUE(AdmissionPeriodID,RoundName), CHECK(ClosingDate>=OpeningDate)
) ENGINE=InnoDB;
INSERT INTO admission_round(AdmissionPeriodID,RoundName,OpeningDate,ClosingDate,Status)
 SELECT AdmissionPeriodID,'Main round',OpeningDate,ClosingDate,Status FROM admission_period;

CREATE TABLE web_case (
 ApplicationID INT PRIMARY KEY,
 RoundID INT NULL,
 Curriculum VARCHAR(120) NULL,
 DraftData JSON NULL,
 Revision INT NOT NULL DEFAULT 0,
 Prepared BOOLEAN NOT NULL DEFAULT FALSE,
 FOREIGN KEY(ApplicationID) REFERENCES application(ApplicationID),
 FOREIGN KEY(RoundID) REFERENCES admission_round(RoundID)
) ENGINE=InnoDB;
INSERT INTO web_case(ApplicationID,RoundID)
 SELECT a.ApplicationID,r.RoundID FROM application a JOIN admission_round r USING(AdmissionPeriodID);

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
-- Keep one sign-in enabled review desk for new applications in the teaching instance.
CREATE TABLE web_reviewer (
 UserID INT PRIMARY KEY, FOREIGN KEY (UserID) REFERENCES administrator(UserID)
) ENGINE=InnoDB;
INSERT INTO web_reviewer(UserID) VALUES(1);

DELIMITER $$
CREATE TRIGGER web_submission_gate BEFORE UPDATE ON application FOR EACH ROW
BEGIN
 IF OLD.Status='Draft' AND NEW.Status='Submitted' THEN
   IF NOT EXISTS (
     SELECT 1 FROM web_case c JOIN admission_round r ON r.RoundID=c.RoundID
     WHERE c.ApplicationID=OLD.ApplicationID AND c.Prepared=TRUE
       AND r.AdmissionPeriodID=OLD.AdmissionPeriodID AND r.Status='Open'
       AND CURRENT_DATE BETWEEN r.OpeningDate AND r.ClosingDate FOR SHARE
   ) THEN
     SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Save a complete application in an open round';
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
CREATE TRIGGER web_award_dates BEFORE INSERT ON scholarship_award FOR EACH ROW
BEGIN
 IF NOT EXISTS(SELECT 1 FROM scholarship WHERE ScholarshipID=NEW.ScholarshipID
    AND Archived=FALSE AND (StartsOn IS NULL OR StartsOn<=CURRENT_DATE)
    AND (EndsOn IS NULL OR EndsOn>=CURRENT_DATE) FOR SHARE) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Scholarship outside active dates';
 END IF;
END$$
DELIMITER ;

-- Aggregate daily facts retain round and selected vs first-choice attribution.
CREATE SQL SECURITY DEFINER VIEW web_submissions AS
 SELECT a.AdmissionPeriodID AS intake, w.RoundID AS round_id, m.CollegeID AS college,
 p.MajorID AS major, DATE(a.SubmittedAt) AS dt, a.Status AS state, COUNT(*) AS n
 FROM application a JOIN web_case w USING(ApplicationID)
 JOIN application_preference p USING(ApplicationID) JOIN major m USING(MajorID)
 WHERE p.PreferenceRank=1 AND a.SubmittedAt IS NOT NULL
 GROUP BY a.AdmissionPeriodID,w.RoundID,m.CollegeID,p.MajorID,DATE(a.SubmittedAt),a.Status;
CREATE SQL SECURITY DEFINER VIEW web_offer_totals AS
 SELECT a.AdmissionPeriodID AS intake,w.RoundID AS round_id,m.CollegeID AS college,
 p.MajorID AS major,DATE(o.IssuedAt) AS dt,COUNT(*) AS n,SUM(o.OfferStatus='Accepted') AS accepted
 FROM admission_offer o JOIN application a USING(ApplicationID)
 JOIN web_case w USING(ApplicationID) JOIN application_preference p ON o.PreferenceID=p.PreferenceID
 JOIN major m ON m.MajorID=p.MajorID WHERE o.IssuedAt IS NOT NULL
 GROUP BY a.AdmissionPeriodID,w.RoundID,m.CollegeID,p.MajorID,DATE(o.IssuedAt);
CREATE SQL SECURITY DEFINER VIEW web_discounts AS
 SELECT s.AdmissionPeriodID AS intake,w.RoundID AS round_id,s.CollegeID AS college,
 s.SelectedMajorID AS major,DATE(s.ApprovedAt) AS dt,s.ApprovedDiscountPercent AS rate,
 COALESCE(t.ids,'') AS ids,COUNT(*) AS n
 FROM vw_admission_offer_summary s JOIN web_case w USING(ApplicationID)
 LEFT JOIN (SELECT OfferID,GROUP_CONCAT(ScholarshipID ORDER BY ScholarshipID) AS ids
            FROM scholarship_award GROUP BY OfferID) t USING(OfferID)
 GROUP BY s.AdmissionPeriodID,w.RoundID,s.CollegeID,s.SelectedMajorID,DATE(s.ApprovedAt),
 s.ApprovedDiscountPercent,COALESCE(t.ids,'');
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
