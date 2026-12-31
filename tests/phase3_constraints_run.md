# ScholarLink Phase 3 execution evidence

Environment: MySQL 8.0.46-0ubuntu0.24.04.6; owner; rollback-only fixture

This report records only actual execution. See test_results.md for static review, coverage limitations and setup.

| Test ID | BR/FR/NFR | Database object | Test scenario | Expected result | Actual result | Status |
|---|---|---|---|---|---|---|
| DC01 | NFR04,BR02-10,BR20-29 | See SQL scenario | Duplicate primary key | MySQL errno 1062 | MySQL errno 1062 | PASS |
| DC02 | NFR04,BR02-10,BR20-29 | See SQL scenario | Duplicate email | MySQL errno 1062 | MySQL errno 1062 | PASS |
| DC03 | NFR04,BR02-10,BR20-29 | See SQL scenario | Mandatory name NULL | MySQL errno 1048 | MySQL errno 1048 | PASS |
| DC04 | NFR04,BR02-10,BR20-29 | See SQL scenario | Invalid account status ENUM | MySQL errno 1265 | MySQL errno 1265 | PASS |
| DC05 | NFR04,BR02-10,BR20-29 | See SQL scenario | GPA below zero | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC06 | NFR04,BR02-10,BR20-29 | See SQL scenario | GPA above scale | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC07 | NFR04,BR02-10,BR20-29 | See SQL scenario | GPA lower boundary | Success | Success | PASS |
| DC08 | NFR04,BR02-10,BR20-29 | See SQL scenario | GPA upper boundary | Success | Success | PASS |
| DC09 | NFR04,BR02-10,BR20-29 | See SQL scenario | Zero GPA scale | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC10 | NFR04,BR02-10,BR20-29 | See SQL scenario | Rank zero | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC11 | NFR04,BR02-10,BR20-29 | See SQL scenario | Rank four | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC12 | NFR04,BR02-10,BR20-29 | See SQL scenario | Rank three allowed in draft | Success | Success | PASS |
| DC13 | NFR04,BR02-10,BR20-29 | See SQL scenario | Duplicate preference major | MySQL errno 1062 | MySQL errno 1062 | PASS |
| DC14 | NFR04,BR02-10,BR20-29 | See SQL scenario | Duplicate annual application | MySQL errno 1062 | MySQL errno 1062 | PASS |
| DC15 | NFR04,BR02-10,BR20-29 | See SQL scenario | Negative MaxSlots | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC16 | NFR04,BR02-10,BR20-29 | See SQL scenario | Zero capacity DDL boundary (owner only) | Success | Success | PASS |
| DC17 | NFR04,BR02-10,BR20-29 | See SQL scenario | Partial identity bundle | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC18 | NFR04,BR02-10,BR20-29 | See SQL scenario | Full bundle shape accepted | Success | Success | PASS |
| DC19 | NFR04,BR02-10,BR20-29 | See SQL scenario | Duplicate identity lookup digest | MySQL errno 1062 | MySQL errno 1062 | PASS |
| DC20 | NFR04,BR02-10,BR20-29 | See SQL scenario | Invalid calendar dates | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC21 | NFR04,BR02-10,BR20-29 | See SQL scenario | Exact calendar boundaries | Success | Success | PASS |
| DC22 | NFR04,BR02-10,BR20-29 | See SQL scenario | Offer discount below floor | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC23 | NFR04,BR02-10,BR20-29 | See SQL scenario | Offer discount above ceiling | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC24 | NFR04,BR02-10,BR20-29 | See SQL scenario | Offer discount upper boundary | Success | Success | PASS |
| DC25 | NFR04,BR02-10,BR20-29 | See SQL scenario | Invalid offer deadline | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC26 | NFR04,BR02-10,BR20-29 | See SQL scenario | Invalid token expiry interval | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC27 | NFR04,BR02-10,BR20-29 | See SQL scenario | Invalid activity date order | MySQL errno 3819 | MySQL errno 3819 | PASS |
| DC28 | NFR04,BR02-10,BR20-29 | See SQL scenario | Invalid standardized-test expiry | MySQL errno 3819 | MySQL errno 3819 | PASS |
| RI01 | NFR04,BR02-10,BR20-29 | See SQL scenario | Nonexistent college FK | MySQL errno 1452 | MySQL errno 1452 | PASS |
| RI02 | NFR04,BR02-10,BR20-29 | See SQL scenario | Nonexistent school FK | MySQL errno 1452 | MySQL errno 1452 | PASS |
| RI03 | NFR04,BR02-10,BR20-29 | See SQL scenario | Nonexistent period FK | MySQL errno 1452 | MySQL errno 1452 | PASS |
| RI04 | NFR04,BR02-10,BR20-29 | See SQL scenario | Referenced college deletion restricted | MySQL errno 1451 | MySQL errno 1451 | PASS |
| RI05 | NFR04,BR02-10,BR20-29 | See SQL scenario | Referenced document deletion restricted | MySQL errno 1451 | MySQL errno 1451 | PASS |
| RI06 | NFR04,BR02-10,BR20-29 | See SQL scenario | Cross-profile evidence link rejected | MySQL errno 1644 | MySQL errno 1644 | PASS |
| RI07 | NFR04,BR02-10,BR20-29 | See SQL scenario | Duplicate link composite PK | MySQL errno 1062 | MySQL errno 1062 | PASS |
| RI08 | NFR04,BR02-10,BR20-29 | See SQL scenario | Referenced applicant user deletion restricted | MySQL errno 1451 | MySQL errno 1451 | PASS |
| RI09 | NFR04,BR02-10,BR20-29 | See SQL scenario | Bad slot allocation FK | MySQL errno 1452 | MySQL errno 1452 | PASS |
| RI10 | NFR04,BR02-10,BR20-29 | See SQL scenario | Child link cascades on unused draft academic record deletion | Zero linked rows | 0 linked rows | PASS |

Summary: PASS: 38

Readiness: Executed Python assertions passed; review SQL constraint results and listed backend/coverage gaps separately.
