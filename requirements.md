# ScholarLink — Requirements 

COMP3030 Databases and Database Systems | MySQL 8.0.18+ / InnoDB

**Baseline:** Latest update: 29 December 2026, Design Document business rules, and the latest supplied repository ZIP. This document defines required behavior; it does not certify that the existing application or SQL objects already implement every rule. The 33-table core schema preserves the existing project model.

## 1. System overview, objectives and scope

ScholarLink is a synthetic university admissions and scholarship management prototype. One annual application contains a versioned applicant profile, supporting evidence, optional referees, and up to three distinct ranked major preferences. An assigned administrator reviews the case, verifies evidence, records an interview outcome and may approve and issue one offer for one selected preference, with approved scholarship components and tuition discount. The applicant accepts or declines before the deadline; the system expires unanswered offers. The design preserves historical submitted evidence, protects access to identifiable data, and prevents duplicate offers and scholarship over-allocation.

In scope: Applicant and Administrator accounts; identity protection; annual intake; application review and interviews; scholarship catalogue, eligibility, limited capacity, offer lifecycle and discount recording; audit, current reporting, search/filtering, performance and security. Out of scope: multiple admission rounds, donors and funds, actual payment/billing, living-expense support, external document verification, public scholarship search, ML recommendations and historical as-of reporting. Synthetic data only.

### 1.1 Access and ownership

| Operation | Applicant | Administrator |
|---|---|---|
| Identity and draft profile | Own accounts and draft application; authorized identity input | Identifiable case data only when assigned; authorized restricted identity operations |
| Application | Own draft, submit, track, withdraw before issue | Assigned case review, verification, interview, rejection or controlled reassignment |
| Scholarship catalogue / limits | No management | Authorized catalogue and annual capacity administration |
| Offer and discount | Read own issued offer; accept/decline strictly before deadline | Assignee approves/issues after Pass, records applied discount after acceptance |
| Reporting | Own status and offer | Aggregate reporting; identifiable lists only for assigned cases |
| Audit | No direct access to audit tables | Authorized read-only case history/security events |
| Password reset | Own account through controlled flow | Own account through controlled flow |

Server-side permissions, not UI controls alone, enforce these boundaries. The role accounts are service accounts, not direct end-user MySQL credentials. A periodic expiry worker is a system operation, not a third end-user role.

## 2. Functional requirements

**FR01** — Account access — Applicant and Administrator. Applicants register with full name, email and password. Both roles sign in and out. Only an active administrator may create an Administrator account, with a unique email and employee ID and a password of at least 12 characters. Reject duplicate emails and inactive accounts. Enforce authenticated sessions, server-side authorization, ownership and assignment; revoke sessions after password changes, resets or account deactivation, and rate-limit failed login attempts (BR01, BR04, BR29–BR30).

**FR02** — Profile management — Applicant. Enter a national ID card, passport or equivalent IdentificationID as plaintext in an authenticated form; store it only as the encrypted applicant-level identity bundle with a unique keyed lookup digest (BR02, NFR02). Create, read, edit and remove draft personal details, preferred name, gender, contact data, both structured addresses, ethnicity/religion, guardians, school results, activities, honors, tests (IELTS, TOEFL, SAT or ACT) and optional referees. Include a CV, identity document, supporting evidence and optional essay of at most 400 words. Copy prior details into a new intake without changing previously submitted profile versions. Each submitted application has exactly one CV and one IdentityDocument (BR02–BR06, BR10).

**FR03** — Intake management — Administrator. Maintain colleges, majors, the single annual admission period and the majors offered each year. For AcademicYear YYYY–YYYY+1 the submission window runs from October 15 of YYYY−1 through August 15 of YYYY, inclusive. New applications join the intake whose window contains the current date. Applicants may select only available majors. Review, interviews and offers may continue after closing. No admission rounds (BR07–BR09).

**FR04** — Scholarship catalogue — Administrator. Create, edit, activate and deactivate scholarship configurations while retaining historical records. Specify the rate, category, major scope, eligibility criteria and capacity mode. Preserve existing award terms when a rate changes (BR13–BR15).

**FR05** — Administrative search — Administrator. Find assigned cases by applicant name or ID. Filter by year, college, major, status, scholarship or approved discount. Sort by submission date or rate. Apply assignment checks before returning individual results (BR04, BR28).

**FR06** — Submission and tracking — Applicant. Save a draft, rank one to three distinct available majors consecutively at submission and submit once per annual intake, only within the BR08 window (October 15 of the preceding year–August 15, inclusive) while the period is Open. Show missing mandatory details/evidence or invalid ranks. Display own status and permit withdrawal of an active application before offer issue. Rejected and Withdrawn cases do not permit a new application for that intake (BR08–BR12).

**FR07** — Slot management — Administrator. Set each limited allocation and display reserved, consumed and available places. Reject a reduction below existing commitments and prevent concurrent issues from taking the same last slot (BR21–BR24).

**FR08** — Review and offer — Assigned administrator and applicant. Verify form evidence, including every provided reference, before scheduling the single interview. Record Pass, Fail or Waitlist; update Waitlist to a final outcome in the same record. Reject a case during review/interview if necessary, but not while an approved offer exists. The approver may cancel an approval that has not been issued, then approve other terms or reject. Permit a controlled administrator reassignment on an active submitted case only before a final Pass or Fail outcome. The administrator who records Pass must approve and issue the offer. Select one ranked preference, assess eligibility, approve scholarship components and the discount, then issue exactly one offer. Automatically set ResponseDeadline to IssuedAt + 14 days; applicants accept/decline strictly before that deadline. A periodic controlled procedure expires unanswered offers at/after deadline and releases reservations. The assigned administrator records application of an accepted discount once; no payment integration (BR11–BR25).

**FR09** — Analytics — Administrator. Display application progression and status distribution, first-choice rankings, admission offer outcomes and acceptance rates, scholarship slot utilization, and approved discount distributions by intake, college, major or scholarship tier. Filter current reporting by day, month and academic year and other applicable dimensions; use SubmittedAt for submission cohorts and IssuedAt for offer cohorts. Use SQL GROUP BY and window functions for trends or rankings. Historical as-of reconstruction is out of scope (BR28).

**FR10** — Verification — Assigned administrator. Inspect linked documents and optional references after submission. Record Pending, Verified or Rejected, decision actor and time; explain rejections. Form Passed requires every supplied document (including mandatory evidence) and every supplied reference to be Verified; a case with no references is eligible. Do not store Form Passed as an application status (BR05–BR06).

**FR11** — Audit trail — Assigned administrator. Read the chronological history of assigned cases. Record actual status changes automatically and retain separate offer events. Prevent users from editing or deleting audit entries (BR26–BR27). Security-event auditing is separately append-only; authorized staff can access security events only as needed, while applicants cannot access the audit logs (BR30, NFR10).

**FR12** — Record management — Applicant and Administrator. Allow owners to remove unused draft items. Administrators maintain authorized catalogue records and search, filter or sort management lists. Reject deletion of protected dependencies and retain submitted and closed records. No administrative editing of applicant-supplied submitted details (BR04, BR27–BR28).

**FR13** — Account recovery — Applicant and Administrator. Request a password reset by email. Return the same message whether or not the email exists. Send a single-use link that expires after 15 minutes. After a successful reset, invalidate all sessions and any other outstanding links, then require a new sign-in (BR29).

Security audit previously labelled FR14 in the repository is covered by FR11, NFR10 and BR30; the Design Document's FR01–FR13 numbering is retained.

## 3. Non-functional requirements

**NFR01** — Authentication. Use Argon2id with per-password salts. Check authenticated sessions, role, ownership and assignment on the server. Deny access to inactive accounts and unauthorized private records. Support manual logout, 30-minute idle timeout, revocation of sessions on password change/reset or account deactivation, and rate limiting of failed attempts by account and request origin. A backend session store/rate limiter may implement these controls; no new core relational table is required.

**NFR02** — Database privileges and identity protection. Separate deployment, applicant, administrator and aggregate reporting privileges using least privilege. Authorize identity encryption/decryption and avoid blanket access to APPLICANT identity fields. Keep IdentificationID only in APPLICANT as randomized AES-256-CBC ciphertext with fresh 16-byte IV, HMAC-SHA256 integrity tag over 8-byte big-endian UserID || IV || ciphertext, and a separate deterministic HMAC-SHA256 lookup digest with UNIQUE constraint. Canonicalize the identity input consistently (trim surrounding whitespace and uppercase; encode UTF-8, 1–64 bytes) and use separate private encryption, integrity and lookup keys. The bundle is all NULL or all present; multiple NULLs are permitted for accounts without a supplied identity. Never store plaintext identification numbers, use a raw unsalted hash for duplicate lookup or use ciphertext uniqueness. Verify integrity before decrypting; keep keys outside the repository, SQL logs and application logs. Demonstrate authorized operations and denied access, including MySQL AES_ENCRYPT/AES_DECRYPT on synthetic values.

**NFR03** — Query safety. Bind all user values, including search terms and procedure inputs, as parameters. Accept only approved sort fields and directions. Input containing SQL syntax must be treated as data.

**NFR04** — Integrity. Require valid keys, mandatory values, permitted domains and the dependencies in the normalization analysis. Reject duplicate business keys and orphaned records. Check allowed status domains, annual window dates, the 14-day response deadline, nonnegative capacities, and the identity digest uniqueness. Cross-table and role-dependent rules require transactional workflow enforcement; the DDL is not sufficient.

**NFR05** — Reliability. An interrupted issue or response must leave no partial award or reservation. At most one of two concurrent requests may obtain the final available place. Periodically invoke the expiry procedure using an authorized worker or scheduler. Recheck eligibility, status, capacity and time within transactional operations; repeat invocations must be safe.

**NFR06** — Performance. Assess indexes for assigned-case searches, pending deadlines and frequent joins against representative synthetic data. Compare execution plans or timings for the same queries before and after tuning.

**NFR07** — Privacy. Use synthetic records and files exclusively. Exclude unnecessary personal identifiers from aggregate reports. Do not expose credentials or file contents in public artifacts.

**NFR08** — Usability. Each role must see permitted actions, readable statuses and clear validation messages. The administrator must be able to identify which criterion or missing document prevents approval.

**NFR09** — Reproducibility. A clean setup must reproduce the documented scenarios using versioned schema definitions, deterministic synthetic data and configuration instructions without production secrets. The fixture uses externally supplied development identity keys (same keys as the runtime for that isolated database) and fresh cryptographic IVs, so logical data is reproducible, not ciphertext bytes. Never copy a production secret into a fixture.

**NFR10** — Auditability. For every actual status transition and the current human decisions recorded by the workflow, an authorized reviewer must recover the event actor and time. The current interview outcome and assignee are retained; separate history of superseded Waitlist outcomes and reassignment events is deliberately out of scope (33-table design). Automatic expiry is distinct from a human response. Append security event outcomes for sign-in, sign-out, failures, password changes and resets, session termination, account status changes and denied access. Do not allow runtime users to edit/delete history or security events; never log secrets, tokens or identity plaintext.

## 4. Business rules

### 4.1 Identity and evidence

**BR01** — Identity. Each USER has a unique Email and exactly one Role. The account must have precisely one matching subtype, APPLICANT or ADMINISTRATOR. Public registration creates applicants only.

**BR02** — Profile versions and stable identity. One applicant identity persists across intakes. IdentificationID (national ID card, passport or equivalent) belongs to APPLICANT and not PROFILE_VERSION. Enter it as plaintext in the authenticated interface; never store plaintext. Store the all-or-none encrypted identity bundle in APPLICANT and enforce UNIQUE on its deterministic keyed lookup digest, not on ciphertext. One applicant can reuse the same identity across subsequent annual applications. After the first submission the identity is locked: a later draft may save only the same number. Every APPLICATION has exactly one PROFILE_VERSION shared by preferences. A later draft may copy prior values into new records. SubmittedName and SubmittedEmail preserve submission details. Each current/permanent address has separate Country, ProvinceOrCity, WardOrCommune and StreetAddress attributes.

**BR03** — Profile contents. At submission, require one primary guardian and permit one secondary guardian. Record VingroupOrganization when IsVingroupEmployee is true. Limit PersonalEssay to 400 words. Store each grade and semester result separately with its school and scale. Require GPAScale > 0 and 0 ≤ GPA ≤ GPAScale. An end or expiry date cannot precede the corresponding start or issue date. A referee is optional (BR05).

**BR04** — Ownership. Applicants access only their own cases and documents. Only the assigned administrator may inspect identifiable case details or act on a submitted application. Catalogue management and aggregate reporting are role permissions.

**BR05** — Evidence. Each listed activity needs at least one document at submission. Each document link must stay within one profile version; a file may support several entries. General identity files and CVs may stand alone. References are optional referees/recommenders, not supporting documents. Documents and any supplied references begin Pending. After submission the assigned administrator records Verified or Rejected with VerifiedBy and VerifiedAt. Rejection requires RejectionReason.

**BR06** — Submission lock. Freeze applicant-supplied fields, preferences, evidence links and file contents on submission; allow authorized review metadata changes. Form Passed requires all submitted documents and every supplied reference to be Verified; no reference is required when none is supplied. A later account edit must leave earlier submissions intact.

### 4.2 Admissions

**BR07** — Academic structure. Each major belongs to exactly one college. A major can appear in multiple intakes. Each intake–major pair occurs once.

**BR08** — Calendar. Each academic year has exactly one ADMISSION_PERIOD, no admission rounds, and one submission window. For AcademicYear YYYY–YYYY+1 the inclusive OpeningDate and ClosingDate are October 15 of YYYY−1 and August 15 of YYYY (2027–2028: 2026-10-15 to 2027-08-15). The period is Planned before OpeningDate, Open from OpeningDate through ClosingDate and Closed afterward, evaluated from the current Vietnam date. A stored Closed status closes an intake early; no stored status opens it outside its window. Submit only when the period is Open and DATE(SubmittedAt) falls within the inclusive bounds, using Vietnam local time. Review, interview scheduling, scholarship evaluation and offer issuance may continue after closing. Each application retains its own annual profile snapshot.

**BR09** — Preferences. Permit one application at most per applicant and period, including drafts. A draft may list zero to three majors. Submission requires one to three distinct available majors ranked consecutively from 1. Ranks 1 and 3 alone are invalid.

**BR10** — Submission. Check ownership, the window, protected account identification, name, email, phone, gender, mandatory details, document coverage and ranks before setting SubmittedAt and assigning an active administrator. Refresh SubmittedName and SubmittedEmail from USER before the submission lock. A rejected or withdrawn case still occupies the applicant’s annual application key. Each submitted application must contain exactly one CV and one IdentityDocument; use DocumentType in SUPPORTING_DOCUMENT, not separate entities. References are optional and are not required for submission.

**BR11** — Progression. Normal path: Draft → Submitted → UnderReview → Interview → Offered. Form Passed is a verification milestone; Interview Passed means INTERVIEW.Outcome = Pass. Permit at most one interview after all submitted documents and all supplied references have been verified. Outcome is Pass, Fail or Waitlist, nullable before recording; Waitlist may subsequently be updated to Pass or Fail in the same record. Only the assignee may reject during review/interview, and only while no approved offer exists. Before issue, the assignee who approved an offer may cancel that approval; the case stays in Interview with its recorded Pass and may be approved again or rejected. The applicant may withdraw an active case before issue. Rejected and Withdrawn are terminal. Issue changes APPLICATION.Status to Offered and ADMISSION_OFFER.OfferStatus to Issued.

**BR12** — Responsibility. A draft may have no assignee. Each submitted case has exactly one current administrator; an administrator may manage many cases. Controlled reassignment by the current active assignee requires an active submitted case and active new administrator, and is permitted only when no final interview outcome exists (no interview, Outcome NULL or Waitlist); prohibit after Pass or Fail. The administrator who records Pass must approve and issue the offer. An administrator who still has a Submitted, UnderReview or Interview case, or an accepted offer awaiting discount recording, cannot be suspended or deactivated until that work is finished or reassigned. Verification, interview recording, approval, issuance and discount recording preserve the authenticated actor and time.

### 4.3 Scholarship decisions

**BR13** — Catalogue. Each merit rate is a separate configuration. President’s Excellence and Provost’s Merit each cover 100% of tuition. Dean’s Distinction covers 80% or 90%. Discipline’s Honor covers 50%, 60% or 70%. The 35% fallback is a calculation rule outside the two scholarship categories.

**BR14** — Availability. A configuration has a positive DiscountPercent up to 100, a Category, stable RuleCode identifying its BR13/BR19 eligibility rule, EligibilityScope, EligibilityCriteria, CapacityMode and Status. Only Active configurations qualify for new awards. Draft configurations have not been activated, and Inactive configurations are unavailable for new awards but retained for historical reference. Intake dates govern submission. Preserve issued terms when revising the catalogue. Do not invalidate the terms of an Approved offer on an active case by editing its configuration; create a separate configuration for new terms.

**BR15** — Scope and criteria. AllMajors needs no major links. SelectedMajors requires at least one distinct SCHOLARSHIP_MAJOR link and a match to the admitted major. Apply the additional verified criteria below. Eligibility alone confers no award.

**BR16** — Evaluation order. After Interview Passed, assess merit first for the selected preference, then assess special encouragement eligibility. Use the default base only if no merit component is approved.

**BR17** — Decision authority. The assigned administrator evaluates verified academic results, achievements and the interview outcome, reviews recommendations and confirms eligible components. Applicants cannot choose their own awards.

**BR18** — Stacking. An offer permits at most one merit component and multiple distinct special encouragement components (at most one per eligibility RuleCode, even if several catalogue configurations exist). The merit rate includes the subsidy. Add approved encouragement percentage points to the base and cap the total at 100%.

**BR19** — Approval. Before issue, record ApprovedBy, ApprovedAt and the approved component rates. The offer total must agree with BR18 and lie between 35% and 100%. An 80% merit award plus two five-point supplements yields 90%. A 90% base plus 15 points yields 100%. Cancelling an unissued approval (BR11) removes its components and records a security event.

| Encouragement award | Verified eligibility and additional rate |
|---|---|
| Special Academic | Admission to configured designated major; +5 percentage points |
| Women in Tech | Female applicant in eligible science or technology major; +5 percentage points |
| Vinschool–VinUni | Verified Vinschool graduation manually confirmed by the assigned administrator from verified evidence; a Grade 12 record is not mandatory; +5 percentage points |
| Vingroup Family | Verified child of qualifying employee or executive; configured rate (5 points in the illustrative seed) |

### 4.4 Offers and capacity

**BR20** — Offer uniqueness. Issue at most one offer per application even after decline or expiry. Select exactly one ranked preference of that application, considering rank; its major determines the college. Record IssuedBy and IssuedAt; set ResponseDeadline = DATE_ADD(IssuedAt, INTERVAL 14 DAY) automatically. Approved offers are unissued; issue actor/time and response deadline are NULL until issuance.

**BR21** — Annual allocation. Set a nonnegative integer MaxSlots per college, scholarship configuration and admission period. Establish a new allocation each year without carryover. Limited awards require a matching allocation. Unlimited awards and the 35% subsidy use no slot.

**BR22** — Reservation and response. Change Approved to Issued only if every required slot is available. Issued offers reserve places; Approved offers reserve none. Only the owner can accept or decline an Issued offer strictly before ResponseDeadline. An authorized periodic scheduler invokes the controlled expiry procedure to mark unanswered Issued offers Expired at or after the deadline. After the deadline no applicant response is accepted even before the next expiry run. Declined and Expired release reservations; retain historical award/allocation links.

**BR23** — Consumption. Acceptance converts each reservation into one consumed place. Duplicate responses cannot consume more slots. A capacity edit cannot reduce MaxSlots below reserved plus consumed places. A missing limited allocation blocks issue.

**BR24** — Atomicity. Authorized procedures must lock the application or offer and then affected allocations in increasing SlotAllocationID order within an InnoDB transaction. Recheck actor, state, deadline and capacity under lock. Commit all related changes together or roll back. Capacity edits must respect the same locking discipline.

**BR25** — Discount recording. Only the assignee may mark an Accepted offer’s approved discount as applied, once. Set DiscountAppliedBy and DiscountAppliedAt together. Do not deduct another slot or initiate a payment.

### 4.5 History and reporting

**BR26** — Audit events. On each actual application status transition, append OldStatus, NewStatus, ChangedBy and ChangedAt for that ApplicationID. Capture DecisionReason where applicable. Use the authenticated user’s identity. A non-status edit creates no transition. Record applicant responses with RespondedBy and RespondedAt, and automatic expiry with ExpiredAt.

**BR27** — Retention. Restrict deletion of referenced users, schools, colleges, majors, periods and scholarship configurations. Permit removal of unused draft data after checking dependencies. Retain all submitted cases, decisions, award links, allocations and history.

**BR28** — Reporting. Restrict identifiable lists to assigned cases; aggregate reports contain no unnecessary personal identifiers. Use SubmittedAt for submissions and IssuedAt for offer cohorts. Count distinct offers before joining components. Current acceptance rate for a filtered cohort = current Accepted offers divided by all issued offers in that cohort (including Issued, Declined and Expired); exclude Approved/unissued offers. Return NULL if the denominator is zero. Count current utilization separately by allocation. Filter cohorts by day, month and academic year; no historical as-of reconstruction.

**BR29** — Password reset. Issue a token only for an active account. Store only its hash; use a single-use link that expires 15 minutes after creation. Redeem strictly before ExpiresAt and set UsedAt atomically. Return a generic request response for known and unknown emails. After a successful reset/password change, revoke all sessions and invalidate any other outstanding links (for example remove unused tokens through the authorized workflow); require new sign-in.

**BR30** — Security events. Append an event for each sign-in, sign-out, failed attempt, password change/reset request and outcome, administrator account creation, approval cancellation, session termination, account status change and denied access. Users cannot alter or delete events; restricted writers append only. Restrict deletion of a USER referenced by tokens or events. Never log plaintext identities, passwords, keys, token secrets or sensitive files.


## 5. Standardized physical state terminology

| Attribute | Stored values |
|---|---|
| APPLICATION.Status | Draft, Submitted, UnderReview, Interview, Offered, Rejected, Withdrawn |
| INTERVIEW.Outcome | Pass, Fail, Waitlist; NULL before recording |
| ADMISSION_OFFER.OfferStatus | Approved, Issued, Accepted, Declined, Expired |
| SCHOLARSHIP.Status | Draft, Active, Inactive |
| SCHOLARSHIP.Category | MeritBased, SpecialEncouragement |
| SCHOLARSHIP.CapacityMode | Limited, Unlimited |
| ADMISSION_PERIOD.Status | Planned, Open, Closed (the state shown to users follows the BR08 dates) |
| Evidence VerificationStatus | Pending, Verified, Rejected |

**Discount:** base = approved merit rate if present, otherwise 35%. Add approved distinct encouragement percentage points, capped at 100%. The fallback is not an award or slot-consuming scholarship.

**Capacity:** reserved = linked awards on Issued offers; consumed = linked awards on Accepted offers; available = MaxSlots − reserved − consumed. Approved, Declined and Expired offers occupy no places. A missing Limited allocation blocks issuance. No carryover into the next annual period.

**Current reporting:** use current states for filtered date cohorts. No historical as-of reconstruction. A scheduled expiry worker must clear overdue Issued offers; late responses are prohibited even before the next worker run.

## 6. Core schema and implementation boundary

The 33 core tables comprise account subtypes, annual applications and profile versions, records and evidence bridges, academic structure, interviews and offers, scholarship configurations and allocations, status history, password_reset_token and security_event_log. APPLICANT now holds the encrypted identity bundle and unique keyed lookup digest; PROFILE_VERSION holds the eight structured address fields. A CV and IdentityDocument are supporting_document types. No admission_round table belongs to the core design.

The schema enforces keys, row domains, stable scholarship-rule codes, annual period dates, 14-day response deadline, actor-field nullability and row-level time consistency. Submission evidence counts, cross-table role and ownership checks, assignment and final-interview rules, transition audit, evidence freeze, eligibility and capacity locking, reset/session handling, encryption services and scheduled expiry also require correct procedures, triggers and backend behavior. Downstream SQL implements the controlled operations; the web adapter must bind session actor, use role-specific accounts, and handle sessions, external evidence, encryption keys, notifications, and scheduled expiry before integration.

## 7. Reproducible seed setup

Run 01_schema.sql and then 02_seed_data.sql against a new isolated MySQL 8 schema before triggers. The seed represents 29 December 2026 at 12:00 Vietnam time; the 2024–2025, 2025–2026 and 2026–2027 windows are closed and the 2027–2028 window is open. Review and offer response continue for closed intakes. All 1,439 seed submissions fall inside the BR08 window of their recorded intake. The fixture preserves original applications and admission decisions, re-times admissions events for the finalized policy, and adds synthetic evidence metadata needed for submission. There are no actual PDF uploads in this SQL fixture.

Supply three distinct raw 32-byte development keys to the same connection as private session variables @sl_identity_aes_key, @sl_identity_mac_key, and @sl_identity_lookup_key, bound by a protected loader. Use the same keys in the runtime configuration for this isolated database. Do not expose keys in command lines, repositories, logs or screenshots. Identity fixtures are deterministic synthetic identifiers encrypted with fresh IVs; ciphertext differs between runs. Import must stop on any error, including missing keys. Password hashes are existing inaccessible fixture values; provision demo login separately through the authorized local setup. Security event and token tables begin empty.

Install corrected downstream SQL in the documented order on an isolated MySQL instance before integrating the web adapter.
