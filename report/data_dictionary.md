# ScholarLink — Data Dictionary

This dictionary describes the 33 tables declared in `01_schema.sql` for MySQL 8.0.16+ with InnoDB and utf8mb4. A dash denotes no explicit default. PK denotes a primary key, FK a foreign key and UQ a unique constraint. Each parenthesized group is one key. Foreign keys restrict parent deletion and updates unless a different action is shown.

## Scholarship capacity and offer responses

- `scholarship.Category` is either `MeritBased` or `SpecialEncouragement` (BR13–BR18). Each merit rate is a distinct configuration. `CapacityMode` determines whether an award draws on a college allocation. `Status` indicates whether the scholarship is active.
- Offer calculations use at most one merit component and any distinct approved special encouragement components. If a merit award exists, its rate already includes the tuition subsidy. Otherwise, use a 35% fallback base, stored only as part of the offer total. Add approved encouragement rates in percentage points and cap the result at 100%. The fallback is not a scholarship configuration or an award row and consumes no slots (BR13, BR16, BR18–BR19).
- The expected approved offer total is between 35% and 100%. The existing single-row SQL CHECK bounds the total to 0–100%; the exact formula and the 35% minimum require workflow validation. Vingroup Family uses its configured rate; 5% is the illustrative rate in the current seed data.
- `Unlimited` requires no allocation. For `Limited`, the administrator must configure `SCHOLARSHIP_SLOT.MaxSlots` as a nonnegative integer for each applicable college, scholarship and admission period before offering that award (BR21–BR24). Zero means no places are allocated. A missing allocation blocks offer issuance and does not imply unlimited capacity. Each limited award must have a matching AWARD_SLOT link. The schema alone cannot enforce this conditional requirement.
- For each allocation, available slots equal `MaxSlots` less the number of linked awards with an Issued or Accepted offer. Issued offers reserve places. Acceptance converts a reservation into consumption. Declined and Expired offers release places. Approved offers await issuance. These calculations leave `MaxSlots` unchanged.
- `admission_offer.RespondedBy` references `applicant.UserID`. To verify ownership, follow the offer to its application, match `application.ApplicantID` to `applicant.ApplicantID`, then compare the resulting `UserID` with the responder.

## Enforcement boundaries

The supplied schema declares the constraints listed below. The following workflow checks require additional enforcement. The supplied SQL files do not define triggers or procedures for these checks.

| Operation | Required validation |
|---|---|
| Account creation | Create exactly one matching subtype and protect the role assignment. |
| Submission | Start in Draft. Check the open period, profile, primary guardian and one to three consecutive preferences for majors offered in that period. |
| Profile maintenance | Keep guardians and supporting documents within the correct application or applicant. Freeze submitted details and preferences. Preserve prior versions. |
| Status changes | Validate transitions, append history and prevent changes to historical records. |
| Award approval | Validate eligibility, at most one MeritBased component, distinct SpecialEncouragement components, the configured rates, the 35% fallback only if no merit exists, and the total discount formula and 35–100% range. |
| Offer issuance | Require a matching allocation and AWARD_SLOT link for each Limited award. Unlimited awards require no slot link. Lock the relevant rows and check capacity before reserving places in a transaction. |
| Response and expiry | Verify the applicant and deadline, synchronize application and offer states, and prevent duplicate decisions. |

## college

College offering majors.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| CollegeID | `INT` | No | — | PK, AUTO | College |
| CollegeName | `VARCHAR(100)` | No | — | UQ | College name |

- `CONSTRAINT uq_college_CollegeName UNIQUE (CollegeName)`

## major

Study major.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| MajorID | `INT` | No | — | PK, AUTO | Major |
| CollegeID | `INT` | No | — | FK → college.CollegeID | College |
| MajorName | `VARCHAR(100)` | No | — | UQ | Major name |
| Status | `ENUM('Active','Inactive')` | No | 'Active' | — | Lifecycle state |

- `CONSTRAINT fk_major_CollegeID FOREIGN KEY (CollegeID) REFERENCES college (CollegeID)`
- `CONSTRAINT uq_major_MajorName UNIQUE (MajorName)`

## admission_period

Yearly admission cycle.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AdmissionPeriodID | `INT` | No | — | PK, AUTO | Admission period |
| AcademicYear | `CHAR(9)` | No | — | UQ | Academic year, YYYY-YYYY |
| OpeningDate | `DATE` | No | — | — | First day for submissions |
| ClosingDate | `DATE` | No | — | — | Last day for submissions |
| Status | `ENUM('Planned','Open','Closed')` | No | 'Planned' | — | Lifecycle state |

- `CONSTRAINT uq_admission_period_AcademicYear UNIQUE (AcademicYear)`
- `CONSTRAINT ck_admission_period_1 CHECK (ClosingDate >= OpeningDate)`
- `CONSTRAINT ck_admission_period_2 CHECK (AcademicYear REGEXP '^[0-9]{4}-[0-9]{4}$')`

## admission_period_major

Majors opened in a period.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AdmissionPeriodID | `INT` | No | — | PK (composite), FK → admission_period.AdmissionPeriodID | Admission period |
| MajorID | `INT` | No | — | PK (composite), FK → major.MajorID | Major |

- `PRIMARY KEY (AdmissionPeriodID, MajorID)`
- `CONSTRAINT fk_admission_period_major_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES admission_period (AdmissionPeriodID) ON DELETE CASCADE`
- `CONSTRAINT fk_admission_period_major_MajorID FOREIGN KEY (MajorID) REFERENCES major (MajorID)`

## high_school

High school catalogue.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| HighSchoolID | `INT` | No | — | PK, AUTO | High school |
| SchoolName | `VARCHAR(150)` | No | — | UQ (composite) | School name |
| Country | `VARCHAR(60)` | No | 'Vietnam' | UQ (composite) | Country |
| City | `VARCHAR(80)` | No | — | UQ (composite) | City |
| IsVinschool | `TINYINT(1)` | No | 0 | — | Vinschool flag |

- `CONSTRAINT uk_high_school_1 UNIQUE (SchoolName, City, Country)`
- `CONSTRAINT ck_high_school_1 CHECK (IsVinschool IN (0,1))`

## user

Login account; exactly one role.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| UserID | `INT` | No | — | PK, AUTO | User account identifier |
| Email | `VARCHAR(255)` | No | — | UQ | E-mail address |
| FullName | `VARCHAR(120)` | No | — | — | Full name |
| PasswordHash | `VARCHAR(255)` | No | — | — | Argon2id encoded hash with individual salt, never plaintext |
| Role | `ENUM('Applicant','Administrator')` | No | — | — | User role (in extracurricular_activity: position held) |
| AccountStatus | `ENUM('Active','Suspended','Deactivated')` | No | 'Active' | — | Account state |

- `CONSTRAINT uq_user_Email UNIQUE (Email)`
- `CONSTRAINT ck_user_1 CHECK (Email LIKE '%_@_%._%')`

## applicant

Applicant subtype of user.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| UserID | `INT` | No | — | PK, FK → user.UserID | User account identifier |
| ApplicantID | `INT` | No | — | UQ | Applicant business identifier |

- `CONSTRAINT fk_applicant_UserID FOREIGN KEY (UserID) REFERENCES user (UserID)`
- `CONSTRAINT uq_applicant_ApplicantID UNIQUE (ApplicantID)`

## administrator

Administrator subtype of user.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| UserID | `INT` | No | — | PK, FK → user.UserID | User account identifier |
| EmployeeID | `VARCHAR(20)` | No | — | UQ | Staff number |

- `CONSTRAINT fk_administrator_UserID FOREIGN KEY (UserID) REFERENCES user (UserID)`
- `CONSTRAINT uq_administrator_EmployeeID UNIQUE (EmployeeID)`

## guardian

Guardian identity slot of an applicant (one primary, one secondary at most).

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| GuardianID | `INT` | No | — | PK, AUTO | Guardian |
| ApplicantID | `INT` | No | — | FK → applicant.ApplicantID, UQ (composite) | Applicant business identifier |
| GuardianType | `ENUM('Primary','Secondary')` | No | — | UQ (composite) | Primary or secondary |

- `CONSTRAINT fk_guardian_ApplicantID FOREIGN KEY (ApplicantID) REFERENCES applicant (ApplicantID)`
- `CONSTRAINT uk_guardian_1 UNIQUE (ApplicantID, GuardianType)`

## application

One application per applicant per admission period.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ApplicationID | `INT` | No | — | PK, AUTO | Application |
| ApplicantID | `INT` | No | — | FK → applicant.ApplicantID, UQ (composite) | Applicant business identifier |
| AdmissionPeriodID | `INT` | No | — | FK → admission_period.AdmissionPeriodID, UQ (composite) | Admission period |
| AssignedAdminID | `INT` | Yes | — | FK → administrator.UserID | Admin in charge |
| LastChangedBy | `INT` | No | — | FK → user.UserID | User who made the last change |
| Status | `ENUM('Draft','Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn')` | No | 'Draft' | — | Lifecycle state |
| SubmittedAt | `DATETIME` | Yes | — | — | Submission time |
| LastChangedAt | `DATETIME` | No | CURRENT_TIMESTAMP | — | Last change time |

- `CONSTRAINT fk_application_ApplicantID FOREIGN KEY (ApplicantID) REFERENCES applicant (ApplicantID)`
- `CONSTRAINT fk_application_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES admission_period (AdmissionPeriodID)`
- `CONSTRAINT fk_application_AssignedAdminID FOREIGN KEY (AssignedAdminID) REFERENCES administrator (UserID)`
- `CONSTRAINT fk_application_LastChangedBy FOREIGN KEY (LastChangedBy) REFERENCES user (UserID)`
- `CONSTRAINT uk_application_1 UNIQUE (ApplicantID, AdmissionPeriodID)`
- `CONSTRAINT ck_application_1 CHECK (Status IN ('Draft','Withdrawn') OR (SubmittedAt IS NOT NULL))`
- `CONSTRAINT ck_application_2 CHECK (Status <> 'Draft' OR SubmittedAt IS NULL)`
- `CONSTRAINT ck_application_3 CHECK (SubmittedAt IS NULL OR AssignedAdminID IS NOT NULL)`
- `CONSTRAINT ck_application_4 CHECK (SubmittedAt IS NULL OR LastChangedAt >= SubmittedAt)`

## application_status_history

Application status transitions, actors, timestamps and decision reasons.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| HistoryID | `INT` | No | — | PK, AUTO | History row |
| ApplicationID | `INT` | No | — | FK → application.ApplicationID | Application |
| ChangedBy | `INT` | No | — | FK → user.UserID | User who changed the status |
| OldStatus | `VARCHAR(20)` | Yes | — | — | Previous status |
| NewStatus | `VARCHAR(20)` | No | — | — | New status |
| ChangedAt | `DATETIME` | No | CURRENT_TIMESTAMP | — | Time of change |
| DecisionReason | `VARCHAR(500)` | Yes | — | — | Reason for decision |

- `CONSTRAINT fk_application_status_history_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`
- `CONSTRAINT fk_application_status_history_ChangedBy FOREIGN KEY (ChangedBy) REFERENCES user (UserID)`
- `CONSTRAINT ck_application_status_history_1 CHECK (OldStatus IS NULL OR OldStatus <> NewStatus)`

## profile_version

Applicant profile as submitted with one application.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ApplicationID | `INT` | No | — | PK, FK → application.ApplicationID | Application |
| SubmittedName | `VARCHAR(120)` | Yes | — | — | Name at submission |
| SubmittedEmail | `VARCHAR(255)` | Yes | — | — | E-mail at submission |
| PreferredName | `VARCHAR(60)` | Yes | — | — | Preferred name |
| Gender | `ENUM('Female','Male','Other','Undisclosed')` | Yes | — | — | Gender |
| PhoneNumber | `VARCHAR(20)` | Yes | — | — | Phone number |
| CurrentAddress | `VARCHAR(255)` | Yes | — | — | Current address |
| PermanentAddress | `VARCHAR(255)` | Yes | — | — | Permanent address |
| Ethnicity | `VARCHAR(50)` | Yes | — | — | Ethnicity (sensitive) |
| Religion | `VARCHAR(50)` | Yes | — | — | Religion (sensitive) |
| PersonalEssay | `TEXT` | Yes | — | — | Personal essay |
| IdentityNumberEncrypted | VARBINARY(64) | Yes | NULL | — | 16 bytes of AES-256-CBC ciphertext for 12 synthetic digits |
| IdentityNumberIV | BINARY(16) | Yes | NULL | — | Random IV per encryption |
| IdentityNumberMAC | BINARY(32) | Yes | NULL | — | HMAC-SHA256 over application ID, IV and ciphertext |

The three identity fields must be present together or all NULL. Verify the MAC before decryption.

- `CONSTRAINT fk_profile_version_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`

## guardian_version

Guardian details as submitted with one application.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ApplicationID | `INT` | No | — | PK (composite), FK → profile_version.ApplicationID | Application |
| GuardianID | `INT` | No | — | PK (composite), FK → guardian.GuardianID | Guardian |
| FullName | `VARCHAR(120)` | No | — | — | Full name |
| RelationshipType | `VARCHAR(30)` | No | — | — | Relationship to applicant |
| Email | `VARCHAR(255)` | Yes | — | — | E-mail address |
| PhoneNumber | `VARCHAR(20)` | No | — | — | Phone number |
| JobRole | `VARCHAR(100)` | Yes | — | — | Job |
| IsVingroupEmployee | `TINYINT(1)` | No | 0 | — | Vingroup employee flag |
| VingroupOrganization | `VARCHAR(100)` | Yes | — | — | Vingroup unit, only if employee |

- `PRIMARY KEY (ApplicationID, GuardianID)`
- `CONSTRAINT fk_guardian_version_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT fk_guardian_version_GuardianID FOREIGN KEY (GuardianID) REFERENCES guardian (GuardianID)`
- `CONSTRAINT ck_guardian_version_1 CHECK (IsVingroupEmployee IN (0,1))`
- `CONSTRAINT ck_guardian_version_2 CHECK ((IsVingroupEmployee = 1) = (VingroupOrganization IS NOT NULL))`

## application_preference

Ranked major choices (1–3).

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| PreferenceID | `INT` | No | — | PK, UQ (composite), AUTO | Preference |
| ApplicationID | `INT` | No | — | FK → application.ApplicationID, UQ (composite), UQ (composite), UQ (composite) | Application |
| MajorID | `INT` | No | — | FK → major.MajorID, UQ (composite) | Major |
| PreferenceRank | `TINYINT` | No | — | UQ (composite) | 1 = first choice |

- `CONSTRAINT fk_application_preference_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`
- `CONSTRAINT fk_application_preference_MajorID FOREIGN KEY (MajorID) REFERENCES major (MajorID)`
- `CONSTRAINT uk_application_preference_1 UNIQUE (ApplicationID, MajorID)`
- `CONSTRAINT uk_application_preference_2 UNIQUE (ApplicationID, PreferenceRank)`
- `CONSTRAINT uk_application_preference_3 UNIQUE (PreferenceID, ApplicationID)`
- `CONSTRAINT ck_application_preference_1 CHECK (PreferenceRank BETWEEN 1 AND 3)`

## interview

At most one interview per application.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| InterviewID | `INT` | No | — | PK, AUTO | Interview |
| ApplicationID | `INT` | No | — | UQ, FK → application.ApplicationID | Application |
| RecordedBy | `INT` | Yes | — | FK → administrator.UserID | Admin who recorded the interview |
| ScheduledFor | `DATETIME` | No | — | — | Appointment time |
| ScheduledAt | `DATETIME` | No | — | — | Booking time |
| Outcome | `ENUM('Pass','Fail','Waitlist')` | Yes | — | — | Result |
| RecordedAt | `DATETIME` | Yes | — | — | Result recording time |

- `CONSTRAINT uq_interview_ApplicationID UNIQUE (ApplicationID)`
- `CONSTRAINT fk_interview_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`
- `CONSTRAINT fk_interview_RecordedBy FOREIGN KEY (RecordedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT ck_interview_1 CHECK (ScheduledFor > ScheduledAt)`
- `CONSTRAINT ck_interview_2 CHECK ((Outcome IS NULL) = (RecordedAt IS NULL))`
- `CONSTRAINT ck_interview_3 CHECK ((Outcome IS NULL) = (RecordedBy IS NULL))`
- `CONSTRAINT ck_interview_4 CHECK (RecordedAt IS NULL OR RecordedAt >= ScheduledFor)`

## admission_offer

Offer for one chosen preference, with response and discount tracking.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| OfferID | `INT` | No | — | PK, AUTO | Offer |
| ApplicationID | `INT` | No | — | UQ, FK → application.ApplicationID, FK (composite) | Application |
| PreferenceID | `INT` | No | — | UQ, FK (composite) | Preference |
| ApprovedBy | `INT` | No | — | FK → administrator.UserID | Approving admin |
| IssuedBy | `INT` | Yes | — | FK → administrator.UserID | Administrator who issued the offer, if issued |
| RespondedBy | `INT` | Yes | — | FK → applicant.UserID | User ID of the responding applicant |
| DiscountAppliedBy | `INT` | Yes | — | FK → administrator.UserID | Admin who applied the discount |
| ApprovedDiscountPercent | `DECIMAL(5,2)` | No | 0 | — | Approved discount (%) |
| ApprovedAt | `DATETIME` | No | — | — | Approval time |
| IssuedAt | `DATETIME` | Yes | — | — | Issue time |
| ResponseDeadline | `DATETIME` | Yes | — | — | Reply deadline |
| OfferStatus | `ENUM('Approved','Issued','Accepted','Declined','Expired')` | No | 'Approved' | — | Offer state |
| RespondedAt | `DATETIME` | Yes | — | — | Response time |
| ExpiredAt | `DATETIME` | Yes | — | — | Expiry time |
| DiscountAppliedAt | `DATETIME` | Yes | — | — | Discount application time |

- `CONSTRAINT uq_admission_offer_ApplicationID UNIQUE (ApplicationID)`
- `CONSTRAINT fk_admission_offer_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`
- `CONSTRAINT uq_admission_offer_PreferenceID UNIQUE (PreferenceID)`
- `CONSTRAINT fk_admission_offer_ApprovedBy FOREIGN KEY (ApprovedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT fk_admission_offer_IssuedBy FOREIGN KEY (IssuedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT fk_admission_offer_RespondedBy FOREIGN KEY (RespondedBy) REFERENCES applicant (UserID)`
- `CONSTRAINT fk_admission_offer_DiscountAppliedBy FOREIGN KEY (DiscountAppliedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT fkc_admission_offer_1 FOREIGN KEY (PreferenceID, ApplicationID) REFERENCES application_preference (PreferenceID, ApplicationID)`
- `CONSTRAINT ck_admission_offer_1 CHECK (ApprovedDiscountPercent BETWEEN 0 AND 100)`
- `CONSTRAINT ck_admission_offer_2 CHECK ((OfferStatus = 'Approved') = (IssuedAt IS NULL))`
- `CONSTRAINT ck_admission_offer_3 CHECK ((IssuedAt IS NULL) = (IssuedBy IS NULL))`
- `CONSTRAINT ck_admission_offer_4 CHECK ((IssuedAt IS NULL) = (ResponseDeadline IS NULL))`
- `CONSTRAINT ck_admission_offer_5 CHECK (IssuedAt IS NULL OR (IssuedAt >= ApprovedAt AND ResponseDeadline > IssuedAt))`
- `CONSTRAINT ck_admission_offer_6 CHECK ((OfferStatus IN ('Accepted','Declined')) = (RespondedAt IS NOT NULL))`
- `CONSTRAINT ck_admission_offer_7 CHECK ((RespondedAt IS NULL) = (RespondedBy IS NULL))`
- `CONSTRAINT ck_admission_offer_8 CHECK ((OfferStatus = 'Expired') = (ExpiredAt IS NOT NULL))`
- `CONSTRAINT ck_admission_offer_9 CHECK ((DiscountAppliedAt IS NULL) = (DiscountAppliedBy IS NULL))`
- `CONSTRAINT ck_admission_offer_10 CHECK (DiscountAppliedAt IS NULL OR OfferStatus = 'Accepted')`

## scholarship

Scholarship (tuition discount) scheme.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ScholarshipID | `INT` | No | — | PK, AUTO | Scholarship |
| ScholarshipName | `VARCHAR(150)` | No | — | UQ | Scholarship name |
| Category | `ENUM('MeritBased','SpecialEncouragement')` | No | — | — | Merit-based or special encouragement scholarship; excludes the default 35% subsidy |
| DiscountPercent | `DECIMAL(5,2)` | No | — | — | Standard tuition discount (%) |
| EligibilityScope | `ENUM('AllMajors','SelectedMajors')` | No | 'AllMajors' | — | All or selected majors |
| EligibilityCriteria | `TEXT` | No | — | — | Criteria in text |
| CapacityMode | `ENUM('Unlimited','Limited')` | No | 'Unlimited' | — | Unlimited or limited; Limited requires a matching allocation before issuance |
| Status | `ENUM('Draft','Active','Inactive')` | No | 'Draft' | — | Lifecycle state |

- `CONSTRAINT uq_scholarship_ScholarshipName UNIQUE (ScholarshipName)`
- `CONSTRAINT ck_scholarship_1 CHECK (DiscountPercent > 0 AND DiscountPercent <= 100)`

## scholarship_major

Eligible majors when scope is SelectedMajors.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ScholarshipID | `INT` | No | — | PK (composite), FK → scholarship.ScholarshipID | Scholarship |
| MajorID | `INT` | No | — | PK (composite), FK → major.MajorID | Major |

- `PRIMARY KEY (ScholarshipID, MajorID)`
- `CONSTRAINT fk_scholarship_major_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES scholarship (ScholarshipID) ON DELETE CASCADE`
- `CONSTRAINT fk_scholarship_major_MajorID FOREIGN KEY (MajorID) REFERENCES major (MajorID)`

## scholarship_slot

Capacity per college, scholarship and period.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| SlotAllocationID | `INT` | No | — | PK, AUTO | Slot allocation |
| CollegeID | `INT` | No | — | FK → college.CollegeID, UQ (composite) | College |
| ScholarshipID | `INT` | No | — | FK → scholarship.ScholarshipID, UQ (composite) | Scholarship |
| AdmissionPeriodID | `INT` | No | — | FK → admission_period.AdmissionPeriodID, UQ (composite) | Admission period |
| MaxSlots | `INT` | No | — | — | Maximum places for this allocation, including zero |

- `CONSTRAINT fk_scholarship_slot_CollegeID FOREIGN KEY (CollegeID) REFERENCES college (CollegeID)`
- `CONSTRAINT fk_scholarship_slot_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES scholarship (ScholarshipID)`
- `CONSTRAINT fk_scholarship_slot_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES admission_period (AdmissionPeriodID)`
- `CONSTRAINT uk_scholarship_slot_1 UNIQUE (CollegeID, ScholarshipID, AdmissionPeriodID)`
- `CONSTRAINT ck_scholarship_slot_1 CHECK (MaxSlots >= 0)`

## scholarship_award

Scholarships included in an offer.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ScholarshipAwardID | `INT` | No | — | PK, AUTO | Scholarship award |
| OfferID | `INT` | No | — | FK → admission_offer.OfferID, UQ (composite) | Offer |
| ScholarshipID | `INT` | No | — | FK → scholarship.ScholarshipID, UQ (composite) | Scholarship |
| ApprovedDiscountPercent | `DECIMAL(5,2)` | No | — | — | Approved discount (%) |

- `CONSTRAINT fk_scholarship_award_OfferID FOREIGN KEY (OfferID) REFERENCES admission_offer (OfferID)`
- `CONSTRAINT fk_scholarship_award_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES scholarship (ScholarshipID)`
- `CONSTRAINT uk_scholarship_award_1 UNIQUE (OfferID, ScholarshipID)`
- `CONSTRAINT ck_scholarship_award_1 CHECK (ApprovedDiscountPercent > 0 AND ApprovedDiscountPercent <= 100)`

## award_slot

Links a limited award to the allocation used to calculate reserved and consumed places.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ScholarshipAwardID | `INT` | No | — | PK, FK → scholarship_award.ScholarshipAwardID | Scholarship award |
| SlotAllocationID | `INT` | No | — | FK → scholarship_slot.SlotAllocationID | Slot allocation |

- `CONSTRAINT fk_award_slot_ScholarshipAwardID FOREIGN KEY (ScholarshipAwardID) REFERENCES scholarship_award (ScholarshipAwardID)`
- `CONSTRAINT fk_award_slot_SlotAllocationID FOREIGN KEY (SlotAllocationID) REFERENCES scholarship_slot (SlotAllocationID)`

## supporting_document

Uploaded file metadata and verification.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| DocumentID | `INT` | No | — | PK, AUTO | Document |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID | Application |
| DocumentType | `ENUM('Transcript','Certificate','TestScore','ActivityProof','IdentityDocument')` | No | — | — | Kind of document |
| FileReference | `VARCHAR(255)` | No | — | UQ | Path or key of the stored file |
| UploadedAt | `DATETIME` | No | CURRENT_TIMESTAMP | — | Upload time |
| VerifiedBy | `INT` | Yes | — | FK → administrator.UserID | Admin who verified or rejected |
| VerificationStatus | `ENUM('Pending','Verified','Rejected')` | No | 'Pending' | — | Verification state |
| VerifiedAt | `DATETIME` | Yes | — | — | Verification time |
| RejectionReason | `VARCHAR(500)` | Yes | — | — | Required when rejected |

- `CONSTRAINT fk_supporting_document_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT uq_supporting_document_FileReference UNIQUE (FileReference)`
- `CONSTRAINT fk_supporting_document_VerifiedBy FOREIGN KEY (VerifiedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT ck_supporting_document_1 CHECK ((VerificationStatus = 'Pending') = (VerifiedAt IS NULL))`
- `CONSTRAINT ck_supporting_document_2 CHECK ((VerificationStatus = 'Pending') = (VerifiedBy IS NULL))`
- `CONSTRAINT ck_supporting_document_3 CHECK ((VerificationStatus = 'Rejected') = (RejectionReason IS NOT NULL))`

## applicant_reference

Referees and their verification.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ReferenceID | `INT` | No | — | PK, AUTO | Reference |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID | Application |
| FullName | `VARCHAR(120)` | No | — | — | Full name |
| Organization | `VARCHAR(150)` | No | — | — | Organisation |
| Position | `VARCHAR(100)` | Yes | — | — | Referee position |
| Relationship | `VARCHAR(60)` | No | — | — | Referee relationship |
| Email | `VARCHAR(255)` | No | — | — | E-mail address |
| PhoneNumber | `VARCHAR(20)` | Yes | — | — | Phone number |
| VerifiedBy | `INT` | Yes | — | FK → administrator.UserID | Admin who verified or rejected |
| VerificationStatus | `ENUM('Pending','Verified','Rejected')` | No | 'Pending' | — | Verification state |
| VerifiedAt | `DATETIME` | Yes | — | — | Verification time |
| RejectionReason | `VARCHAR(500)` | Yes | — | — | Required when rejected |

- `CONSTRAINT fk_applicant_reference_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT fk_applicant_reference_VerifiedBy FOREIGN KEY (VerifiedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT ck_applicant_reference_1 CHECK ((VerificationStatus = 'Pending') = (VerifiedAt IS NULL))`
- `CONSTRAINT ck_applicant_reference_2 CHECK ((VerificationStatus = 'Pending') = (VerifiedBy IS NULL))`
- `CONSTRAINT ck_applicant_reference_3 CHECK ((VerificationStatus = 'Rejected') = (RejectionReason IS NOT NULL))`

## academic_record

GPA per grade and semester.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AcademicRecordID | `INT` | No | — | PK, AUTO | Academic record |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID, UQ (composite) | Application |
| HighSchoolID | `INT` | No | — | FK → high_school.HighSchoolID | High school |
| GradeLevel | `TINYINT` | No | — | UQ (composite) | Grade 9–12 |
| Semester | `TINYINT` | No | — | UQ (composite) | Semester 1 or 2 |
| GPA | `DECIMAL(4,2)` | No | — | — | Grade point average |
| GPAScale | `DECIMAL(4,2)` | No | 10 | — | Maximum of the GPA scale |

- `CONSTRAINT fk_academic_record_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT fk_academic_record_HighSchoolID FOREIGN KEY (HighSchoolID) REFERENCES high_school (HighSchoolID)`
- `CONSTRAINT uk_academic_record_1 UNIQUE (ApplicationID, GradeLevel, Semester)`
- `CONSTRAINT ck_academic_record_1 CHECK (GradeLevel BETWEEN 9 AND 12)`
- `CONSTRAINT ck_academic_record_2 CHECK (Semester IN (1,2))`
- `CONSTRAINT ck_academic_record_3 CHECK (GPAScale > 0 AND GPA BETWEEN 0 AND GPAScale)`

## extracurricular_activity

Activities.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ActivityID | `INT` | No | — | PK, AUTO | Activity |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID | Application |
| ActivityName | `VARCHAR(150)` | No | — | — | Activity name |
| Organization | `VARCHAR(150)` | Yes | — | — | Organisation |
| Role | `VARCHAR(80)` | Yes | — | — | User role (in extracurricular_activity: position held) |
| StartDate | `DATE` | No | — | — | Start date |
| EndDate | `DATE` | Yes | — | — | End date, NULL if ongoing |
| Description | `TEXT` | Yes | — | — | Description |
| Achievements | `TEXT` | Yes | — | — | Achievements |

- `CONSTRAINT fk_extracurricular_activity_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT ck_extracurricular_activity_1 CHECK (EndDate IS NULL OR EndDate >= StartDate)`

## award_and_honor

Awards and honours.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AwardID | `INT` | No | — | PK, AUTO | Award or honour |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID | Application |
| AwardName | `VARCHAR(150)` | No | — | — | Award name |
| IssuingOrganization | `VARCHAR(150)` | No | — | — | Issuer |
| ReceivedDate | `DATE` | No | — | — | Date received |
| AwardLevel | `ENUM('School','District','Provincial','National','International')` | No | — | — | Level of award |
| Description | `TEXT` | Yes | — | — | Description |

- `CONSTRAINT fk_award_and_honor_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`

## standardized_test_result

IELTS, SAT and similar results.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| TestResultID | `INT` | No | — | PK, AUTO | Test result |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID | Application |
| TestName | `ENUM('IELTS','TOEFL','SAT','ACT')` | No | — | — | Test name |
| ScoreOrLevel | `VARCHAR(20)` | No | — | — | Score or level as text |
| ObtainedDate | `DATE` | No | — | — | Date obtained |
| ExpirationDate | `DATE` | Yes | — | — | Expiry date |

- `CONSTRAINT fk_standardized_test_result_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT ck_standardized_test_result_1 CHECK (ExpirationDate IS NULL OR ExpirationDate > ObtainedDate)`

## academic_document

Links academic records to documents.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AcademicRecordID | `INT` | No | — | PK (composite), FK → academic_record.AcademicRecordID | Academic record |
| DocumentID | `INT` | No | — | PK (composite), FK → supporting_document.DocumentID | Document |

- `PRIMARY KEY (AcademicRecordID, DocumentID)`
- `CONSTRAINT fk_academic_document_AcademicRecordID FOREIGN KEY (AcademicRecordID) REFERENCES academic_record (AcademicRecordID) ON DELETE CASCADE`
- `CONSTRAINT fk_academic_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES supporting_document (DocumentID)`

## activity_document

Links activities to documents.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ActivityID | `INT` | No | — | PK (composite), FK → extracurricular_activity.ActivityID | Activity |
| DocumentID | `INT` | No | — | PK (composite), FK → supporting_document.DocumentID | Document |

- `PRIMARY KEY (ActivityID, DocumentID)`
- `CONSTRAINT fk_activity_document_ActivityID FOREIGN KEY (ActivityID) REFERENCES extracurricular_activity (ActivityID) ON DELETE CASCADE`
- `CONSTRAINT fk_activity_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES supporting_document (DocumentID)`

## award_document

Links awards to documents.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AwardID | `INT` | No | — | PK (composite), FK → award_and_honor.AwardID | Award or honour |
| DocumentID | `INT` | No | — | PK (composite), FK → supporting_document.DocumentID | Document |

- `PRIMARY KEY (AwardID, DocumentID)`
- `CONSTRAINT fk_award_document_AwardID FOREIGN KEY (AwardID) REFERENCES award_and_honor (AwardID) ON DELETE CASCADE`
- `CONSTRAINT fk_award_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES supporting_document (DocumentID)`

## test_result_document

Links test results to documents.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| TestResultID | `INT` | No | — | PK (composite), FK → standardized_test_result.TestResultID | Test result |
| DocumentID | `INT` | No | — | PK (composite), FK → supporting_document.DocumentID | Document |

- `PRIMARY KEY (TestResultID, DocumentID)`
- `CONSTRAINT fk_test_result_document_TestResultID FOREIGN KEY (TestResultID) REFERENCES standardized_test_result (TestResultID) ON DELETE CASCADE`
- `CONSTRAINT fk_test_result_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES supporting_document (DocumentID)`

## password_reset_token

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ResetTokenID | BIGINT | No | AUTO_INCREMENT | PK | Reset request |
| UserID | INT | No | — | FK → user.UserID | Registered account |
| TokenHash | BINARY(32) | No | — | UQ | SHA-256 digest of a high-entropy random token |
| CreatedAt | DATETIME | No | CURRENT_TIMESTAMP | — | Issue time |
| ExpiresAt | DATETIME | No | — | — | Exactly 15 minutes after issue |
| UsedAt | DATETIME | Yes | NULL | — | Redemption time in [CreatedAt, ExpiresAt) |

Each account may have zero or more requests. The backend must consume tokens atomically and invalidate outstanding tokens on password change. Use UTC for all security timestamps.

## security_event_log

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| EventID | BIGINT | No | AUTO_INCREMENT | PK | Event identifier |
| UserID | INT | Yes | NULL | FK → user.UserID | Known account, otherwise NULL |
| EventType | VARCHAR(50) | No | — | — | Nonblank event code |
| EventResult | ENUM('Success','Failure') | No | — | — | Outcome |
| TargetResource | VARCHAR(255) | Yes | NULL | — | Resource type and ID only |
| IPAddress | VARCHAR(45) | Yes | NULL | — | IPv4 or IPv6 when available |
| CreatedAt | DATETIME | No | CURRENT_TIMESTAMP | — | Event time |

Each account may have zero or more events. Anonymous attempts have no linked account. Runtime writers should have append-only access.
