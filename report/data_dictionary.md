# ScholarLink — Data Dictionary

MySQL 8.0.18+ | InnoDB | utf8mb4 | **33 tables, 201 columns**

Source: the accompanying 01_schema.sql, latest update on 29 December 2026 and the existing repository dictionary. PK = primary key, FK = foreign key, UQ = unique key, AUTO = auto increment. A dash means no explicit DEFAULT clause; nullable columns without one use MySQL's implicit NULL default. Composite keys are listed as named groups in the constraints below. Unless otherwise stated foreign keys use MySQL's default restrictive (NO ACTION/RESTRICT) update/delete behavior. All declared table constraints are reproduced verbatim in meaning, with whitespace normalized.

## Cross-table and security semantics

- APPLICANT.UserID is the shared subtype key and APPLICANT.ApplicantID is the application business key. The encrypted identity bundle uses AES-256-CBC plus integrity HMAC and lookup HMAC (separate private keys). All four fields must be NULL or non-NULL together. Ciphertext supports 1–64 bytes of normalized UTF-8 input plus padding. Lookup digest uniqueness is account-level; MySQL permits multiple NULLs. No raw IdentificationID is stored. Use the same canonicalization (trim and uppercase) and 8-byte big-endian UserID MAC binding in loader/backend.
- PROFILE_VERSION remains an annual application snapshot. Structured addresses are nullable during draft and ward/commune may be absent when unknown. Seed keeps existing street and city; ward is not inferred. SubmittedName and SubmittedEmail are refreshed from the current account at submission and then preserved. An encrypted applicant identity is required by the submission procedure.
- Application date checks against the Open admission period require cross-table validation; annual October 15 (preceding year)–August 15 date bounds are constrained within ADMISSION_PERIOD. Review/issue can continue afterward.
- DocumentType CV and IdentityDocument must each occur exactly once for a submitted application; every listed activity must have a same-profile document. These are submission workflow checks, not universal draft cardinality constraints. References are optional, but all supplied documents and references must be Verified before Form Passed. Form Passed is a milestone; Interview Passed is Outcome=Pass.
- Administrator reassignment by the current active assignee is allowed only on an active submitted case before Pass or Fail; verify the new assignee and forbid reassignment afterward. The Pass recorder must approve and issue; the row CHECK enforces approval/issue actor equality but the interview and assignment relationship requires controlled workflow.
- ADMISSION_OFFER.RespondedBy → APPLICANT.UserID; verify the owner through APPLICATION.ApplicantID → APPLICANT.ApplicantID. Approved offers have no issue actor/time or deadline; Issued offers reserve capacity. Accepted offers consume capacity; Declined and Expired free capacity. Expiry is scheduled periodically through an authorized procedure. Approved offers occupy no slots. The deadline is exactly IssuedAt + 14 days; acceptance/decline is strict before it.
- Scholarship total = MIN(100, base + approved distinct special encouragement percentage points), where base is the merit rate if present, otherwise 35. The 35% fallback is not an award and consumes no slot. Each limited award requires the allocation matching selected major's college, scholarship and period; unlimited awards use no allocation. AvailableSlots = MaxSlots − reserved − consumed. Derived capacity must be maintained with transactional locking, not by decrementing MaxSlots.
- Use current cohort reporting (SubmittedAt, IssuedAt) with day, month and academic-year filtering; historical as-of reconstruction is out of scope. Retain submitted data and history; do not expose identifying values in aggregate reports.
- Password reset links are hashed, single-use and 15 minutes long. Invalidate other unused links and revoke sessions after password change/reset. Security events are append-only; anonymous failures may have NULL UserID; security event times use UTC. Admissions dates and workflows use Vietnam local time.
- Interview and assignee fields store current decisions only, not superseded Waitlist and reassignment events. Vinschool graduation is manually confirmed by the assignee from verified evidence. The schema is a clean-install core DDL; corrected procedures, triggers and privileges require clean MySQL execution testing and the web adapter requires integration review. No new core table is introduced for scheduling or application rounds.

## college

College offering majors.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| CollegeID | `INT` | No | — | PK, AUTO | College |
| CollegeName | `VARCHAR(100)` | No | — | UQ | College name |

**Table constraints**

- `CONSTRAINT uq_college_CollegeName UNIQUE (CollegeName)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## major

Study major.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| MajorID | `INT` | No | — | PK, AUTO | Major |
| CollegeID | `INT` | No | — | FK → college.CollegeID | College |
| MajorName | `VARCHAR(100)` | No | — | UQ | Major name |
| Status | `ENUM('Active','Inactive')` | No | 'Active' | — | Lifecycle state |

**Table constraints**

- `CONSTRAINT fk_major_CollegeID FOREIGN KEY (CollegeID) REFERENCES college (CollegeID)`
- `CONSTRAINT uq_major_MajorName UNIQUE (MajorName)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## admission_period

One annual intake with a fixed October 15 (preceding year)–August 15 inclusive submission window; review can continue thereafter.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AdmissionPeriodID | `INT` | No | — | PK, AUTO | Admission period |
| AcademicYear | `CHAR(9)` | No | — | UQ | YYYY-YYYY+1; first year determines the October 15 (preceding year)–August 15 submission window |
| OpeningDate | `DATE` | No | — | — | October 15 of the year before the first year of AcademicYear, inclusive |
| ClosingDate | `DATE` | No | — | — | August 15 in first year of AcademicYear, inclusive; review may continue afterward |
| Status | `ENUM('Planned','Open','Closed')` | No | 'Planned' | — | Lifecycle state |

**Table constraints**

- `CONSTRAINT uq_admission_period_AcademicYear UNIQUE (AcademicYear)`
- `CONSTRAINT ck_admission_period_1 CHECK (ClosingDate >= OpeningDate)`
- `CONSTRAINT ck_admission_period_2 CHECK (AcademicYear REGEXP '^[0-9]{4}-[0-9]{4}$')`
- `CONSTRAINT ck_admission_period_3 CHECK (MONTH(OpeningDate)=10 AND DAYOFMONTH(OpeningDate)=15 AND MONTH(ClosingDate)=8 AND DAYOFMONTH(ClosingDate)=15 AND YEAR(ClosingDate)=YEAR(OpeningDate)+1 AND YEAR(ClosingDate)=CAST(SUBSTRING(AcademicYear,1,4) AS UNSIGNED) AND CAST(SUBSTRING(AcademicYear,6,4) AS UNSIGNED)=YEAR(ClosingDate)+1)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## admission_period_major

Majors opened in a period.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AdmissionPeriodID | `INT` | No | — | PK (composite), FK → admission_period.AdmissionPeriodID | Admission period |
| MajorID | `INT` | No | — | PK (composite), FK → major.MajorID | Major |

**Table constraints**

- `PRIMARY KEY (AdmissionPeriodID, MajorID)`
- `CONSTRAINT fk_admission_period_major_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES admission_period (AdmissionPeriodID) ON DELETE CASCADE`
- `CONSTRAINT fk_admission_period_major_MajorID FOREIGN KEY (MajorID) REFERENCES major (MajorID)`

## high_school

High school catalogue.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| HighSchoolID | `INT` | No | — | PK, AUTO | High school |
| SchoolName | `VARCHAR(150)` | No | — | UQ (uk_high_school_1) | School name |
| Country | `VARCHAR(60)` | No | 'Vietnam' | UQ (uk_high_school_1) | Country |
| City | `VARCHAR(80)` | No | — | UQ (uk_high_school_1) | City |
| IsVinschool | `TINYINT(1)` | No | 0 | — | Vinschool flag |

**Table constraints**

- `CONSTRAINT uk_high_school_1 UNIQUE (SchoolName, City, Country)`
- `CONSTRAINT ck_high_school_1 CHECK (IsVinschool IN (0,1))`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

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

**Table constraints**

- `CONSTRAINT uq_user_Email UNIQUE (Email)`
- `CONSTRAINT ck_user_1 CHECK (Email LIKE '%_@_%._%')`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## applicant

Stable applicant subtype and account-level encrypted identification bundle. One identity may be reused across annual applications.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| UserID | `INT` | No | — | PK, FK → user.UserID | User account identifier |
| ApplicantID | `INT` | No | — | UQ | Applicant business identifier |
| IdentityNumberEncrypted | `VARBINARY(80)` | Yes | — | — | AES-256-CBC ciphertext of canonical identification value, 16–80 bytes; no plaintext |
| IdentityNumberIV | `BINARY(16)` | Yes | — | — | Fresh random 16-byte IV |
| IdentityNumberMAC | `BINARY(32)` | Yes | — | — | HMAC-SHA256 integrity tag over 8-byte big-endian UserID || IV || ciphertext, using separate integrity key |
| IdentityNumberLookupHMAC | `BINARY(32)` | Yes | — | UQ | Deterministic HMAC-SHA256 of normalized identification value, using separate lookup key, unique across applicants when present |

**Table constraints**

- `CONSTRAINT ck_applicant_identity_bundle CHECK ( (IdentityNumberEncrypted IS NULL AND IdentityNumberIV IS NULL AND IdentityNumberMAC IS NULL AND IdentityNumberLookupHMAC IS NULL) OR (IdentityNumberEncrypted IS NOT NULL AND IdentityNumberIV IS NOT NULL AND IdentityNumberMAC IS NOT NULL AND IdentityNumberLookupHMAC IS NOT NULL AND OCTET_LENGTH(IdentityNumberEncrypted) BETWEEN 16 AND 80 AND MOD(OCTET_LENGTH(IdentityNumberEncrypted),16)=0) )`
- `CONSTRAINT uq_applicant_identity_lookup UNIQUE (IdentityNumberLookupHMAC)`
- `CONSTRAINT fk_applicant_UserID FOREIGN KEY (UserID) REFERENCES user (UserID)`
- `CONSTRAINT uq_applicant_ApplicantID UNIQUE (ApplicantID)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## administrator

Administrator subtype of user.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| UserID | `INT` | No | — | PK, FK → user.UserID | User account identifier |
| EmployeeID | `VARCHAR(20)` | No | — | UQ | Staff number |

**Table constraints**

- `CONSTRAINT fk_administrator_UserID FOREIGN KEY (UserID) REFERENCES user (UserID)`
- `CONSTRAINT uq_administrator_EmployeeID UNIQUE (EmployeeID)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## guardian

Guardian identity slot of an applicant (one primary, one secondary at most).

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| GuardianID | `INT` | No | — | PK, AUTO | Guardian |
| ApplicantID | `INT` | No | — | FK → applicant.ApplicantID, UQ (uk_guardian_1) | Applicant business identifier |
| GuardianType | `ENUM('Primary','Secondary')` | No | — | UQ (uk_guardian_1) | Primary or secondary |

**Table constraints**

- `CONSTRAINT fk_guardian_ApplicantID FOREIGN KEY (ApplicantID) REFERENCES applicant (ApplicantID)`
- `CONSTRAINT uk_guardian_1 UNIQUE (ApplicantID, GuardianType)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## application

One application per applicant per admission period.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ApplicationID | `INT` | No | — | PK, AUTO | Application |
| ApplicantID | `INT` | No | — | FK → applicant.ApplicantID, UQ (uk_application_1) | Applicant business identifier |
| AdmissionPeriodID | `INT` | No | — | FK → admission_period.AdmissionPeriodID, UQ (uk_application_1) | Admission period |
| AssignedAdminID | `INT` | Yes | — | FK → administrator.UserID | Admin in charge |
| LastChangedBy | `INT` | No | — | FK → user.UserID | User who made the last change |
| Status | `ENUM('Draft','Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn')` | No | 'Draft' | — | Lifecycle state |
| SubmittedAt | `DATETIME` | Yes | — | — | Submission time |
| LastChangedAt | `DATETIME` | No | CURRENT_TIMESTAMP | — | Last change time |

**Table constraints**

- `CONSTRAINT fk_application_ApplicantID FOREIGN KEY (ApplicantID) REFERENCES applicant (ApplicantID)`
- `CONSTRAINT fk_application_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES admission_period (AdmissionPeriodID)`
- `CONSTRAINT fk_application_AssignedAdminID FOREIGN KEY (AssignedAdminID) REFERENCES administrator (UserID)`
- `CONSTRAINT fk_application_LastChangedBy FOREIGN KEY (LastChangedBy) REFERENCES user (UserID)`
- `CONSTRAINT uk_application_1 UNIQUE (ApplicantID, AdmissionPeriodID)`
- `CONSTRAINT ck_application_1 CHECK (Status IN ('Draft','Withdrawn') OR (SubmittedAt IS NOT NULL))`
- `CONSTRAINT ck_application_2 CHECK (Status <> 'Draft' OR SubmittedAt IS NULL)`
- `CONSTRAINT ck_application_3 CHECK (SubmittedAt IS NULL OR AssignedAdminID IS NOT NULL)`
- `CONSTRAINT ck_application_4 CHECK (SubmittedAt IS NULL OR LastChangedAt >= SubmittedAt)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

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

**Table constraints**

- `CONSTRAINT fk_application_status_history_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`
- `CONSTRAINT fk_application_status_history_ChangedBy FOREIGN KEY (ChangedBy) REFERENCES user (UserID)`
- `CONSTRAINT ck_application_status_history_1 CHECK (OldStatus IS NULL OR OldStatus <> NewStatus)`
- `CONSTRAINT ck_application_status_history_2 CHECK (OldStatus IS NULL OR OldStatus IN ('Draft','Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn'))`
- `CONSTRAINT ck_application_status_history_3 CHECK (NewStatus IN ('Draft','Submitted','UnderReview','Interview','Offered','Rejected','Withdrawn'))`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## profile_version

Historical personal-profile snapshot for exactly one application, including structured addresses; identity ciphertext is not duplicated here.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ApplicationID | `INT` | No | — | PK, FK → application.ApplicationID | Application |
| SubmittedName | `VARCHAR(120)` | Yes | — | — | Name at submission |
| SubmittedEmail | `VARCHAR(255)` | Yes | — | — | E-mail at submission |
| PreferredName | `VARCHAR(60)` | Yes | — | — | Preferred name |
| Gender | `ENUM('Female','Male','Other','Undisclosed')` | Yes | — | — | Gender |
| PhoneNumber | `VARCHAR(20)` | Yes | — | — | Phone number |
| CurrentCountry | `VARCHAR(60)` | Yes | — | — | current address — country |
| CurrentProvinceOrCity | `VARCHAR(100)` | Yes | — | — | current address — province or city |
| CurrentWardOrCommune | `VARCHAR(100)` | Yes | — | — | current address — ward or commune, if known |
| CurrentStreetAddress | `VARCHAR(255)` | Yes | — | — | current address — street address |
| PermanentCountry | `VARCHAR(60)` | Yes | — | — | permanent address — country |
| PermanentProvinceOrCity | `VARCHAR(100)` | Yes | — | — | permanent address — province or city |
| PermanentWardOrCommune | `VARCHAR(100)` | Yes | — | — | permanent address — ward or commune, if known |
| PermanentStreetAddress | `VARCHAR(255)` | Yes | — | — | permanent address — street address |
| Ethnicity | `VARCHAR(50)` | Yes | — | — | Ethnicity (sensitive) |
| Religion | `VARCHAR(50)` | Yes | — | — | Religion (sensitive) |
| PersonalEssay | `TEXT` | Yes | — | — | Personal essay; required at submission, at most 400 words |

**Table constraints**

- `CONSTRAINT fk_profile_version_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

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

**Table constraints**

- `PRIMARY KEY (ApplicationID, GuardianID)`
- `CONSTRAINT fk_guardian_version_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT fk_guardian_version_GuardianID FOREIGN KEY (GuardianID) REFERENCES guardian (GuardianID)`
- `CONSTRAINT ck_guardian_version_1 CHECK (IsVingroupEmployee IN (0,1))`
- `CONSTRAINT ck_guardian_version_2 CHECK ((IsVingroupEmployee = 1) = (VingroupOrganization IS NOT NULL))`

## application_preference

Ranked major choices (1–3) and the admission decision on each.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| PreferenceID | `INT` | No | — | PK, AUTO, UQ (uk_application_preference_3) | Preference |
| ApplicationID | `INT` | No | — | FK → application.ApplicationID, UQ (uk_application_preference_1), UQ (uk_application_preference_2), UQ (uk_application_preference_3) | Application |
| MajorID | `INT` | No | — | FK → major.MajorID, UQ (uk_application_preference_1) | Major |
| PreferenceRank | `TINYINT` | No | — | UQ (uk_application_preference_2) | 1 = first choice |
| EvaluationStatus | `ENUM('Pending','Eligible','Ineligible')` | No | 'Pending' | — | Admission decision, recorded in rank order |
| EvaluationReason | `VARCHAR(500)` | Yes | — | — | Reason for the decision |
| EvaluatedBy | `INT` | Yes | — | FK → administrator.UserID | Administrator who decided |
| EvaluatedAt | `DATETIME` | Yes | — | — | Decision time |

**Table constraints**

- `CONSTRAINT fk_application_preference_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`
- `CONSTRAINT fk_application_preference_MajorID FOREIGN KEY (MajorID) REFERENCES major (MajorID)`
- `CONSTRAINT uk_application_preference_1 UNIQUE (ApplicationID, MajorID)`
- `CONSTRAINT uk_application_preference_2 UNIQUE (ApplicationID, PreferenceRank)`
- `CONSTRAINT uk_application_preference_3 UNIQUE (PreferenceID, ApplicationID)`
- `CONSTRAINT fk_application_preference_EvaluatedBy FOREIGN KEY (EvaluatedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT ck_application_preference_1 CHECK (PreferenceRank BETWEEN 1 AND 3)`
- `CONSTRAINT ck_application_preference_evaluation CHECK ( (EvaluationStatus='Pending' AND EvaluationReason IS NULL AND EvaluatedBy IS NULL AND EvaluatedAt IS NULL) OR (EvaluationStatus IN ('Eligible','Ineligible') AND EvaluationReason IS NOT NULL AND TRIM(EvaluationReason)<>'' AND EvaluatedBy IS NOT NULL AND EvaluatedAt IS NOT NULL) )`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## interview

At most one interview per application.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| InterviewID | `INT` | No | — | PK, AUTO | Interview |
| ApplicationID | `INT` | No | — | UQ, FK → application.ApplicationID | Application |
| RecordedBy | `INT` | Yes | — | FK → administrator.UserID | Administrator who recorded the outcome; NULL until recorded |
| ScheduledFor | `DATETIME` | No | — | — | Appointment time |
| ScheduledAt | `DATETIME` | No | — | — | Booking time |
| Outcome | `ENUM('Pass','Fail','Waitlist')` | Yes | — | — | Pass, Fail or Waitlist; NULL until recorded. Waitlist may become Pass/Fail in the same record. |
| RecordedAt | `DATETIME` | Yes | — | — | Result recording time |

**Table constraints**

- `CONSTRAINT uq_interview_ApplicationID UNIQUE (ApplicationID)`
- `CONSTRAINT fk_interview_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`
- `CONSTRAINT fk_interview_RecordedBy FOREIGN KEY (RecordedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT ck_interview_1 CHECK (ScheduledFor > ScheduledAt)`
- `CONSTRAINT ck_interview_2 CHECK ((Outcome IS NULL) = (RecordedAt IS NULL))`
- `CONSTRAINT ck_interview_3 CHECK ((Outcome IS NULL) = (RecordedBy IS NULL))`
- `CONSTRAINT ck_interview_4 CHECK (RecordedAt IS NULL OR RecordedAt >= ScheduledFor)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## admission_offer

Offer for one chosen preference, with response and discount tracking.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| OfferID | `INT` | No | — | PK, AUTO | Offer |
| ApplicationID | `INT` | No | — | UQ, FK → application.ApplicationID, FK → application_preference.ApplicationID (composite) | Application |
| PreferenceID | `INT` | No | — | UQ, FK → application_preference.PreferenceID (composite) | Preference |
| ApprovedBy | `INT` | No | — | FK → administrator.UserID | Approving admin |
| IssuedBy | `INT` | Yes | — | FK → administrator.UserID | Administrator who issued the offer, if issued |
| RespondedBy | `INT` | Yes | — | FK → applicant.UserID | User ID of the responding applicant |
| DiscountAppliedBy | `INT` | Yes | — | FK → administrator.UserID | Admin who applied the discount |
| ApprovedDiscountPercent | `DECIMAL(5,2)` | No | 35 | — | Approved discount percentage, 35–100; default provisional fallback 35 |
| ApprovedAt | `DATETIME` | No | — | — | Approval time |
| IssuedAt | `DATETIME` | Yes | — | — | Issue time |
| ResponseDeadline | `DATETIME` | Yes | — | — | Exactly 14 days after IssuedAt; NULL for Approved offer |
| OfferStatus | `ENUM('Approved','Issued','Accepted','Declined','Expired')` | No | 'Approved' | — | Offer state |
| RespondedAt | `DATETIME` | Yes | — | — | Explicit response time in [IssuedAt, ResponseDeadline); absent for automatic expiry |
| ExpiredAt | `DATETIME` | Yes | — | — | Automatic expiry event at or after ResponseDeadline |
| DiscountAppliedAt | `DATETIME` | Yes | — | — | Discount application time |

**Table constraints**

- `CONSTRAINT uq_admission_offer_ApplicationID UNIQUE (ApplicationID)`
- `CONSTRAINT fk_admission_offer_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES application (ApplicationID)`
- `CONSTRAINT uq_admission_offer_PreferenceID UNIQUE (PreferenceID)`
- `CONSTRAINT fk_admission_offer_ApprovedBy FOREIGN KEY (ApprovedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT fk_admission_offer_IssuedBy FOREIGN KEY (IssuedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT fk_admission_offer_RespondedBy FOREIGN KEY (RespondedBy) REFERENCES applicant (UserID)`
- `CONSTRAINT fk_admission_offer_DiscountAppliedBy FOREIGN KEY (DiscountAppliedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT fkc_admission_offer_1 FOREIGN KEY (PreferenceID, ApplicationID) REFERENCES application_preference (PreferenceID, ApplicationID)`
- `CONSTRAINT ck_admission_offer_1 CHECK (ApprovedDiscountPercent BETWEEN 35 AND 100)`
- `CONSTRAINT ck_admission_offer_2 CHECK ((OfferStatus = 'Approved') = (IssuedAt IS NULL))`
- `CONSTRAINT ck_admission_offer_3 CHECK ((IssuedAt IS NULL) = (IssuedBy IS NULL))`
- `CONSTRAINT ck_admission_offer_4 CHECK ((IssuedAt IS NULL) = (ResponseDeadline IS NULL))`
- `CONSTRAINT ck_admission_offer_5 CHECK (IssuedAt IS NULL OR (IssuedAt >= ApprovedAt AND ResponseDeadline = DATE_ADD(IssuedAt, INTERVAL 14 DAY)))`
- `CONSTRAINT ck_admission_offer_6 CHECK ((OfferStatus IN ('Accepted','Declined')) = (RespondedAt IS NOT NULL))`
- `CONSTRAINT ck_admission_offer_7 CHECK ((RespondedAt IS NULL) = (RespondedBy IS NULL))`
- `CONSTRAINT ck_admission_offer_8 CHECK ((OfferStatus = 'Expired') = (ExpiredAt IS NOT NULL))`
- `CONSTRAINT ck_admission_offer_9 CHECK ((DiscountAppliedAt IS NULL) = (DiscountAppliedBy IS NULL))`
- `CONSTRAINT ck_admission_offer_10 CHECK (DiscountAppliedAt IS NULL OR OfferStatus = 'Accepted')`
- `CONSTRAINT ck_admission_offer_11 CHECK (RespondedAt IS NULL OR (RespondedAt >= IssuedAt AND RespondedAt < ResponseDeadline))`
- `CONSTRAINT ck_admission_offer_12 CHECK (ExpiredAt IS NULL OR ExpiredAt >= ResponseDeadline)`
- `CONSTRAINT ck_admission_offer_13 CHECK (DiscountAppliedAt IS NULL OR DiscountAppliedAt >= RespondedAt)`
- `CONSTRAINT ck_admission_offer_14 CHECK (IssuedBy IS NULL OR IssuedBy = ApprovedBy)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## scholarship

Scholarship (tuition discount) scheme.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ScholarshipID | `INT` | No | — | PK, AUTO | Scholarship |
| ScholarshipName | `VARCHAR(150)` | No | — | UQ | Scholarship name |
| Category | `ENUM('MeritBased','SpecialEncouragement')` | No | — | — | Merit-based or special encouragement scholarship; excludes the default 35% subsidy |
| RuleCode | `ENUM('PresidentsExcellence','ProvostsMerit','DeansDistinction','DisciplinesHonor','SpecialAcademic','WomenInTech','VinschoolVinUni','VingroupFamily')` | No | — | — | Stable eligibility rule independent of display name; BR13/BR19 rates and categories are enforced by CHECK |
| DiscountPercent | `DECIMAL(5,2)` | No | — | — | Standard tuition discount (%) |
| EligibilityScope | `ENUM('AllMajors','SelectedMajors')` | No | 'AllMajors' | — | All or selected majors |
| EligibilityCriteria | `TEXT` | No | — | — | Criteria in text |
| CapacityMode | `ENUM('Unlimited','Limited')` | No | 'Unlimited' | — | Unlimited or limited; Limited requires a matching allocation before issuance |
| Status | `ENUM('Draft','Active','Inactive')` | No | 'Draft' | — | Lifecycle state |

**Table constraints**

- `CONSTRAINT uq_scholarship_ScholarshipName UNIQUE (ScholarshipName)`
- `CONSTRAINT ck_scholarship_1 CHECK (DiscountPercent > 0 AND DiscountPercent <= 100)`
- `CONSTRAINT ck_scholarship_rule CHECK ((RuleCode IN ('PresidentsExcellence','ProvostsMerit') AND Category='MeritBased' AND DiscountPercent=100) OR (RuleCode='DeansDistinction' AND Category='MeritBased' AND DiscountPercent IN (80,90)) OR (RuleCode='DisciplinesHonor' AND Category='MeritBased' AND DiscountPercent IN (50,60,70)) OR (RuleCode IN ('SpecialAcademic','WomenInTech') AND Category='SpecialEncouragement' AND DiscountPercent=5 AND EligibilityScope='SelectedMajors') OR (RuleCode='VinschoolVinUni' AND Category='SpecialEncouragement' AND DiscountPercent=5) OR (RuleCode='VingroupFamily' AND Category='SpecialEncouragement'))`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## scholarship_major

Eligible majors when scope is SelectedMajors.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ScholarshipID | `INT` | No | — | PK (composite), FK → scholarship.ScholarshipID | Scholarship |
| MajorID | `INT` | No | — | PK (composite), FK → major.MajorID | Major |

**Table constraints**

- `PRIMARY KEY (ScholarshipID, MajorID)`
- `CONSTRAINT fk_scholarship_major_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES scholarship (ScholarshipID) ON DELETE CASCADE`
- `CONSTRAINT fk_scholarship_major_MajorID FOREIGN KEY (MajorID) REFERENCES major (MajorID)`

## scholarship_slot

Capacity per college, scholarship and period.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| SlotAllocationID | `INT` | No | — | PK, AUTO | Slot allocation |
| CollegeID | `INT` | No | — | FK → college.CollegeID, UQ (uk_scholarship_slot_1) | College |
| ScholarshipID | `INT` | No | — | FK → scholarship.ScholarshipID, UQ (uk_scholarship_slot_1) | Scholarship |
| AdmissionPeriodID | `INT` | No | — | FK → admission_period.AdmissionPeriodID, UQ (uk_scholarship_slot_1) | Admission period |
| MaxSlots | `INT` | No | — | — | Maximum places for this allocation, including zero |

**Table constraints**

- `CONSTRAINT fk_scholarship_slot_CollegeID FOREIGN KEY (CollegeID) REFERENCES college (CollegeID)`
- `CONSTRAINT fk_scholarship_slot_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES scholarship (ScholarshipID)`
- `CONSTRAINT fk_scholarship_slot_AdmissionPeriodID FOREIGN KEY (AdmissionPeriodID) REFERENCES admission_period (AdmissionPeriodID)`
- `CONSTRAINT uk_scholarship_slot_1 UNIQUE (CollegeID, ScholarshipID, AdmissionPeriodID)`
- `CONSTRAINT ck_scholarship_slot_1 CHECK (MaxSlots >= 0)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## scholarship_award

Scholarships included in an offer.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ScholarshipAwardID | `INT` | No | — | PK, AUTO | Scholarship award |
| OfferID | `INT` | No | — | FK → admission_offer.OfferID, UQ (uk_scholarship_award_1) | Offer |
| ScholarshipID | `INT` | No | — | FK → scholarship.ScholarshipID, UQ (uk_scholarship_award_1) | Scholarship |
| ApprovedDiscountPercent | `DECIMAL(5,2)` | No | — | — | Approved discount (%) |

**Table constraints**

- `CONSTRAINT fk_scholarship_award_OfferID FOREIGN KEY (OfferID) REFERENCES admission_offer (OfferID)`
- `CONSTRAINT fk_scholarship_award_ScholarshipID FOREIGN KEY (ScholarshipID) REFERENCES scholarship (ScholarshipID)`
- `CONSTRAINT uk_scholarship_award_1 UNIQUE (OfferID, ScholarshipID)`
- `CONSTRAINT ck_scholarship_award_1 CHECK (ApprovedDiscountPercent > 0 AND ApprovedDiscountPercent <= 100)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## award_slot

Links a limited award to the allocation used to calculate reserved and consumed places.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ScholarshipAwardID | `INT` | No | — | PK, FK → scholarship_award.ScholarshipAwardID | Scholarship award |
| SlotAllocationID | `INT` | No | — | FK → scholarship_slot.SlotAllocationID | Slot allocation |

**Table constraints**

- `CONSTRAINT fk_award_slot_ScholarshipAwardID FOREIGN KEY (ScholarshipAwardID) REFERENCES scholarship_award (ScholarshipAwardID)`
- `CONSTRAINT fk_award_slot_SlotAllocationID FOREIGN KEY (SlotAllocationID) REFERENCES scholarship_slot (SlotAllocationID)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## supporting_document

Uploaded file metadata and verification.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| DocumentID | `INT` | No | — | PK, AUTO | Document |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID | Application |
| DocumentType | `ENUM('Transcript','Certificate','TestScore','ActivityProof','IdentityDocument','CV','Other')` | No | — | — | Evidence kind; one CV and one IdentityDocument required when submitted |
| OtherTypeName | `VARCHAR(80)` | Yes | — | — | Type entered by the applicant; required only when DocumentType is Other |
| FileReference | `VARCHAR(255)` | No | — | UQ | Path or key of the stored file |
| UploadedAt | `DATETIME` | No | CURRENT_TIMESTAMP | — | Upload time |
| VerifiedBy | `INT` | Yes | — | FK → administrator.UserID | Admin who verified or rejected |
| VerificationStatus | `ENUM('Pending','Verified','Rejected')` | No | 'Pending' | — | Verification state |
| VerifiedAt | `DATETIME` | Yes | — | — | Verification time |
| RejectionReason | `VARCHAR(500)` | Yes | — | — | Required when rejected |

**Table constraints**

- `CONSTRAINT fk_supporting_document_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT uq_supporting_document_FileReference UNIQUE (FileReference)`
- `CONSTRAINT fk_supporting_document_VerifiedBy FOREIGN KEY (VerifiedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT ck_supporting_document_1 CHECK ((VerificationStatus = 'Pending') = (VerifiedAt IS NULL))`
- `CONSTRAINT ck_supporting_document_2 CHECK ((VerificationStatus = 'Pending') = (VerifiedBy IS NULL))`
- `CONSTRAINT ck_supporting_document_3 CHECK ((VerificationStatus = 'Rejected') = (RejectionReason IS NOT NULL))`
- `CONSTRAINT ck_supporting_document_4 CHECK ((DocumentType = 'Other') = (OtherTypeName IS NOT NULL))`
- `CONSTRAINT ck_supporting_document_5 CHECK (TRIM(OtherTypeName) <> '')`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## applicant_reference

Optional referees/recommenders. Zero references is permitted; all provided references must be verified before Form Passed.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ReferenceID | `INT` | No | — | PK, AUTO | Reference |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID | Application |
| FullName | `VARCHAR(120)` | No | — | — | Optional referee/recommender name; no row required for an applicant without references |
| Organization | `VARCHAR(150)` | No | — | — | Organisation |
| Position | `VARCHAR(100)` | Yes | — | — | Referee position |
| Relationship | `VARCHAR(60)` | No | — | — | Referee relationship |
| Email | `VARCHAR(255)` | No | — | — | E-mail address |
| PhoneNumber | `VARCHAR(20)` | Yes | — | — | Phone number |
| VerifiedBy | `INT` | Yes | — | FK → administrator.UserID | Admin who verified or rejected |
| VerificationStatus | `ENUM('Pending','Verified','Rejected')` | No | 'Pending' | — | Verification state |
| VerifiedAt | `DATETIME` | Yes | — | — | Verification time |
| RejectionReason | `VARCHAR(500)` | Yes | — | — | Required when rejected |

**Table constraints**

- `CONSTRAINT fk_applicant_reference_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT fk_applicant_reference_VerifiedBy FOREIGN KEY (VerifiedBy) REFERENCES administrator (UserID)`
- `CONSTRAINT ck_applicant_reference_1 CHECK ((VerificationStatus = 'Pending') = (VerifiedAt IS NULL))`
- `CONSTRAINT ck_applicant_reference_2 CHECK ((VerificationStatus = 'Pending') = (VerifiedBy IS NULL))`
- `CONSTRAINT ck_applicant_reference_3 CHECK ((VerificationStatus = 'Rejected') = (RejectionReason IS NOT NULL))`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## academic_record

GPA per grade and semester.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AcademicRecordID | `INT` | No | — | PK, AUTO | Academic record |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID, UQ (uk_academic_record_1) | Application |
| HighSchoolID | `INT` | No | — | FK → high_school.HighSchoolID | High school |
| GradeLevel | `TINYINT` | No | — | UQ (uk_academic_record_1) | Grade 9–12 |
| Semester | `TINYINT` | No | — | UQ (uk_academic_record_1) | Semester 1 or 2 |
| GPA | `DECIMAL(4,2)` | No | — | — | Grade point average |
| GPAScale | `DECIMAL(4,2)` | No | 10 | — | Maximum of the GPA scale |

**Table constraints**

- `CONSTRAINT fk_academic_record_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT fk_academic_record_HighSchoolID FOREIGN KEY (HighSchoolID) REFERENCES high_school (HighSchoolID)`
- `CONSTRAINT uk_academic_record_1 UNIQUE (ApplicationID, GradeLevel, Semester)`
- `CONSTRAINT ck_academic_record_1 CHECK (GradeLevel BETWEEN 9 AND 12)`
- `CONSTRAINT ck_academic_record_2 CHECK (Semester IN (1,2))`
- `CONSTRAINT ck_academic_record_3 CHECK (GPAScale > 0 AND GPA BETWEEN 0 AND GPAScale)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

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

**Table constraints**

- `CONSTRAINT fk_extracurricular_activity_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT ck_extracurricular_activity_1 CHECK (EndDate IS NULL OR EndDate >= StartDate)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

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

**Table constraints**

- `CONSTRAINT fk_award_and_honor_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## standardized_test_result

IELTS, TOEFL, SAT, ACT and other test results.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| TestResultID | `INT` | No | — | PK, AUTO | Test result |
| ApplicationID | `INT` | No | — | FK → profile_version.ApplicationID | Application |
| TestName | `VARCHAR(80)` | No | — | — | IELTS, TOEFL, SAT, ACT or the name of another test |
| ScoreOrLevel | `VARCHAR(20)` | No | — | — | Score or level as text |
| ScoreScale | `DECIMAL(7,2)` | Yes | — | — | Highest score of the test, if given; greater than 0 |
| ObtainedDate | `DATE` | No | — | — | Date obtained |
| ExpirationDate | `DATE` | Yes | — | — | Expiry date, if any; cannot precede ObtainedDate |

**Table constraints**

- `CONSTRAINT fk_standardized_test_result_ApplicationID FOREIGN KEY (ApplicationID) REFERENCES profile_version (ApplicationID)`
- `CONSTRAINT ck_standardized_test_result_1 CHECK (ExpirationDate IS NULL OR ExpirationDate >= ObtainedDate)`
- `CONSTRAINT ck_standardized_test_result_2 CHECK (TRIM(TestName) <> '')`
- `CONSTRAINT ck_standardized_test_result_3 CHECK (ScoreScale IS NULL OR ScoreScale > 0)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## academic_document

Links academic records to documents.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AcademicRecordID | `INT` | No | — | PK (composite), FK → academic_record.AcademicRecordID | Academic record |
| DocumentID | `INT` | No | — | PK (composite), FK → supporting_document.DocumentID | Document |

**Table constraints**

- `PRIMARY KEY (AcademicRecordID, DocumentID)`
- `CONSTRAINT fk_academic_document_AcademicRecordID FOREIGN KEY (AcademicRecordID) REFERENCES academic_record (AcademicRecordID) ON DELETE CASCADE`
- `CONSTRAINT fk_academic_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES supporting_document (DocumentID)`

## activity_document

Links activities to documents.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ActivityID | `INT` | No | — | PK (composite), FK → extracurricular_activity.ActivityID | Activity |
| DocumentID | `INT` | No | — | PK (composite), FK → supporting_document.DocumentID | Document |

**Table constraints**

- `PRIMARY KEY (ActivityID, DocumentID)`
- `CONSTRAINT fk_activity_document_ActivityID FOREIGN KEY (ActivityID) REFERENCES extracurricular_activity (ActivityID) ON DELETE CASCADE`
- `CONSTRAINT fk_activity_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES supporting_document (DocumentID)`

## award_document

Links awards to documents.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| AwardID | `INT` | No | — | PK (composite), FK → award_and_honor.AwardID | Award or honour |
| DocumentID | `INT` | No | — | PK (composite), FK → supporting_document.DocumentID | Document |

**Table constraints**

- `PRIMARY KEY (AwardID, DocumentID)`
- `CONSTRAINT fk_award_document_AwardID FOREIGN KEY (AwardID) REFERENCES award_and_honor (AwardID) ON DELETE CASCADE`
- `CONSTRAINT fk_award_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES supporting_document (DocumentID)`

## test_result_document

Links test results to documents.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| TestResultID | `INT` | No | — | PK (composite), FK → standardized_test_result.TestResultID | Test result |
| DocumentID | `INT` | No | — | PK (composite), FK → supporting_document.DocumentID | Document |

**Table constraints**

- `PRIMARY KEY (TestResultID, DocumentID)`
- `CONSTRAINT fk_test_result_document_TestResultID FOREIGN KEY (TestResultID) REFERENCES standardized_test_result (TestResultID) ON DELETE CASCADE`
- `CONSTRAINT fk_test_result_document_DocumentID FOREIGN KEY (DocumentID) REFERENCES supporting_document (DocumentID)`

## password_reset_token

Single-use 15-minute password-reset request; only token hashes at rest.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| ResetTokenID | `BIGINT` | No | — | PK, AUTO | Reset request |
| UserID | `INT` | No | — | FK → user.UserID | Registered account |
| TokenHash | `BINARY(32)` | No | — | UQ | SHA-256 digest of a high-entropy random token |
| CreatedAt | `DATETIME` | No | CURRENT_TIMESTAMP | — | Issue time |
| ExpiresAt | `DATETIME` | No | — | — | Exactly 15 minutes after issue |
| UsedAt | `DATETIME` | Yes | — | — | Redemption time in [CreatedAt, ExpiresAt) |

**Table constraints**

- `CONSTRAINT uq_reset_digest UNIQUE (TokenHash)`
- `CONSTRAINT fk_reset_user FOREIGN KEY (UserID) REFERENCES user (UserID)`
- `CONSTRAINT ck_reset_ttl CHECK (ExpiresAt = DATE_ADD(CreatedAt, INTERVAL 15 MINUTE))`
- `CONSTRAINT ck_reset_use CHECK (UsedAt IS NULL OR (UsedAt >= CreatedAt AND UsedAt < ExpiresAt))`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.

## security_event_log

Append-only security audit, including anonymous failed attempts.

| Column | Type | Nullable | Default | Key | Description |
|---|---|---|---|---|---|
| EventID | `BIGINT` | No | — | PK, AUTO | Event identifier |
| UserID | `INT` | Yes | — | FK → user.UserID | Known account, otherwise NULL |
| EventType | `VARCHAR(50)` | No | — | — | Nonblank event code |
| EventResult | `ENUM('Success','Failure')` | No | — | — | Outcome |
| TargetResource | `VARCHAR(255)` | Yes | — | — | Resource type and ID only |
| IPAddress | `VARCHAR(45)` | Yes | — | — | IPv4 or IPv6 when available |
| CreatedAt | `DATETIME` | No | CURRENT_TIMESTAMP | — | Event time |

**Table constraints**

- `CONSTRAINT fk_event_user FOREIGN KEY (UserID) REFERENCES user (UserID)`
- `CONSTRAINT ck_event_type CHECK (CHAR_LENGTH(TRIM(EventType)) > 0)`

Inline primary key and AUTO_INCREMENT declarations appear in the column table above.
