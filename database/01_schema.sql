-- ScholarLink finalized core schema (MySQL 8.0.18+, InnoDB), 33 tables.
-- To rebuild from scratch (deletes all data): DROP DATABASE scholarlink;
CREATE DATABASE IF NOT EXISTS scholarlink CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE scholarlink;
SET SESSION sql_mode='STRICT_TRANS_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

CREATE TABLE `college` (
    CollegeID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    CollegeName VARCHAR(100) NOT NULL,
    CONSTRAINT uq_college_CollegeName UNIQUE (CollegeName)
) ENGINE=InnoDB;

CREATE TABLE `major` (
    MajorID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    CollegeID INT NOT NULL,
    MajorName VARCHAR(100) NOT NULL,
    Status ENUM('Active','Inactive') NOT NULL DEFAULT 'Active',
    CONSTRAINT fk_major_CollegeID FOREIGN KEY (CollegeID) REFERENCES `college` (CollegeID),
    CONSTRAINT uq_major_MajorName UNIQUE (MajorName)
) ENGINE=InnoDB;

CREATE TABLE `admission_period` (
    AdmissionPeriodID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    AcademicYear CHAR(9) NOT NULL,
    OpeningDate DATE NOT NULL,
    ClosingDate DATE NOT NULL,
    Status ENUM('Planned','Open','Closed') NOT NULL DEFAULT 'Planned',
    CONSTRAINT uq_admission_period_AcademicYear UNIQUE (AcademicYear),
    CONSTRAINT ck_admission_period_1 CHECK (ClosingDate >= OpeningDate),
    CONSTRAINT ck_admission_period_2 CHECK (AcademicYear REGEXP '^[0-9]{4}-[0-9]{4}$'),
    CONSTRAINT ck_admission_period_3 CHECK (MONTH(OpeningDate)=10 AND DAYOFMONTH(OpeningDate)=15
        AND MONTH(ClosingDate)=8 AND DAYOFMONTH(ClosingDate)=15
        AND YEAR(ClosingDate)=YEAR(OpeningDate)+1
        AND YEAR(ClosingDate)=CAST(SUBSTRING(AcademicYear,1,4) AS UNSIGNED)
        AND CAST(SUBSTRING(AcademicYear,6,4) AS UNSIGNED)=YEAR(ClosingDate)+1)
) ENGINE=InnoDB;

CREATE TABLE `admission_period_major` (
    AdmissionPeriodID INT NOT NULL,
    MajorID INT NOT NULL,
    PRIMARY KEY (AdmissionPeriodID, MajorID),
    CONSTRAINT fk_admission_period_major_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES `admission_period` (AdmissionPeriodID) ON DELETE CASCADE,
    CONSTRAINT fk_admission_period_major_MajorID FOREIGN KEY (MajorID) REFERENCES `major` (MajorID)
) ENGINE=InnoDB;

CREATE TABLE `high_school` (
    HighSchoolID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    SchoolName VARCHAR(150) NOT NULL,
    Country VARCHAR(60) NOT NULL DEFAULT 'Vietnam',
    City VARCHAR(80) NOT NULL,
    IsVinschool TINYINT(1) NOT NULL DEFAULT 0,
    CONSTRAINT uk_high_school_1 UNIQUE (SchoolName, City, Country),
    CONSTRAINT ck_high_school_1 CHECK (IsVinschool IN (0,1))
) ENGINE=InnoDB;

CREATE TABLE `user` (
    UserID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    Email VARCHAR(255) NOT NULL,
    FullName VARCHAR(120) NOT NULL,
    PasswordHash VARCHAR(255) NOT NULL,
    Role ENUM('Applicant','Administrator') NOT NULL,
    AccountStatus ENUM('Active','Suspended','Deactivated') NOT NULL DEFAULT 'Active',
    CONSTRAINT uq_user_Email UNIQUE (Email),
    CONSTRAINT ck_user_1 CHECK (Email LIKE '%_@_%._%')
) ENGINE=InnoDB;

CREATE TABLE `applicant` (
    UserID INT NOT NULL PRIMARY KEY,
    ApplicantID INT NOT NULL,
    IdentityNumberEncrypted VARBINARY(80) NULL,
    IdentityNumberIV BINARY(16) NULL,
    IdentityNumberMAC BINARY(32) NULL,
    IdentityNumberLookupHMAC BINARY(32) NULL,
    CONSTRAINT ck_applicant_identity_bundle CHECK (
        (IdentityNumberEncrypted IS NULL AND IdentityNumberIV IS NULL AND IdentityNumberMAC IS NULL AND IdentityNumberLookupHMAC IS NULL)
        OR (IdentityNumberEncrypted IS NOT NULL AND IdentityNumberIV IS NOT NULL AND IdentityNumberMAC IS NOT NULL AND IdentityNumberLookupHMAC IS NOT NULL
            AND OCTET_LENGTH(IdentityNumberEncrypted) BETWEEN 16 AND 80
            AND MOD(OCTET_LENGTH(IdentityNumberEncrypted),16)=0)
    ),
    CONSTRAINT uq_applicant_identity_lookup UNIQUE (IdentityNumberLookupHMAC),
    CONSTRAINT fk_applicant_UserID FOREIGN KEY (UserID) REFERENCES `user` (UserID),
    CONSTRAINT uq_applicant_ApplicantID UNIQUE (ApplicantID)
) ENGINE=InnoDB;

CREATE TABLE `administrator` (
    UserID INT NOT NULL PRIMARY KEY,
    EmployeeID VARCHAR(20) NOT NULL,
    CONSTRAINT fk_administrator_UserID FOREIGN KEY (UserID) REFERENCES `user` (UserID),
    CONSTRAINT uq_administrator_EmployeeID UNIQUE (EmployeeID)
) ENGINE=InnoDB;

CREATE TABLE `guardian` (
    GuardianID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicantID INT NOT NULL,
    GuardianType ENUM('Primary','Secondary') NOT NULL,
    CONSTRAINT fk_guardian_ApplicantID FOREIGN KEY (ApplicantID) REFERENCES `applicant` (ApplicantID),
    CONSTRAINT uk_guardian_1 UNIQUE (ApplicantID, GuardianType)
) ENGINE=InnoDB;

CREATE TABLE `application` (
    ApplicationID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicantID INT NOT NULL,
    AdmissionPeriodID INT NOT NULL,
    AssignedAdminID INT NULL,
    LastChangedBy INT NOT NULL,
    Status ENUM('Draft','Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn') NOT NULL DEFAULT 'Draft',
    SubmittedAt DATETIME NULL,
    LastChangedAt DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_application_ApplicantID FOREIGN KEY (ApplicantID) REFERENCES `applicant` (ApplicantID),
    CONSTRAINT fk_application_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES `admission_period` (AdmissionPeriodID),
    CONSTRAINT fk_application_AssignedAdminID FOREIGN KEY (AssignedAdminID) REFERENCES `administrator` (UserID),
    CONSTRAINT fk_application_LastChangedBy FOREIGN KEY (LastChangedBy) REFERENCES `user` (UserID),
    CONSTRAINT uk_application_1 UNIQUE (ApplicantID, AdmissionPeriodID),
    CONSTRAINT ck_application_1 CHECK (Status IN ('Draft','Withdrawn') OR (SubmittedAt IS NOT NULL)),
    CONSTRAINT ck_application_2 CHECK (Status <> 'Draft' OR SubmittedAt IS NULL),
    CONSTRAINT ck_application_3 CHECK (SubmittedAt IS NULL OR AssignedAdminID IS NOT NULL),
    CONSTRAINT ck_application_4 CHECK (SubmittedAt IS NULL OR LastChangedAt >= SubmittedAt)
) ENGINE=InnoDB;

CREATE TABLE `application_status_history` (
    HistoryID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    ChangedBy INT NOT NULL,
    OldStatus VARCHAR(20) NULL,
    NewStatus VARCHAR(20) NOT NULL,
    ChangedAt DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    DecisionReason VARCHAR(500) NULL,
    CONSTRAINT fk_application_status_history_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `application` (ApplicationID),
    CONSTRAINT fk_application_status_history_ChangedBy FOREIGN KEY (ChangedBy) REFERENCES `user` (UserID),
    CONSTRAINT ck_application_status_history_1 CHECK (OldStatus IS NULL OR OldStatus <> NewStatus),
    CONSTRAINT ck_application_status_history_2 CHECK (OldStatus IS NULL OR OldStatus IN ('Draft','Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn')),
    CONSTRAINT ck_application_status_history_3 CHECK (NewStatus IN ('Draft','Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn'))
) ENGINE=InnoDB;

CREATE TABLE `profile_version` (
    ApplicationID INT NOT NULL PRIMARY KEY,
    SubmittedName VARCHAR(120) NULL,
    SubmittedEmail VARCHAR(255) NULL,
    PreferredName VARCHAR(60) NULL,
    Gender ENUM('Female','Male','Other','Undisclosed') NULL,
    PhoneNumber VARCHAR(20) NULL,
    CurrentCountry VARCHAR(60) NULL,
    CurrentProvinceOrCity VARCHAR(100) NULL,
    CurrentWardOrCommune VARCHAR(100) NULL,
    CurrentStreetAddress VARCHAR(255) NULL,
    PermanentCountry VARCHAR(60) NULL,
    PermanentProvinceOrCity VARCHAR(100) NULL,
    PermanentWardOrCommune VARCHAR(100) NULL,
    PermanentStreetAddress VARCHAR(255) NULL,
    Ethnicity VARCHAR(50) NULL,
    Religion VARCHAR(50) NULL,
    PersonalEssay TEXT NULL,
    CONSTRAINT fk_profile_version_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `application` (ApplicationID)
) ENGINE=InnoDB;

CREATE TABLE `guardian_version` (
    ApplicationID INT NOT NULL,
    GuardianID INT NOT NULL,
    FullName VARCHAR(120) NOT NULL,
    RelationshipType VARCHAR(30) NOT NULL,
    Email VARCHAR(255) NULL,
    PhoneNumber VARCHAR(20) NOT NULL,
    JobRole VARCHAR(100) NULL,
    IsVingroupEmployee TINYINT(1) NOT NULL DEFAULT 0,
    VingroupOrganization VARCHAR(100) NULL,
    PRIMARY KEY (ApplicationID, GuardianID),
    CONSTRAINT fk_guardian_version_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `profile_version` (ApplicationID),
    CONSTRAINT fk_guardian_version_GuardianID FOREIGN KEY (GuardianID) REFERENCES `guardian` (GuardianID),
    CONSTRAINT ck_guardian_version_1 CHECK (IsVingroupEmployee IN (0,1)),
    CONSTRAINT ck_guardian_version_2 CHECK ((IsVingroupEmployee = 1) = (VingroupOrganization IS NOT NULL))
) ENGINE=InnoDB;

CREATE TABLE `application_preference` (
    PreferenceID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    MajorID INT NOT NULL,
    PreferenceRank TINYINT NOT NULL,
    -- BR20: decisions are separate from the applicant's immutable submitted ranks.
    EvaluationStatus ENUM('Pending','Eligible','Ineligible') NOT NULL DEFAULT 'Pending',
    EvaluationReason VARCHAR(500) NULL,
    EvaluatedBy INT NULL,
    EvaluatedAt DATETIME NULL,
    CONSTRAINT fk_application_preference_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `application` (ApplicationID),
    CONSTRAINT fk_application_preference_MajorID FOREIGN KEY (MajorID) REFERENCES `major` (MajorID),
    CONSTRAINT uk_application_preference_1 UNIQUE (ApplicationID, MajorID),
    CONSTRAINT uk_application_preference_2 UNIQUE (ApplicationID, PreferenceRank),
    CONSTRAINT uk_application_preference_3 UNIQUE (PreferenceID, ApplicationID),
    CONSTRAINT fk_application_preference_EvaluatedBy FOREIGN KEY (EvaluatedBy) REFERENCES `administrator` (UserID),
    CONSTRAINT ck_application_preference_1 CHECK (PreferenceRank BETWEEN 1 AND 3),
    CONSTRAINT ck_application_preference_evaluation CHECK (
        (EvaluationStatus='Pending' AND EvaluationReason IS NULL AND EvaluatedBy IS NULL AND EvaluatedAt IS NULL)
        OR
        (EvaluationStatus IN ('Eligible','Ineligible') AND EvaluationReason IS NOT NULL
            AND TRIM(EvaluationReason)<>'' AND EvaluatedBy IS NOT NULL AND EvaluatedAt IS NOT NULL)
    )
) ENGINE=InnoDB;

CREATE TABLE `interview` (
    InterviewID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    RecordedBy INT NULL,
    ScheduledFor DATETIME NOT NULL,
    ScheduledAt DATETIME NOT NULL,
    Outcome ENUM('Pass','Fail','Waitlist') NULL,
    RecordedAt DATETIME NULL,
    CONSTRAINT uq_interview_ApplicationID UNIQUE (ApplicationID),
    CONSTRAINT fk_interview_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `application` (ApplicationID),
    CONSTRAINT fk_interview_RecordedBy FOREIGN KEY (RecordedBy) REFERENCES `administrator` (UserID),
    CONSTRAINT ck_interview_1 CHECK (ScheduledFor > ScheduledAt),
    CONSTRAINT ck_interview_2 CHECK ((Outcome IS NULL) = (RecordedAt IS NULL)),
    CONSTRAINT ck_interview_3 CHECK ((Outcome IS NULL) = (RecordedBy IS NULL)),
    CONSTRAINT ck_interview_4 CHECK (RecordedAt IS NULL OR RecordedAt >= ScheduledFor)
) ENGINE=InnoDB;

CREATE TABLE `admission_offer` (
    OfferID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    PreferenceID INT NOT NULL,
    ApprovedBy INT NOT NULL,
    IssuedBy INT NULL,
    RespondedBy INT NULL,
    DiscountAppliedBy INT NULL,
    ApprovedDiscountPercent DECIMAL(5,2) NOT NULL DEFAULT 35,
    ApprovedAt DATETIME NOT NULL,
    IssuedAt DATETIME NULL,
    ResponseDeadline DATETIME NULL,
    OfferStatus ENUM('Approved','Issued','Accepted','Declined','Expired') NOT NULL DEFAULT 'Approved',
    RespondedAt DATETIME NULL,
    ExpiredAt DATETIME NULL,
    DiscountAppliedAt DATETIME NULL,
    CONSTRAINT uq_admission_offer_ApplicationID UNIQUE (ApplicationID),
    CONSTRAINT fk_admission_offer_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `application` (ApplicationID),
    CONSTRAINT uq_admission_offer_PreferenceID UNIQUE (PreferenceID),
    CONSTRAINT fk_admission_offer_ApprovedBy FOREIGN KEY (ApprovedBy) REFERENCES `administrator` (UserID),
    CONSTRAINT fk_admission_offer_IssuedBy FOREIGN KEY (IssuedBy) REFERENCES `administrator` (UserID),
    CONSTRAINT fk_admission_offer_RespondedBy FOREIGN KEY (RespondedBy) REFERENCES `applicant` (UserID),
    CONSTRAINT fk_admission_offer_DiscountAppliedBy FOREIGN KEY (DiscountAppliedBy) REFERENCES `administrator` (UserID),
    CONSTRAINT fkc_admission_offer_1 FOREIGN KEY (PreferenceID, ApplicationID) REFERENCES application_preference (PreferenceID, ApplicationID),
    CONSTRAINT ck_admission_offer_1 CHECK (ApprovedDiscountPercent BETWEEN 35 AND 100),
    CONSTRAINT ck_admission_offer_2 CHECK ((OfferStatus = 'Approved') = (IssuedAt IS NULL)),
    CONSTRAINT ck_admission_offer_3 CHECK ((IssuedAt IS NULL) = (IssuedBy IS NULL)),
    CONSTRAINT ck_admission_offer_4 CHECK ((IssuedAt IS NULL) = (ResponseDeadline IS NULL)),
    CONSTRAINT ck_admission_offer_5 CHECK (IssuedAt IS NULL OR (IssuedAt >= ApprovedAt AND ResponseDeadline = DATE_ADD(IssuedAt, INTERVAL 14 DAY))),
    CONSTRAINT ck_admission_offer_6 CHECK ((OfferStatus IN ('Accepted','Declined')) = (RespondedAt IS NOT NULL)),
    CONSTRAINT ck_admission_offer_7 CHECK ((RespondedAt IS NULL) = (RespondedBy IS NULL)),
    CONSTRAINT ck_admission_offer_8 CHECK ((OfferStatus = 'Expired') = (ExpiredAt IS NOT NULL)),
    CONSTRAINT ck_admission_offer_9 CHECK ((DiscountAppliedAt IS NULL) = (DiscountAppliedBy IS NULL)),
    CONSTRAINT ck_admission_offer_10 CHECK (DiscountAppliedAt IS NULL OR OfferStatus = 'Accepted'),
    CONSTRAINT ck_admission_offer_11 CHECK (RespondedAt IS NULL OR (RespondedAt >= IssuedAt AND RespondedAt < ResponseDeadline)),
    CONSTRAINT ck_admission_offer_12 CHECK (ExpiredAt IS NULL OR ExpiredAt >= ResponseDeadline),
    CONSTRAINT ck_admission_offer_13 CHECK (DiscountAppliedAt IS NULL OR DiscountAppliedAt >= RespondedAt),
    CONSTRAINT ck_admission_offer_14 CHECK (IssuedBy IS NULL OR IssuedBy = ApprovedBy)
) ENGINE=InnoDB;

CREATE TABLE `scholarship` (
    ScholarshipID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ScholarshipName VARCHAR(150) NOT NULL,
    Category ENUM('MeritBased','SpecialEncouragement') NOT NULL,
    RuleCode ENUM('PresidentsExcellence','ProvostsMerit','DeansDistinction','DisciplinesHonor','SpecialAcademic','WomenInTech','VinschoolVinUni','VingroupFamily') NOT NULL,
    DiscountPercent DECIMAL(5,2) NOT NULL,
    EligibilityScope ENUM('AllMajors','SelectedMajors') NOT NULL DEFAULT 'AllMajors',
    EligibilityCriteria TEXT NOT NULL,
    CapacityMode ENUM('Unlimited','Limited') NOT NULL DEFAULT 'Unlimited',
    Status ENUM('Draft','Active','Inactive') NOT NULL DEFAULT 'Draft',
    CONSTRAINT uq_scholarship_ScholarshipName UNIQUE (ScholarshipName),
    CONSTRAINT ck_scholarship_1 CHECK (DiscountPercent > 0 AND DiscountPercent <= 100),
    CONSTRAINT ck_scholarship_rule CHECK ((RuleCode IN ('PresidentsExcellence','ProvostsMerit') AND Category='MeritBased' AND DiscountPercent=100)
        OR (RuleCode='DeansDistinction' AND Category='MeritBased' AND DiscountPercent IN (80,90))
        OR (RuleCode='DisciplinesHonor' AND Category='MeritBased' AND DiscountPercent IN (50,60,70))
        OR (RuleCode IN ('SpecialAcademic','WomenInTech') AND Category='SpecialEncouragement' AND DiscountPercent=5 AND EligibilityScope='SelectedMajors')
        OR (RuleCode='VinschoolVinUni' AND Category='SpecialEncouragement' AND DiscountPercent=5)
        OR (RuleCode='VingroupFamily' AND Category='SpecialEncouragement'))
) ENGINE=InnoDB;

CREATE TABLE `scholarship_major` (
    ScholarshipID INT NOT NULL,
    MajorID INT NOT NULL,
    PRIMARY KEY (ScholarshipID, MajorID),
    CONSTRAINT fk_scholarship_major_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES `scholarship` (ScholarshipID) ON DELETE CASCADE,
    CONSTRAINT fk_scholarship_major_MajorID FOREIGN KEY (MajorID) REFERENCES `major` (MajorID)
) ENGINE=InnoDB;

CREATE TABLE `scholarship_slot` (
    SlotAllocationID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    CollegeID INT NOT NULL,
    ScholarshipID INT NOT NULL,
    AdmissionPeriodID INT NOT NULL,
    MaxSlots INT NOT NULL,
    CONSTRAINT fk_scholarship_slot_CollegeID FOREIGN KEY (CollegeID) REFERENCES `college` (CollegeID),
    CONSTRAINT fk_scholarship_slot_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES `scholarship` (ScholarshipID),
    CONSTRAINT fk_scholarship_slot_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES `admission_period` (AdmissionPeriodID),
    CONSTRAINT uk_scholarship_slot_1 UNIQUE (CollegeID, ScholarshipID, AdmissionPeriodID),
    CONSTRAINT ck_scholarship_slot_1 CHECK (MaxSlots >= 0)
) ENGINE=InnoDB;

CREATE TABLE `scholarship_award` (
    ScholarshipAwardID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    OfferID INT NOT NULL,
    ScholarshipID INT NOT NULL,
    ApprovedDiscountPercent DECIMAL(5,2) NOT NULL,
    CONSTRAINT fk_scholarship_award_OfferID FOREIGN KEY (OfferID) REFERENCES `admission_offer` (OfferID),
    CONSTRAINT fk_scholarship_award_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES `scholarship` (ScholarshipID),
    CONSTRAINT uk_scholarship_award_1 UNIQUE (OfferID, ScholarshipID),
    CONSTRAINT ck_scholarship_award_1 CHECK (ApprovedDiscountPercent > 0 AND ApprovedDiscountPercent <= 100)
) ENGINE=InnoDB;

CREATE TABLE `award_slot` (
    ScholarshipAwardID INT NOT NULL PRIMARY KEY,
    SlotAllocationID INT NOT NULL,
    CONSTRAINT fk_award_slot_ScholarshipAwardID FOREIGN KEY (ScholarshipAwardID) REFERENCES `scholarship_award` (ScholarshipAwardID),
    CONSTRAINT fk_award_slot_SlotAllocationID FOREIGN KEY (SlotAllocationID) REFERENCES `scholarship_slot` (SlotAllocationID)
) ENGINE=InnoDB;

CREATE TABLE `supporting_document` (
    DocumentID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    DocumentType ENUM('Transcript','Certificate','TestScore','ActivityProof','IdentityDocument','CV','Other') NOT NULL,
    OtherTypeName VARCHAR(80) NULL,
    FileReference VARCHAR(255) NOT NULL,
    UploadedAt DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    VerifiedBy INT NULL,
    VerificationStatus ENUM('Pending','Verified','Rejected') NOT NULL DEFAULT 'Pending',
    VerifiedAt DATETIME NULL,
    RejectionReason VARCHAR(500) NULL,
    CONSTRAINT fk_supporting_document_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `profile_version` (ApplicationID),
    CONSTRAINT uq_supporting_document_FileReference UNIQUE (FileReference),
    CONSTRAINT fk_supporting_document_VerifiedBy FOREIGN KEY (VerifiedBy) REFERENCES `administrator` (UserID),
    CONSTRAINT ck_supporting_document_1 CHECK ((VerificationStatus = 'Pending') = (VerifiedAt IS NULL)),
    CONSTRAINT ck_supporting_document_2 CHECK ((VerificationStatus = 'Pending') = (VerifiedBy IS NULL)),
    CONSTRAINT ck_supporting_document_3 CHECK ((VerificationStatus = 'Rejected') = (RejectionReason IS NOT NULL)),
    CONSTRAINT ck_supporting_document_4 CHECK ((DocumentType = 'Other') = (OtherTypeName IS NOT NULL)),
    CONSTRAINT ck_supporting_document_5 CHECK (TRIM(OtherTypeName) <> '')
) ENGINE=InnoDB;

CREATE TABLE `applicant_reference` (
    ReferenceID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    FullName VARCHAR(120) NOT NULL,
    Organization VARCHAR(150) NOT NULL,
    Position VARCHAR(100) NULL,
    Relationship VARCHAR(60) NOT NULL,
    Email VARCHAR(255) NOT NULL,
    PhoneNumber VARCHAR(20) NULL,
    VerifiedBy INT NULL,
    VerificationStatus ENUM('Pending','Verified','Rejected') NOT NULL DEFAULT 'Pending',
    VerifiedAt DATETIME NULL,
    RejectionReason VARCHAR(500) NULL,
    CONSTRAINT fk_applicant_reference_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `profile_version` (ApplicationID),
    CONSTRAINT fk_applicant_reference_VerifiedBy FOREIGN KEY (VerifiedBy) REFERENCES `administrator` (UserID),
    CONSTRAINT ck_applicant_reference_1 CHECK ((VerificationStatus = 'Pending') = (VerifiedAt IS NULL)),
    CONSTRAINT ck_applicant_reference_2 CHECK ((VerificationStatus = 'Pending') = (VerifiedBy IS NULL)),
    CONSTRAINT ck_applicant_reference_3 CHECK ((VerificationStatus = 'Rejected') = (RejectionReason IS NOT NULL))
) ENGINE=InnoDB;

CREATE TABLE `academic_record` (
    AcademicRecordID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    HighSchoolID INT NOT NULL,
    GradeLevel TINYINT NOT NULL,
    Semester TINYINT NOT NULL,
    GPA DECIMAL(4,2) NOT NULL,
    GPAScale DECIMAL(4,2) NOT NULL DEFAULT 10,
    CONSTRAINT fk_academic_record_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `profile_version` (ApplicationID),
    CONSTRAINT fk_academic_record_HighSchoolID FOREIGN KEY (HighSchoolID) REFERENCES `high_school` (HighSchoolID),
    CONSTRAINT uk_academic_record_1 UNIQUE (ApplicationID, GradeLevel, Semester),
    CONSTRAINT ck_academic_record_1 CHECK (GradeLevel BETWEEN 9 AND 12),
    CONSTRAINT ck_academic_record_2 CHECK (Semester IN (1,2)),
    CONSTRAINT ck_academic_record_3 CHECK (GPAScale > 0 AND GPA BETWEEN 0 AND GPAScale)
) ENGINE=InnoDB;

CREATE TABLE `extracurricular_activity` (
    ActivityID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    ActivityName VARCHAR(150) NOT NULL,
    Organization VARCHAR(150) NULL,
    Role VARCHAR(80) NULL,
    StartDate DATE NOT NULL,
    EndDate DATE NULL,
    Description TEXT NULL,
    Achievements TEXT NULL,
    CONSTRAINT fk_extracurricular_activity_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `profile_version` (ApplicationID),
    CONSTRAINT ck_extracurricular_activity_1 CHECK (EndDate IS NULL OR EndDate >= StartDate)
) ENGINE=InnoDB;

CREATE TABLE `award_and_honor` (
    AwardID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    AwardName VARCHAR(150) NOT NULL,
    IssuingOrganization VARCHAR(150) NOT NULL,
    ReceivedDate DATE NOT NULL,
    AwardLevel ENUM('School','District','Provincial','National','International') NOT NULL,
    Description TEXT NULL,
    CONSTRAINT fk_award_and_honor_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `profile_version` (ApplicationID)
) ENGINE=InnoDB;

CREATE TABLE `standardized_test_result` (
    TestResultID INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    ApplicationID INT NOT NULL,
    TestName VARCHAR(80) NOT NULL,
    ScoreOrLevel VARCHAR(20) NOT NULL,
    ScoreScale DECIMAL(7,2) NULL,
    ObtainedDate DATE NOT NULL,
    ExpirationDate DATE NULL,
    CONSTRAINT fk_standardized_test_result_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES `profile_version` (ApplicationID),
    CONSTRAINT ck_standardized_test_result_1 CHECK (ExpirationDate IS NULL OR ExpirationDate >= ObtainedDate),
    CONSTRAINT ck_standardized_test_result_2 CHECK (TRIM(TestName) <> ''),
    CONSTRAINT ck_standardized_test_result_3 CHECK (ScoreScale IS NULL OR ScoreScale > 0)
) ENGINE=InnoDB;

CREATE TABLE `academic_document` (
    AcademicRecordID INT NOT NULL,
    DocumentID INT NOT NULL,
    PRIMARY KEY (AcademicRecordID, DocumentID),
    CONSTRAINT fk_academic_document_AcademicRecordID FOREIGN KEY (AcademicRecordID) REFERENCES `academic_record` (AcademicRecordID) ON DELETE CASCADE,
    CONSTRAINT fk_academic_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES `supporting_document` (DocumentID)
) ENGINE=InnoDB;

CREATE TABLE `activity_document` (
    ActivityID INT NOT NULL,
    DocumentID INT NOT NULL,
    PRIMARY KEY (ActivityID, DocumentID),
    CONSTRAINT fk_activity_document_ActivityID FOREIGN KEY (ActivityID) REFERENCES `extracurricular_activity` (ActivityID) ON DELETE CASCADE,
    CONSTRAINT fk_activity_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES `supporting_document` (DocumentID)
) ENGINE=InnoDB;

CREATE TABLE `award_document` (
    AwardID INT NOT NULL,
    DocumentID INT NOT NULL,
    PRIMARY KEY (AwardID, DocumentID),
    CONSTRAINT fk_award_document_AwardID FOREIGN KEY (AwardID) REFERENCES `award_and_honor` (AwardID) ON DELETE CASCADE,
    CONSTRAINT fk_award_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES `supporting_document` (DocumentID)
) ENGINE=InnoDB;

CREATE TABLE `test_result_document` (
    TestResultID INT NOT NULL,
    DocumentID INT NOT NULL,
    PRIMARY KEY (TestResultID, DocumentID),
    CONSTRAINT fk_test_result_document_TestResultID FOREIGN KEY (TestResultID) REFERENCES `standardized_test_result` (TestResultID) ON DELETE CASCADE,
    CONSTRAINT fk_test_result_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES `supporting_document` (DocumentID)
) ENGINE=InnoDB;
CREATE TABLE password_reset_token (
    ResetTokenID BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    UserID INT NOT NULL,
    TokenHash BINARY(32) NOT NULL,
    CreatedAt DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    ExpiresAt DATETIME NOT NULL,
    UsedAt DATETIME NULL,
    CONSTRAINT uq_reset_digest UNIQUE (TokenHash),
    CONSTRAINT fk_reset_user FOREIGN KEY (UserID) REFERENCES `user` (UserID),
    CONSTRAINT ck_reset_ttl CHECK (ExpiresAt = DATE_ADD(CreatedAt, INTERVAL 15 MINUTE)),
    CONSTRAINT ck_reset_use CHECK (UsedAt IS NULL OR (UsedAt >= CreatedAt AND UsedAt < ExpiresAt))
) ENGINE=InnoDB;

CREATE TABLE security_event_log (
    EventID BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    UserID INT NULL,
    EventType VARCHAR(50) NOT NULL,
    EventResult ENUM('Success','Failure') NOT NULL,
    TargetResource VARCHAR(255) NULL,
    IPAddress VARCHAR(45) NULL,
    CreatedAt DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_event_user FOREIGN KEY (UserID) REFERENCES `user` (UserID),
    CONSTRAINT ck_event_type CHECK (CHAR_LENGTH(TRIM(EventType)) > 0)
) ENGINE=InnoDB;
