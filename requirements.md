# ScholarLink — Task 1: Requirements Analysis & Scope Refinement

**COMP3030 — Databases and Database Systems | Group 3 | 21 December 2026**

This document establishes the proposed requirements and business rules for the revised ScholarLink design. It also records the group's proposed responses to the peer review. The decisions below are design commitments for team confirmation; they are not claims that the features have already been implemented or tested.

## 1. Updated Project Description

ScholarLink is a MySQL-based scholarship management and donor relationship management system designed for scholarship foundations. It consolidates scholarship programs, student profiles, applications, donors, donations, awards, disbursements, and donor interactions in a single web application.

Students can maintain their academic profiles, browse and filter scholarship opportunities, see explanations of their eligibility, submit applications, and track application statuses. Donors can view their own contributions and see how the scholarship programs they support use their funding through anonymized program-level statistics. Administrators can verify student academic information, manage scholarship programs and donor relationships, review applications, approve awards, record disbursements, and generate operational and financial reports.

ScholarLink emphasizes three complementary capabilities: transparent eligibility assessment, accountable use of donated funds, and reliable scholarship award allocation. MySQL transactions and locking mechanisms prevent concurrent approval operations from exceeding the available funding or the maximum number of recipients. Views, stored procedures, triggers, indexes, and SQL analytics support the system's business operations and reporting.

### 1.1 Objectives

- Improve the accessibility and transparency of scholarship opportunities for students.
- Provide administrators with a consistent process for managing donations, applications, and awards.
- Improve donor visibility into scholarship funding and program outcomes while protecting student privacy.
- Demonstrate practical database design, integrity constraints, transaction management, SQL programming, security, performance optimization, and web integration.

### 1.2 Scope and limitations

**In scope:** student, donor, and administrator accounts; academic profile verification; scholarship and eligibility management; applications; award approvals, cancellations before disbursement, and disbursement records; donor interactions and follow-up lists; funding and application reporting; anonymized donor impact dashboards.

**Out of scope:** online payment processing, bank integrations, official university transcript integrations, automated external notifications, machine-learning recommendations, multi-reviewer scoring and ranking, multi-currency accounting, and partial or installment disbursements.

The prototype represents one scholarship foundation. Each donation is allocated to exactly one scholarship program. All financial records use VND; only synthetic data will be used. The system records financial events but does not transfer funds. A simple web interface using Flask, MySQL Connector/Python, HTML, CSS, and JavaScript will demonstrate the database features.

## 2. Updated Functional Requirements (FR)

The original FR01–FR09 identifiers are retained for consistency with the proposal. FR10–FR14 are new or separately stated requirements.

| ID | Functional requirement | Actor(s) and expected behavior |
| --- | --- | --- |
| FR01 | Authentication and role-based access control | Students, donors, and administrators can log in and log out. The system authorizes each protected action using the authenticated user's role and permitted record ownership. |
| FR02 | Student profile management | Students create and edit their own academic and personal profiles, including university, major, and GPA. Academic edits affecting eligibility invalidate previous verification. Administrators can view and verify academic information. |
| FR03 | Donor and interaction management | Administrators manage donor profiles, donor types, organization details, communication history, notes, and follow-up dates. Donors can update permitted information in their own profiles. |
| FR04 | Scholarship management | Administrators create, edit, publish, close, and archive scholarships. Each program has eligibility requirements, application dates, a fixed award amount, and a maximum recipient count. A program can accept one, several, or all majors. |
| FR05 | Scholarship search, filtering, and eligibility explanations | Students browse available programs, search by name, filter by GPA, major, status, and deadline, and sort by relevant criteria. The system explains whether a student meets the academic and deadline requirements and identifies any unmet condition. |
**** fix/clarify lại nội dung này: each student may apply for one or to maximum 3 programs, the type of scholarship does not matter| FR06 | Application submission and tracking | Verified students who satisfy the published eligibility criteria may submit one application per scholarship program. Students can view the status of their own applications and withdraw applications before approval. |
| FR07 | Donation and funding management | Administrators record positive donations from identified donors for specific scholarships. The system calculates total donations, committed funding, disbursed funding, available funding, and remaining recipient capacity for each program. |
| FR08 | Application review, award approval, and disbursement | Administrators review applications, reject or approve them, record disbursements, and cancel approved but undisbursed awards. Award approval is transactional and must reject operations that would exceed funding or recipient limits. |
** có thể flexible nội dung report| FR09 | Analytics and reporting | Administrators view daily, monthly, and annual statistics on donations, applications, and disbursements. The system provides funding and recipient reports using SQL aggregation, date grouping, and window functions, with filtering by period and scholarship. |
** khá meaningless:| FR10 | Donor contribution and impact dashboard | Donors see only their own individual donation records and aggregate outcomes for programs they have funded: total program donations, approved/disbursed funding, available funding, and recipient count. Other donors' identities and recipients' personal information are not disclosed. |
| FR11 | Academic verification | Administrators mark a student's declared GPA and major as verified or unverified after reviewing the submitted academic information. Only verified academic data may be used for application submission. No external transcript service is required in the prototype. |
| FR12 | Application status audit trail | The system automatically records every application status change, including the application identifier, previous and new statuses, timestamp, and responsible actor where available. Administrators can inspect this history. |
| FR13 | Entity management, filtering, and sorting | Authorized users can perform permitted create, read, update, delete or archive actions through the web interface. Administrators also maintain the controlled major list and permitted account states. Management lists support search, filtering, and sorting, with deletion restricted by record dependencies and audit requirements. |
| FR14 | Operational follow-up and deadline lists | Administrators can view donor interactions requiring follow-up and scholarships whose application deadlines occur within the current week. These lists require no external notification service. |

### 2.1 Access and ownership matrix

| Operation | Student | Donor | Administrator |
| --- | --- | --- | --- |
| Academic profiles | Read/edit own profile | No access | Read and verify |
| Scholarships | Browse/filter published programs | View published and supported programs | Create/edit/publish/close/archive |
| Applications | Submit, read own, withdraw before approval | No access to individual applications | Review, reject, approve |
| Awards | Read own award status | Aggregate program statistics only | Approve, disburse, cancel before disbursement |
| Donations | No individual donation access | Read own donations | Record and view all donations |
| Donor contacts/interactions | No access | Read/edit own permitted profile fields; no staff-only notes | Manage donor profiles and interactions |
| Reports | Own application/award information | Own contributions and anonymized impact | Operational and financial reports |
| Audit logs | No direct access | No direct access | Read-only access |

Role and ownership checks are enforced on the server, not merely by hiding buttons in the user interface. Application users do not receive direct MySQL credentials.

## 3. Updated Non-Functional Requirements (NFR)

| ID | Category | Requirement and acceptance evidence |
| --- | --- | --- |
| NFR01 | Security and authentication | Store passwords using a secure salted password hash, never plaintext or reversible password encryption. Use authenticated sessions, server-side authorization, and ownership checks. Demonstrate that unauthorized actions are rejected. |
| NFR02 | Database-level access control and encryption | Configure separate least-privilege MySQL accounts or roles for administrative, student, donor and reporting operations as appropriate; keep schema deployment privileges separate from runtime privileges. Demonstrate permitted and denied operations using GRANT/REVOKE and SHOW GRANTS. Use MySQL AES_ENCRYPT/AES_DECRYPT for genuinely sensitive data (proposed: staff-only donor interaction notes), with a key stored outside source control, restricted decryption access, and no key exposure in logs or screenshots. |
| NFR03 | Input and query security | Use parameterized SQL/prepared statements throughout the backend, including login, search, filtering, CRUD and stored procedure calls. Validate input and use an allowlist for dynamic sort columns. Demonstrate that an SQL-injection test is handled as data. |
| NFR04 | Data integrity and normalization | Design the relational schema to at least 3NF, document functional dependencies and candidate keys, and enforce PKs, FKs, UNIQUE, NOT NULL, appropriate CHECK constraints and referential actions. Demonstrate rejection of invalid and duplicate records. |
| NFR05 | Transaction reliability and concurrency | Use InnoDB transactions with appropriate row locking for approval and any changes to funding commitments. Award creation and application status updates are atomic. Test sufficient funding, insufficient funding, maximum recipient count, duplicate approval, rollback and simultaneous approvals. |
| NFR06 | Performance | Create meaningful indexes and reporting views for frequent searches, joins and aggregations. Use a representative synthetic dataset and compare EXPLAIN output or execution timings before and after adding indexes, reporting actual results without assuming an improvement. |
| NFR07 | Privacy | Use synthetic data only, restrict access to student statements and academic details, and exclude personally identifying recipient information from donor reports. Avoid exposing passwords, encryption keys or real sensitive records in GitHub or screenshots. |
| NFR08 | Usability | Provide role-specific navigation, clear CRUD forms, eligibility explanations, validation messages, searchable management lists, and understandable reports. Demonstrate key student, donor and administrator workflows. |
| NFR09 | Maintainability and reproducibility | Organize schema, data generation, database objects, security configuration, queries and application code in GitHub. Provide setup instructions, required software versions, example environment configuration without secrets, deterministic seed instructions, and reproducible tests. |
| NFR10 | Auditability | Record application status changes automatically in an append-only history accessible to administrators. Preserve financial and application records needed for historical reporting and maintain traceable dates and responsible actors. |

## 4. Business Rules

The rules below define the system behavior and are intended to guide the ERD, DDL, stored procedures, backend validation and test cases. Rules involving multiple records or role verification require procedural or application logic in addition to declarative constraints.

### 4.1 Users and academic profiles

- **BR01 — User identity.** Every user has a unique email address and exactly one role: Student, Donor, or Administrator. Student and Donor profiles have a one-to-one relationship with their corresponding user accounts; administrators need no separate profile. Profile ownership follows the authenticated user ID.
- **BR02 — Academic information.** Each student belongs to exactly one major from a controlled Major list and provides a university and GPA on a 0.00–4.00 scale. The GPA must be within that range. The verified flag, verification timestamp and verifying administrator are recorded. Editing GPA or major resets verification and clears the previous verification metadata.
- **BR03 — Verification responsibility.** Administrators verify academic data; students cannot verify themselves. A student may browse scholarships without verification but cannot submit an application without verified academic data. The student's verified GPA and major at submission are captured as application-time snapshots so later changes do not rewrite historical eligibility.
- **BR04 — Donor identity.** A donor is classified as Individual or Organization. Organization donors must have an organization name. Private interaction notes are accessible only to authorized administrators.

### 4.2 Scholarship programs and eligibility

- **BR05 — Scholarship configuration.** Each scholarship has a unique identifier, name, minimum GPA between 0.00 and 4.00, positive award amount, positive maximum recipient count, opening date, and deadline. The deadline must not precede the opening date.
- **BR06 — Major eligibility.** A scholarship can accept multiple majors through ScholarshipMajors; an empty list means all majors are accepted. Each scholarship-major pair must be unique.
- **BR07 — Application availability.** Scholarship status is Draft, Open, Closed or Archived. A student may submit only when the scholarship is Open and the current local application date lies within the inclusive opening date–deadline interval. Draft scholarships are not visible to ordinary users. The administrator can review submitted applications after the deadline while the program is Closed. The deadline prevents new submissions even if an administrator has not yet changed the status to Closed. A program may be archived only once all submitted/under-review applications have been decided or withdrawn and no approved award is awaiting disbursement or cancellation.
- **BR08 — Eligibility assessment.** A student qualifies to submit only when their verified GPA is greater than or equal to the minimum GPA and their verified major is accepted by the program. The website displays academic eligibility and application availability separately with clear reasons when requirements are unmet. Eligibility does not guarantee an award.
- **BR09 — Changing programs.** Once a program is published, its award amount, GPA threshold and accepted-major criteria remain fixed for that application cycle. Administrators may close it or extend its deadline subject to valid dates. The recipient limit cannot be reduced below the number of active awards; any such change follows the scholarship-row locking convention. A materially different eligibility cycle should be represented by a new scholarship program.

### 4.3 Applications and reviews

- **BR10 — Application uniqueness.** Each application belongs to exactly one student and one scholarship. A student may submit at most one application per scholarship program, enforced by UNIQUE(StudentID, ScholarshipID). A withdrawn or rejected application remains in history; repeat applications to the same program are outside the scope.
- **BR11 — Application lifecycle.** New applications enter Submitted status. Administrators may move them to Under Review, then Approved or Rejected. Students may withdraw their own Submitted or Under Review applications. Approval must occur through the award approval transaction. Approved applications become Cancelled if their approved award is cancelled before disbursement. Rejected, Withdrawn and Cancelled are terminal states for this prototype.
- **BR12 — Review authorization.** Only authorized administrators review, reject and approve applications. Every review or approval action records the responsible administrator and relevant date. An application must be Under Review before approval; an award cannot be created for an ineligible, withdrawn, rejected or already approved application.
- **BR13 — Audit history.** An AFTER UPDATE trigger on Applications records a history row whenever Status changes. Along with the previous/new statuses and timestamp, the backend or stored procedure must set the acting user's ID for use by the audit trigger; a shared database account alone cannot identify the individual application user. History entries are not editable through the application.

### 4.4 Donations, awards, and disbursements

- **BR14 — Donation allocation.** Each donation belongs to exactly one donor and one scholarship. The amount must be positive and use the system currency (VND). A donation may be recorded for an Open or Closed program, but not a Draft or Archived program. A donation represents a recorded, received contribution, not a payment pledge; no external payment is processed.
- **BR15 — Award uniqueness.** Each award belongs to exactly one application, and an application can have at most one award, enforced by UNIQUE(ApplicationID). The award amount is the scholarship's fixed amount at approval and is stored as a historical snapshot. ApprovedBy references an administrator's Users record.
- **BR16 — Award lifecycle.** An award starts in Approved status. It may subsequently become Disbursed or Cancelled. Disbursement is a single full amount and can be recorded once. Disbursed awards cannot be cancelled; cancellation of an undisbursed award releases its commitment and recipient slot. The prototype does not allow re-awarding the same cancelled application.
- **BR17 — Available funding.** For each scholarship, only confirmed donation records are included in total donations. Approved and Disbursed awards both consume funding, while Cancelled awards do not. The funding view must use separate donation and award aggregations, or equivalent logic, to avoid double-counting caused by joining multiple one-to-many relationships.
- **BR18 — Approval conditions.** The application is Under Review, the program may be Open or Closed (not Draft or Archived), no award already exists, available funding is at least the proposed award amount, and the number of Approved plus Disbursed awards is less than MaxRecipients. The same transaction creates the award and sets the application status to Approved, with rollback on error.
- **BR19 — Concurrency control.** All operations that change scholarship funding or award capacity use a consistent scholarship-row locking order. The approval procedure locks the scholarship row with SELECT ... FOR UPDATE inside an InnoDB transaction, then reads current funding and recipient counts, validates constraints, and commits or rolls back. Competing approvals for the same scholarship must serialize. Related cancellation/disbursement and any permitted funding adjustments must follow the same locking convention; direct runtime writes that bypass these rules are restricted.
- **BR20 — Historical records.** Donations, applications and awards used in historical calculations are not physically deleted. A scholarship can be hard-deleted only if it is an unused draft with no dependent records; otherwise it is closed or archived. Donor interactions and other non-financial records may be deleted by an authorized administrator when their dependencies and retention rules permit. Financial correction/refund workflows are outside this prototype.

**Funding calculations**

| Metric | Definition |
| --- | --- |
| Total donations | Sum of recorded donation amounts for the scholarship |
| Committed funding | Sum of award amounts with status Approved or Disbursed |
| Pending disbursement | Sum of award amounts with status Approved |
| Disbursed funding | Sum of award amounts with status Disbursed |
| Available funding | Total donations minus committed funding |
| Active recipients | Count of awards with status Approved or Disbursed |
| Remaining recipient capacity | MaxRecipients minus active recipients |

Example: A scholarship receives VND 100,000,000. Approved awards total VND 20,000,000 and disbursed awards total VND 30,000,000. Its committed funding is VND 50,000,000 and its available funding is VND 50,000,000. Cancelling a VND 10,000,000 undisbursed award increases available funding to VND 60,000,000. Recording disbursement for an already approved award changes pending and disbursed amounts but does not reduce available funding again.

### 4.5 Donor interactions and analytics

- **BR21 — Interaction ownership.** Each donor interaction is associated with one donor and the administrator who recorded it (StaffID references Users). Interaction type, date and optional follow-up date are recorded. A follow-up date cannot precede the interaction date. Administrators can mark a follow-up as completed; its completion timestamp distinguishes completed follow-ups from outstanding ones.
- **BR22 — Donor reporting boundaries.** A donor may see personal contribution records and aggregated outcomes for programs that donor has supported. Program-level awards are financed from pooled donations; the dashboard must not claim that a donor's particular donation funded a specific student. Recipient identities, academic records, statements, and other donors' individual contributions are protected.
- **BR23 — Reporting periods.** Daily, monthly and annual reports group donations by DonationDate, applications by SubmittedDate and actual disbursements by DisbursementDate. Reporting dates use a consistent Vietnam local-date convention. Period totals use GROUP BY; window functions provide a meaningful running total or period comparison. Reports distinguish approved commitments from actual disbursements.
- **BR24 — Staff reminders.** Follow-up lists show incomplete donor follow-ups that are due in the current week or overdue; upcoming-deadline lists show relevant programs for the current week. These are dashboard query results rather than email or SMS notifications.

## 5. Peer-Review Response Document

Source: [COMP3030 Project Peer Review — GitHub Issue #1](https://github.com/yuehe712/VinUni-Database-ScholarLink/issues/1).

| ID | Peer-review feedback | Decision | Response / planned resolution |
| --- | --- | --- | --- |
| PR01 | No stored procedures, triggers, views, or partitioning planned | Accept in part | Implement the required view, at least two stored procedures, and an audit trigger. Use justified indexes as the primary optimization strategy. The official brief requires indexing and/or partitioning, not both. |
| PR02 | Create approve_award procedure | Accept | Implement an atomic approve_award procedure validating reviewer authorization, application status, duplicate awards, funding and recipient capacity, with rollback and row locking (BR12, BR15, BR18–BR19). Plan a second procedure, record_disbursement, to enforce the award lifecycle; handle cancellation through controlled transactional logic. |
| PR03 | Add application-status audit trigger | Accept | Add an ApplicationStatusHistory entity and AFTER UPDATE trigger to preserve old/new status, actor and time when status changes (FR12, BR13). |
| PR04 | Create scholarship_funding view | Accept | Calculate received donations, commitments, pending disbursements, actual disbursements, available amount and remaining recipient capacity. Aggregate donations and awards separately to avoid inflated totals (BR17). |
| PR05 | Compare EXPLAIN before/after indexing | Accept | Record comparable execution plans on the same dataset for major search, application filtering and date/report queries. Document chosen indexes and actual measured results (NFR06). |
| PR06 | Add MySQL least-privilege accounts, encryption and prepared statements | Accept | Implement database runtime privileges, prepared/parameterized statements and MySQL encryption for sensitive interaction data. Keep salted password hashing for credentials; do not make passwords reversibly decryptable (NFR01–NFR03). |
| PR07 | Timeline extends beyond course deadline | Accept | Replace the four-week schedule with a 21–25 December completion sprint for the design document and final report, allowing 26–27 December for final submission checks and presentation slides, and 28 December for presentation. |
| PR08 | RequiredMajor represents only one major | Accept | Replace the single-valued RequiredMajor attribute with Majors and ScholarshipMajors, a many-to-many eligibility relationship. Students reference their major using a FK. |
| PR09 | ApprovedBy and StaffID should be explicit foreign keys | Accept | Define both as FKs to Users and enforce the Administrator role through the relevant authorized workflow. A FK alone does not enforce the user's role. |
| PR10 | Add application and award uniqueness constraints | Accept | Enforce UNIQUE(StudentID, ScholarshipID) and UNIQUE(ApplicationID) on Applications and Awards respectively. |
| PR11 | Define available funding and cancelled awards | Accept | Available funding = received donations minus Approved and Disbursed award amounts. Cancelled awards release reserved resources; a disbursement does not subtract the same award twice (BR16–BR17). |
| PR12 | Concurrent administrator approvals may overspend | Accept | Lock the scholarship record in the approval transaction and apply a shared locking discipline to other commitment-changing operations. Test two simultaneous sessions with insufficient combined funding (BR19). |
| PR13 | Donor contribution viewing lacks a functional requirement | Accept | Introduce FR10 and the donor access matrix, ensuring that donors see their own contributions and anonymized supported-program outcomes. |
| PR14 | Basic reporting is vague; require time grouping and window functions | Accept | Define daily, monthly and annual reports with SQL GROUP BY, window functions, filters, and clear event dates (FR09, BR23). |
| PR15 | Who verifies self-entered GPA? | Accept | Assign verification to administrators, invalidate verification after academic edits, and capture verified application-time GPA/major snapshots (FR11, BR02–BR03). |
| PR16 | Similarity to existing scholarship-management systems | Accept in part | Distinguish the prototype through explainable eligibility, reliable transaction-based funding management, and privacy-conscious donor impact reporting rather than replicating an existing platform. |
| PR17 | Provide eligibility explanations | Accept | Explain specific GPA, major, verification and application-window conditions without treating eligibility as guaranteed approval (FR05, BR08). |
| PR18 | Add anonymized donor impact dashboard | Accept | Show own donations plus supported-program funding and recipient aggregates, without attributing particular recipients to individual donors or exposing personal data (FR10, BR22). |
| PR19 | Introduce reviewer scoring and RANK() | Defer | Multi-criteria scoring requires additional reviewer, criteria and score relations and validation. It is not necessary for the current single-administrator review workflow. Meet the window-function requirement through reporting, such as cumulative monthly donations. Revisit scoring only after core functions pass. |
| PR20 | Add follow-up and deadline reminders | Accept in part | Implement current-week deadline and due-follow-up lists using SQL date filtering. Do not build scheduled messaging or external notification services in this sprint (FR14, BR24). |

**Status:** The review has been addressed at the requirements and design-decision level. Implementation and verification remain pending; the GitHub issue should only be closed as resolved once the relevant changes and evidence are available.

## 6. Handoff to the ERD and DDL tasks

The revised requirements imply the following proposed entity set. The list is a design handoff, not the finished logical schema or normalization proof.

| Proposed entity | Core purpose and material attributes |
| --- | --- |
| Users | UserID, FullName, Email, PasswordHash, Role; account state if required |
| Students | StudentID, UserID, University, MajorID, GPA, VerificationStatus, VerifiedBy, VerifiedAt |
| Donors | DonorID, UserID, DonorType, OrganizationName |
| Majors | MajorID, MajorName |
| Scholarships | ScholarshipID, Name, MinGPA, AwardAmount, MaxRecipients, OpeningDate, Deadline, Status |
| ScholarshipMajors | ScholarshipID, MajorID (composite key) |
| Applications | ApplicationID, StudentID, ScholarshipID, SubmittedDate, PersonalStatement, Status, verified GPA/major snapshots, review/last-change actor and timestamps |
| Donations | DonationID, DonorID, ScholarshipID, Amount, DonationDate |
| Awards | AwardID, ApplicationID, ApprovedBy, AwardAmount, AwardDate, DisbursementDate, Status; cancellation actor/date as applicable |
| DonorInteractions | InteractionID, DonorID, StaffID, InteractionType, InteractionDate, encrypted Notes, FollowUpDate, FollowUpCompletedAt |
| ApplicationStatusHistory | HistoryID, ApplicationID, OldStatus, NewStatus, ChangedBy, ChangedAt |

Physical-design handoff:

- View: scholarship_funding.
- Stored procedures: approve_award and record_disbursement (minimum two); controlled cancellation workflow.
- Trigger: application status audit trail.
- Index candidates: application (ScholarshipID, Status), application (StudentID, SubmittedDate), donation (ScholarshipID, DonationDate), scholarship (Status, Deadline); select and validate final indexes against real query access patterns and existing indexes.
- Partitioning: not required for the planned prototype. MySQL InnoDB user-partitioned tables do not support foreign-key relationships; preserving core relational integrity and demonstrating appropriate indexing is preferable for the small project. Any future partitioning experiment would require a suitable non-FK table and explicit rationale.

## 7. References and basis of decisions

- [ScholarLink original proposal and README](https://github.com/yuehe712/VinUni-Database-ScholarLink/blob/main/README.md).
- [GitHub Issue #1 — COMP3030 Project Peer review](https://github.com/yuehe712/VinUni-Database-ScholarLink/issues/1).
- COMP3030_Final_Group_Project_Fall2026(1).docx — official project requirements; in particular Sections 4–9 (rubrics, functional and security requirements, website requirement, project activities, expected output).
- Design Document assignment instructions supplied by the teaching team (deadline: 25 December 2026).
- [MySQL 8.4 Reference Manual — Partitioning limitations](https://dev.mysql.com/doc/refman/8.4/en/partitioning-limitations-storage-engines.html).
- [MySQL 8.4 Reference Manual — InnoDB locking reads](https://dev.mysql.com/doc/refman/8.4/en/innodb-locking-reads.html).
