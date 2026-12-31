

### University Admissions & Scholarship Management System

**VinUniversity | COMP3030 – Databases and Database Systems**  
**Fall 2026 | Final Group Project | Group 3**

[Live Demo](https://scholarlink-admissions.vercel.app/) · [Requirements](requirements.md) · [ER Diagram](report/scholarlink_erd.pdf) · [Data Dictionary](report/data_dictionary.md)

---

## 1. Project Overview

ScholarLink is a database-driven web application inspired by VinUniversity's admissions and scholarship management process.

The system centralizes applicant information, admission applications, academic verification, interview results, scholarship allocation, and admission offers within a unified platform.

The project demonstrates how relational database design, SQL programming, transaction management, and web development can support a university admissions workflow while maintaining data integrity, security, and transparency.

All application records and personal information used in this project are synthetic and intended exclusively for academic purposes.

## 2. Key Features

### Applicant Portal

- Account registration and authentication.
- Personal and academic profile management.
- Supporting document submission.
- Selection of up to three ranked major preferences.
- Application submission and status tracking.
- Admission offer acceptance or rejection.

### Administrator Portal

- Application search, filtering, and sorting.
- Centralized application directory and reviewer assignment visibility.
- Assigned application review and document verification.
- Interview scheduling and evaluation.
- Scholarship eligibility assessment and allocation.
- Admission offer management.
- Academic structure and applicant account management.
- Administrator account creation.
- Security audit logs and application status history.

### Analytics and Reporting

- Application volume and status distribution.
- Daily, monthly, and annual application trends.
- First-choice major demand and rankings.
- Admission offer outcomes and acceptance rates.
- Scholarship distribution and tuition coverage.
- Scholarship slot utilization and remaining capacity.

For detailed functional and non-functional requirements, see [requirements.md](requirements.md).

## 3. Technology Stack

| Component | Technology |
|---|---|
| Frontend | HTML, CSS, JavaScript |
| Backend | Python, Flask |
| Database | MySQL |
| Database Design | MySQL Workbench |
| Version Control | Git, GitHub |
| Online Demo | Vercel, PostgreSQL |

## 4. Repository Structure

| Directory / File | Description |
|---|---|
| [frontend/](frontend/) | User interfaces, stylesheets, JavaScript modules, and static assets |
| [backend/](backend/) | Flask application, API endpoints, authentication, business logic, and database integration |
| [database/](database/) | Database schema, seed data, indexes, views, stored procedures, triggers, security, and reporting queries |
| [report/](report/) | Entity-relationship diagram and data dictionary |
| [tests/](tests/) | Database test suite and its latest results |
| [requirements.md](requirements.md) | Functional requirements, non-functional requirements, and business rules |
| README.md | Project overview and installation instructions |

## 5. Database Design and Implementation

ScholarLink uses a relational database model to manage the relationships between applicants, administrators, academic programs, applications, scholarships, and admission offers.

The database implementation incorporates:

- Primary keys, foreign keys, and integrity constraints.
- Indexes for query optimization.
- Views for reporting and controlled data access.
- Stored procedures for admission and scholarship operations.
- Triggers for maintaining application status history.
- Transactions and row-level locking to prevent scholarship overallocation.
- Role-based database access control.
- SQL aggregation, common table expressions, and window functions.

### Database Scripts

| Script | Purpose |
|---|---|
| [00_accounts.sql](database/00_accounts.sql) | Database account initialization |
| [01_schema.sql](database/01_schema.sql) | Database schema and integrity constraints |
| [02_seed_data.sql](database/02_seed_data.sql) | Synthetic dataset initialization |
| [03_indexes.sql](database/03_indexes.sql) | Index creation and query optimization |
| [04_views.sql](database/04_views.sql) | Database views |
| [05_procedures.sql](database/05_procedures.sql) | Stored procedures and business operations |
| [06_triggers.sql](database/06_triggers.sql) | Automated database operations and status history |
| [07_security.sql](database/07_security.sql) | Access privileges and database security |
| [08_reporting.sql](database/08_reporting.sql) | Analytical and reporting queries |
| [09_performance_tests.sql](database/09_performance_tests.sql) | Query performance testing |
| [10_test_cases.sql](database/10_test_cases.sql) | Database validation and test cases |
| [11_admission_period_migration.sql](database/11_admission_period_migration.sql) | Admission calendar migration for existing databases only |

The additional [08_portal.sql](backend/08_portal.sql) script provides database extensions required by the web application. It is independent of `08_reporting.sql` and is executed automatically during local web application setup.

Run `09_performance_tests.sql` with a DBA account after selecting the schema. It prints `EXPLAIN ANALYZE` plans of five common queries without and with the indexes. No row is changed.

## 6. Sample Dataset

The initial dataset represents a simulated university admissions environment.

| Entity | Number of Records |
|---|---:|
| Colleges | 4 |
| Majors | 10 |
| Admission Periods | 4 |
| Scholarships | 11 |
| Administrators | 20 |
| Applicants | 1,500 |
| Applications | 1,500 |
| Application Preferences | 2,450 |
| Academic Records | 3,000 |
| Supporting Documents | 7,762 |
| Interviews | 549 |
| Admission Offers | 331 |
| Scholarship Awards | 456 |
| Application Status History Records | 6,157 |

These figures represent the initial seed dataset. Application activity may change the totals after initialization.

## 7. Application Workflow

### Applicant Workflow

1. Create an applicant account and sign in.
2. Complete personal and academic information.
3. Upload supporting documents.
4. Select and rank preferred majors.
5. Submit the application.
6. Track the admission decision.
7. Accept or decline an admission offer.

### Administrator Workflow

1. Sign in to the administrator dashboard.
2. Locate submitted applications and assigned cases.
3. Review applicant information and verify supporting documents.
4. Schedule interviews and record evaluation results.
5. Assess scholarship eligibility and available capacity.
6. Approve or reject applications.
7. Issue admission offers and monitor applicant responses.
8. Review analytics and audit records.

## 8. Analytics and Reporting 

The reporting module supports administrative decision-making through interactive dashboards and SQL-based analytical queries.

The [08_reporting.sql](database/08_reporting.sql) script contains seven reports.

| No. | Report | Key Metrics |
|---|---|---|
| 1 | Admission Overview | Submitted applications, review queue, issued offers, and acceptance rates |
| 2 | Application and Offer Trends | Daily, weekly, monthly, and annual activity |
| 3 | Application Status Distribution | Application counts by college and admission status |
| 4 | First-Choice Major Demand | Major popularity, rankings, and application shares |
| 5 | Admission Offer Outcomes | Accepted, declined, expired, and pending offers |
| 6 | Scholarship Distribution | Scholarship tiers and approved tuition coverage |
| 7 | Scholarship Slot Utilization | Maximum, reserved, consumed, and remaining slots |

The reporting queries use SQL aggregation, date grouping, common table expressions, window functions, and conditional calculations.

The web dashboard provides interactive daily, monthly, and annual visualizations. Weekly analysis is additionally available through the SQL reporting script.

To execute the reporting queries in MySQL Workbench, select the intended database schema and run `database/08_reporting.sql`.

## 9. Online Demonstration

**Live Website:** [https://scholarlink-admissions.vercel.app](https://scholarlink-admissions.vercel.app/)

The online demonstration allows users to explore the application without installing local software.

| Feature | Local Version | Online Demo |
|---|---|---|
| Database | MySQL | PostgreSQL |
| Hosting | Local machine | Vercel |
| Installation | Required | Browser access |
| Primary Purpose | Database implementation and academic assessment | Application demonstration |

The MySQL implementation in this repository is the primary database deliverable for COMP3030. The online demonstration uses a separate PostgreSQL deployment with independent data storage.

All users accessing the online demonstration share a centralized PostgreSQL database. Newly submitted applications, review decisions, and scholarship allocations are persisted and reflected in the corresponding dashboards upon refresh.
The online demonstration operates independently of the local MySQL environment. The MySQL implementation remains the primary database deliverable for COMP3030.

## 10. Running Locally

Requirements: MySQL 8.0.18 or later and Python 3. On macOS or Linux, run from the repository root:

```bash
bash backend/start.command
```

The first start creates a virtual environment, installs the packages, asks for the local MySQL password and creates a separate database. The site opens at `http://127.0.0.1:5080/`.

On Windows, run from the repository root:

```
py -m venv backend\.venv
backend\.venv\Scripts\python -m pip install -r backend\requirements.txt
backend\.venv\Scripts\python -m backend.setup_db
backend\.venv\Scripts\python -m backend.serve 5080
```

## 11. Updating an Existing Database

Databases created by an earlier version need one update for the October 15 – August 15 admission calendar and the current stored procedures. Stop the application, back up the database, then run from the repository root with the virtual environment active:

```bash
python -m backend.migrate_admission_periods                          # local web installation
python -m backend.migrate_admission_periods --database scholarlink   # group SQL installation
```

The command corrects the periods, adds 2027-2028, refreshes the stored procedures without changing their grants, and prints application counts before and after. It keeps all records and can be run again safely. Submissions outside every window are listed in `applications_outside_windows.csv`.

## 12. Team Members

| Team Member | Student ID |
|---|---|
| Hoang Thanh An | V202502760 |
| Dang Gia Han | V202502987 |
| Nguyen Thi Diep Chi | V202502100 |
| Ninh Thi Viet Ha | V202502329 |

---

**VinUniversity**  
College of Engineering and Computer Science  
COMP3030 – Databases and Database Systems  
Fall 2026

*ScholarLink is a student-developed academic prototype inspired by university admissions processes. It is not an official VinUniversity admissions platform.*
