
# VinUni-Database-ScholarLink

**COMP3030 – Databases and Database Systems | Final Group Project**  
**Project Category:** Customer Relationship Management (CRM)

## 1. Project Description

ScholarLink is a web application that helps scholarship foundations manage student applications, scholarships, donors, and funding in one place.

Students can find suitable scholarships and track their applications. Donors can view their contributions, while administrators can manage scholarship programs, review applications, track funding, and record donor interactions.

The project aims to simplify scholarship management, improve access to educational opportunities, and make the use of donated funds more transparent.

## 2. Functional Requirements

| ID | Requirement |
|---|---|
| FR01 | Support login and role-based access for students, donors, and administrators. |
| FR02 | Allow students to create and update their academic profiles. |
| FR03 | Manage donor profiles, communication history, and follow-ups. |
| FR04 | Create and manage scholarships, eligibility criteria, deadlines, and award amounts. |
| FR05 | Allow students to search and filter scholarships by GPA and major. |
| FR06 | Allow students to submit applications and track their status. |
| FR07 | Record donations and track available funding for each scholarship. |
| FR08 | Allow administrators to review applications, approve awards, and record disbursements. |
| FR09 | Provide basic reports on donations, funding, applications, and recipients. |

## 3. Non-functional Requirements

| Requirement | Description |
|---|---|
| Security and Privacy | Hash passwords and restrict access to sensitive information based on user roles. |
| Data Integrity | Use keys and constraints to prevent invalid or duplicate records. |
| Reliability | Use transactions to prevent scholarship awards from exceeding available funding or recipient limits. |
| Performance | Use efficient SQL queries and indexes for searching and reporting. |
| Usability | Provide a simple and easy-to-navigate interface. |
| Maintainability | Use a normalized database and well-organized source code. |

## 4. Planned Core Entities

| Entity | Main Attributes |
|---|---|
| `Users` | UserID, FullName, Email, PasswordHash, Role |
| `Students` | StudentID, UserID, University, Major, GPA |
| `Donors` | DonorID, UserID, DonorType, OrganizationName |
| `Scholarships` | ScholarshipID, Name, MinGPA, RequiredMajor, AwardAmount, MaxRecipients, OpeningDate, Deadline, Status |
| `Applications` | ApplicationID, StudentID, ScholarshipID, SubmittedDate, PersonalStatement, Status |
| `Donations` | DonationID, DonorID, ScholarshipID, Amount, DonationDate |
| `Awards` | AwardID, ApplicationID, ApprovedBy, AwardAmount, AwardDate, DisbursementDate, Status |
| `DonorInteractions` | InteractionID, DonorID, StaffID, InteractionType, InteractionDate, Notes, FollowUpDate |

**Project scope:** Each donation supports one scholarship program, and each student can apply once per program. Administrators review applications directly. The system records donations and disbursements without processing online payments. Only synthetic data will be used.

## 5. Tech Stack

| Component | Technology |
|---|---|
| Database | MySQL |
| Database Design | MySQL Workbench |
| Backend | Python, Flask |
| Database Connection | MySQL Connector/Python |
| Frontend | HTML, CSS, JavaScript |
| Version Control | Git, GitHub |

## 6. Team Members and Roles

| Team Member | Student ID | Responsibilities |
|---|---|---|
| Hoang Thanh An | V202502760 | Project management, database design, and SQL |
| Dang Gia Han | V202502987 | Authentication, student profiles, and applications |
| Nguyen Thi Diệp Chi | V202502100 | Donor management, donations, and awards |
| Ninh Thi Viet Ha | V202502329 | Frontend, dashboards, and reporting |

All members will contribute to testing, documentation, and the final presentation.

## 7. Project Timeline

| Period | Planned Activities | Deliverables |
|---|---|---|
| Milestone 1 – Dec 13, 2026 | Topic selection, team registration, and project planning | GitHub repository and README |
| Week 1 | Database design and normalization | ER diagram and relational schema |
| Week 2 | Database implementation, sample data, and authentication | SQL scripts and initial backend |
| Week 3 | Develop the main features and user interfaces | Working web application |
| Week 4 | Integration, testing, bug fixes, and documentation | Final application, report, and presentation |
