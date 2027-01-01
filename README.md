# ScholarLink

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
| [tests/](tests/) | Database validation, integration and concurrency tests, and execution evidence |
| [report/](report/) | ER diagram, data dictionary, performance benchmark, verification queries, and UI testing evidence |
| [requirements.md](requirements.md) | Functional requirements, non-functional requirements, and business rules |
| README.md | Project overview and installation instructions |

## 5. Installation and Setup

### 5.1 Prerequisites

- MySQL Server 8.0.23 or later, running locally, and the password of a MySQL administrator account (`root` by default).
- Python 3.10 or later, including the `venv` module.
- Git, and a Bash shell (macOS or Linux; on Windows, use WSL with MySQL reachable from it).
- The `mysql` command-line client, only for the SQL-only installation in 5.4.

### 5.2 Install and run the web application

```bash
git clone https://github.com/yuehe712/VinUni-Database-ScholarLink.git
cd VinUni-Database-ScholarLink
bash backend/start.command
```

The first start creates a virtual environment in `backend/.venv`, installs the Python packages, and asks for:

1. The MySQL `root` password.
2. A new password for the web administrator, entered twice. It must have 12 to 128 characters and differ from the MySQL password.

**Sample data loading is automatic.** The setup script then:

- Creates an isolated MySQL database named `scholarlinkweb` plus a random suffix. Existing databases are left unchanged.
- Installs the schema, indexes, views, procedures, and triggers.
- Loads 1,500 synthetic applications from `02_seed_data.sql`.
- Configures database access privileges and the web application extensions.
- Verifies the database connection and the loaded data.

No SQL script needs to be run by hand for the web installation.

When the terminal shows `ScholarLink is starting at http://127.0.0.1:5080/`, open that address. Press `Ctrl+C` to stop. Later starts use the same command and do not ask for passwords again.

Set these variables before the command only if the defaults do not fit:

| Variable | Use |
|---|---|
| `SCHOLARLINK_PORT` | Web port, if 5080 is in use |
| `SCHOLARLINK_MYSQL_PORT` | MySQL port, if not 3306 (first start only) |
| `SCHOLARLINK_SOCKET` | MySQL socket path, to connect by socket (first start only) |
| `SCHOLARLINK_DEPLOY_USER` | MySQL administrator account, if not `root` |

For example: `SCHOLARLINK_PORT=5090 bash backend/start.command`.

### 5.3 Sign in

| Account | Email | Password |
|---|---|---|
| Administrator | `admin@scholarlink.test` | The web password chosen at the first start |
| New applicant | Any email, through the registration page | Chosen at registration |
| Sample applicant or reviewer | Listed by the command below | Set with the command below |

Sample accounts have no usable password at first. To activate one, run this command in a second terminal, from the repository root, and enter one of the user IDs it lists:

```bash
backend/.venv/bin/python -m backend.demo_account
```

#### View the local site as a reviewer

For the online demo, see [View the online demo as a reviewer](#view-the-online-demo-as-a-reviewer).

A reviewer is an administrator who has applications assigned to them. There are two ways to sign in as one:

- **Quickest:** use `admin@scholarlink.test`, which already has sample applications assigned.
- **Another reviewer:** run the command above. It first lists the staff accounts with their IDs, emails, and review queues. Enter the ID of an account with a non-empty queue, then set its password.

After signing in on the same login page as applicants:

1. Open **Review queue** to see assigned applications that still need review, or **Assigned applications** for all assigned cases.
2. Open a case to check the applicant's information, documents, and preferences, and to record review decisions.

Reviewers can act only on their own assigned applications. To see the applicant and reviewer sides at the same time, use two different browsers or one private window.

The 2026-2027 and 2027-2028 intakes both contain sample applications.

### 5.4 Install the database only (SQL scripts)

Use this option to review the database without the web application. It creates a separate schema named `scholarlink`. Run it from the repository root on a server that has no `scholarlink` schema or `scholarlink_*` accounts:

```bash
mysql -u root -p --default-character-set=utf8mb4 <<'SQL'
SET @sl_identity_aes_key    = RANDOM_BYTES(32);
SET @sl_identity_mac_key    = RANDOM_BYTES(32);
SET @sl_identity_lookup_key = RANDOM_BYTES(32);
SOURCE database/00_accounts.sql
SOURCE database/01_schema.sql
SOURCE database/02_seed_data.sql
SOURCE database/03_indexes.sql
SOURCE database/04_views.sql
SOURCE database/05_procedures.sql
SOURCE database/06_triggers.sql
SOURCE database/07_security.sql
SQL
```

The sample data is in `02_seed_data.sql`. It encrypts the synthetic identity numbers, so the three keys must be set in the same session. These keys are random and are not saved, so the encrypted identity numbers cannot be read back later. All other data is unaffected. `00_accounts.sql` prints generated passwords for the database accounts; keep them private.

Do not run `11_admission_period_migration.sql` on a new installation.

### 5.5 Verify the sample data

After the SQL-only installation, run the read-only checks:

```bash
mysql -u root -p -t scholarlink < database/10_test_cases.sql
```

Every row should show `PASS` on a fresh installation, including 1,500 applications and 331 offers. The expected record counts are listed in [Sample Dataset](#7-sample-dataset).

For the web application, the first start stops with an error if the 1,500 sample applications are not loaded. A successful start prints `Reports: 1439 submissions, 32 allocations.` and `Database and Flask checks passed.`

### 5.6 Run the tests

The suite contains 161 cases and needs an empty, disposable MySQL server, never the main one. Start that server with the commands in [tests/test_results.md](tests/test_results.md#reproduce-the-run), then, in the same terminal:

```bash
source backend/.venv/bin/activate
python tests/test_phase3.py --init --isolated &&
python tests/test_phase3.py --constraints --isolated &&
python tests/test_phase3.py --run --isolated --simulate-open-window
```

Press Enter when asked for the disposable server's password. The runs overwrite `tests/phase3_constraints_run.md` and `tests/phase3_run.md`.

### 5.7 Optional: password reset emails

Password reset emails are optional. To send them through Gmail, turn on 2-Step Verification for the sending account, create an [app password](https://myaccount.google.com/apppasswords), then create `backend/.private/smtp.env` after the first start and restart the application. Git ignores this file. Never commit it.

```
SMTP_HOST=smtp.gmail.com
SMTP_PORT=587
SMTP_USER=your-address@gmail.com
SMTP_FROM=ScholarLink <your-address@gmail.com>
SMTP_PASSWORD=your-app-password
```

### 5.8 Update an existing database

To update an existing database, back it up and run `backend/.venv/bin/python -m backend.migrate_admission_periods` (add `--database scholarlink` for the group SQL installation).

### 5.9 Troubleshooting

| Problem | Solution |
|---|---|
| `MySQL error 1045` | Check the `root` password. On Ubuntu, `root` may have no password login; set one, or use another administrator account with `SCHOLARLINK_DEPLOY_USER`. |
| `MySQL error 2003` | Start MySQL and check the port. |
| `MySQL ... is not supported` | Install MySQL 8.0.23 or later. |
| Port 5080 is in use | Set `SCHOLARLINK_PORT`, as shown in 5.2. |
| The web application needs a fresh database | Rename `backend/.private/phase3.json` and start again. The old database is kept. |

## 6. Database Design and Implementation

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

For installation steps, see [Installation and Setup](#5-installation-and-setup).

## 7. Sample Dataset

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

## 8. Application Workflow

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

## 9. Analytics and Reporting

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

## 10. Testing and Validation

The database implementation was evaluated through 161 automated test cases covering data integrity, business rules, stored procedures, triggers, reporting accuracy, access control, transaction rollback, and concurrency.

| Test Category | Result |
|---|---:|
| Constraints and referential integrity | 38/38 PASS |
| Database workflows and additional tests | 123/123 PASS |
| **Total** | **161/161 PASS** |

The user interface was also tested by hand with 103 cases, of which 100 pass. The other three (APP10, APP11, APP72) cover password reset by email, which needs the optional SMTP settings in [5.7](#57-optional-password-reset-emails) on a local installation.

### Testing Evidence

- [Testing documentation](tests/test_results.md)
- [Automated test script](tests/test_phase3.py)
- [Database test evidence](report/Phase3_evidence.md)
- [Report verification queries](report/verify_report.sql)
- UI test records: [applicant](report/Scholarlink_UI_functional_tests%20-%20applicant.csv), [administrator](report/Scholarlink_UI_functional_tests%20-%20administrator.csv), [report export](report/Scholarlink_UI_functional_tests%20-%20report.csv)

To repeat the tests, see [5.6 Run the tests](#56-run-the-tests).

## 11. Performance Optimization

Five common queries were measured before and after indexing on a copy of the sample data enlarged 20 times (median of 31 runs, MySQL 8.0.46).

| Query | Without workload indexes (ms) | With indexes (ms) |
|---|---:|---:|
| Q1. Administrator work queue | 1.060 | 0.068 |
| Q2. Submitted applications by period | 1.710 | 0.149 |
| Q3. Offers past the response deadline | 1.280 | 0.055 |
| Q4. Pending documents under review | 13.0 | 9.6 |
| Q5. Application status history | 0.010 | 0.006 |

The first set of indexes made Q4 slower (19.5 ms), because MySQL misjudged the number of applications under review. A histogram on `application.Status` and a covering index corrected this. Q1 to Q3 and Q5 were measured with the first five indexes, before the Q4 correction.

- [Index definitions](database/03_indexes.sql)
- [Execution plan comparison](database/09_performance_tests.sql)
- [Performance benchmark](report/benchmark.py)
- [Performance evidence](report/performance_evidence.txt)

Run `benchmark.py` only on a disposable MySQL server.

## 12. Online Demonstration

**Live Website:** [https://scholarlink-admissions.vercel.app](https://scholarlink-admissions.vercel.app/)

The online demonstration allows users to explore the application without installing local software.

| Feature | Local Version | Online Demo |
|---|---|---|
| Database | MySQL | PostgreSQL |
| Hosting | Local machine | Vercel |
| Installation | Required | Browser access |
| Primary Purpose | Database implementation and academic assessment | Application demonstration |

### View the online demo as a reviewer

1. Open the [live website](https://scholarlink-admissions.vercel.app/) and sign in with the shared demo account:

   | Email | Password |
   |---|---|
   | `admin@scholarlink.test` | `urMeYl3p3P3KPfhVnJWfuoEDr9CC48iO` |

2. Open **Review queue** to see assigned applications that still need review, or **Assigned applications** for all assigned cases.
3. Open a case to check the applicant's information, documents, and preferences.

To view the applicant side, register a new account on the same website. Use a second browser or a private window to keep both roles signed in.

This account is for demonstration only, and all data is synthetic. Everyone shares the same database, so changes are saved and visible to other visitors. Do not enter real personal information. The password applies only to the online demo; a local installation uses the password chosen at its first start.

### Data storage

The MySQL implementation in this repository is the primary database deliverable for COMP3030. The online demonstration uses a separate PostgreSQL deployment with independent data storage.

All users accessing the online demonstration share a centralized PostgreSQL database. Newly submitted applications, review decisions, and scholarship allocations are persisted and reflected in the corresponding dashboards upon refresh.
The online demonstration operates independently of the local MySQL environment. The MySQL implementation remains the primary database deliverable for COMP3030.

## 13. Team Members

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
