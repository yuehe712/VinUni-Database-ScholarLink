# ScholarLink database test evidence
MySQL 8.0.46, 1 January 2027, 161 cases, all PASS. Copied from tests/phase3_constraints_run.md and tests/phase3_run.md.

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

# ScholarLink Phase 3 execution evidence

Environment: MySQL 8.0.46-0ubuntu0.24.04.6; server date 2027-01-01; workflow UTC+07:00; separate role connections; scoped submission-clock opt-in: True

This report records only actual execution. See test_results.md for static review, coverage limitations and setup.

| Test ID | BR/FR/NFR | Database object | Test scenario | Expected result | Actual result | Status |
|---|---|---|---|---|---|---|
| I01 | NFR04,NFR09 | information_schema | Object counts and names exactly match supplied core SQL | 33 tables, 201 columns, 11 views, 51 procedures, 46 triggers, 13 explicit indexes | All coded assertions passed | PASS |
| I02 | BR08,BR11,BR22,BR28,NFR09 | seed | Independent counts and acceptance rate | 1500 apps, 4 periods, 10 waitlists, 316 issued, 239 accepted, 15 approved, 75.63% | All coded assertions passed | PASS |
| I03 | NFR02,NFR04 | security/engines | Check engine, definer/invoker and six actual identities | All tables InnoDB; views/procedures use intended security; role accounts distinct | All coded assertions passed | PASS |
| I05 | NFR04,NFR09 | 01_schema.sql;information_schema.columns | Compare all physical columns, types, nullability, CHECK constraints | Installed column definitions and named CHECK inventory match source | All coded assertions passed | PASS |
| I04 | NFR04,BR27 | all installed foreign keys | Inspect every FK and independently check seeded orphan counts | Every FK has zero non-null orphan references | All coded assertions passed | PASS |
| V01 | FR09,BR28 | vw_application_summary | Compare base-table projection/grouping against view | Row multisets identical | All coded assertions passed | PASS |
| V02 | FR09,BR28 | vw_admission_statistics | Compare base-table projection/grouping against view | Row multisets identical | All coded assertions passed | PASS |
| V03 | FR09,BR28 | vw_admission_offer_summary | Compare base-table projection/grouping against view | Row multisets identical | All coded assertions passed | PASS |
| V04 | FR09,BR28 | vw_scholarship_slot_availability | Compare base-table projection/grouping against view | Row multisets identical | All coded assertions passed | PASS |
| V05 | FR09,BR28 | vw_acceptance_rate | Compare base-table projection/grouping against view | Row multisets identical | All coded assertions passed | PASS |
| V06 | FR09,BR28 | vw_verification_queue | Compare base-table projection/grouping against view | Row multisets identical | All coded assertions passed | PASS |
| V07 | FR09,BR28 | vw_discount_distribution | Compare base-table projection/grouping against view | Row multisets identical | All coded assertions passed | PASS |
| V08 | NFR02,BR28 | rpt_admission_statistics | Query through reporting role and compare independently checked internal view | Rows identical; reporting role succeeds | All coded assertions passed | PASS |
| V09 | NFR02,BR28 | rpt_scholarship_slot_availability | Query through reporting role and compare independently checked internal view | Rows identical; reporting role succeeds | All coded assertions passed | PASS |
| V10 | NFR02,BR28 | rpt_acceptance_rate | Query through reporting role and compare independently checked internal view | Rows identical; reporting role succeeds | All coded assertions passed | PASS |
| V11 | NFR02,BR28 | rpt_discount_distribution | Query through reporting role and compare independently checked internal view | Rows identical; reporting role succeeds | All coded assertions passed | PASS |
| R01 | FR09,BR28,NFR07 | 08_reporting.sql query 1 | Run original report SQL with all data and period/college/major/date filters | Independent base-cohort totals, applicable rates and groups match | All coded assertions passed | PASS |
| R02 | FR09,BR28,NFR07 | 08_reporting.sql query 2 | Run original report SQL with all data and period/college/major/date filters | Independent base-cohort totals, applicable rates and groups match | All coded assertions passed | PASS |
| R03 | FR09,BR28,NFR07 | 08_reporting.sql query 3 | Run original report SQL with all data and period/college/major/date filters | Independent base-cohort totals, applicable rates and groups match | All coded assertions passed | PASS |
| R04 | FR09,BR28,NFR07 | 08_reporting.sql query 4 | Run original report SQL with all data and period/college/major/date filters | Independent base-cohort totals, applicable rates and groups match | All coded assertions passed | PASS |
| R05 | FR09,BR28,NFR07 | 08_reporting.sql query 5 | Run original report SQL with all data and period/college/major/date filters | Independent base-cohort totals, applicable rates and groups match | All coded assertions passed | PASS |
| R06 | FR09,BR28,NFR07 | 08_reporting.sql query 6 | Run original report SQL with all data and period/college/major/date filters | Independent base-cohort totals, applicable rates and groups match | All coded assertions passed | PASS |
| R07 | FR09,BR28,NFR07 | 08_reporting.sql query 7 | Run original report SQL with all data and period/college/major/date filters | Independent base-cohort totals, applicable rates and groups match | All coded assertions passed | PASS |
| P01 | BR01,FR01 | sp_create_account;sec_register | Register applicant, reject malformed/duplicate requests | Matching subtype and no duplicate | All coded assertions passed | PASS |
| P02 | BR02,BR09,BR26,FR06 | sp_create_application;TR01 | Draft creation, history, duplicate intake | One profile and one initial history; duplicate denied | All coded assertions passed | PASS |
| P03A | BR03,BR08-10,FR06 | sp_submit_application | Reject closed intake even for complete application | Draft/history unchanged | All coded assertions passed | PASS |
| P03B | BR03,BR05,BR08-10 | sp_submit_application | Open admission window (actual or explicitly simulated); missing CV and valid submit | Missing CV denied; complete application submitted and assigned | All coded assertions passed; Actual workflow date 2027-01-01 (UTC+07:00) | PASS |
| P03C | BR03,BR05,BR08-10 | sp_submit_application | Test missing identity, missing or excessive essay, nonconsecutive rank and missing mandatory documents | Every invalid submission remains Draft; no history side effects | All coded assertions passed | PASS |
| P04 | BR04,BR11,BR26 | sp_withdraw_application | Owner withdraws draft; wrong owner/repeat denied | Withdrawn terminal and one transition | All coded assertions passed | PASS |
| P05 | BR11,BR12 | sp_start_review | Wrong assignee denied; assigned starts review | UnderReview, audit row once | All coded assertions passed | PASS |
| P06 | BR05,BR06,BR12,FR10 | sp_verify_document | Invalid reviewer/rejection reason; verify mandatory document | Correct actor/time, repeat denied | All coded assertions passed | PASS |
| P07 | BR05,BR06,BR12 | sp_verify_reference | Reference Pending blocks interview; verify by assignee | Correct verification and actor | All coded assertions passed | PASS |
| P08 | BR11,BR26 | sp_reject_application | Reject with reason while reviewing; cannot reject approved | Audit reason; approved remains | All coded assertions passed | PASS |
| P09 | BR05,BR06,BR11 | sp_schedule_interview | Mandatory evidence and date checks; no optional reference required | Single scheduled interview; future outcome cannot be recorded | All coded assertions passed | PASS |
| P10 | BR11,BR12 | sp_record_interview_result | Two existing Waitlist cases transition to Pass and Fail | Same interview IDs; failure rejects; repeat denied | All coded assertions passed | PASS |
| P11 | BR21,BR23,BR24 | sp_set_slot_capacity | Capacity creation, zero, negative and below commitments | Nonnegative capacity and no reduction below commitments | All coded assertions passed | PASS |
| P12 | BR13-20,BR24 | sp_approve_offer | Unconfirmed, invalid component, duplicate merit and fallback approval | No partial offer on failure; one 35% approval without reservation | All coded assertions passed | PASS |
| P12A | BR20 | sp_evaluate_preference | Evaluate ranked preferences out of order, by another administrator, twice, and until all are ineligible | Strict rank order; final decisions; only the eligible preference can be approved; all ineligible rejects the application | All coded assertions passed | PASS |
| P13 | BR20-24 | sp_issue_offer | Wrong actor, insufficient slot, then successful issue | No partial allocation; deadline exactly 14 days; status Offered | All coded assertions passed | PASS |
| P14 | BR22,BR23 | sp_respond_to_offer | Accept and decline limited awards; unauthorized/repeat responses | Accept consumes; decline releases; exactly one response | All coded assertions passed | PASS |
| P15 | BR22-24 | sp_expire_offers | Expired deadline denies response and worker expires, repeat safe | Expired with timestamp; reservation released | All coded assertions passed | PASS |
| P16 | BR25 | sp_apply_discount | Apply only after acceptance and only once | Correct actor/time; no duplicate application | All coded assertions passed | PASS |
| P17 | BR12,BR26 | sp_reassign_application | Reassign before final, no fake status transition; block after Pass | New assignee, unchanged history count | All coded assertions passed | PASS |
| P18 | BR02-06,FR02 | sp_draft_write | Controlled JSON profile write and wrong-owner write | Saved field; unauthorized unchanged | All coded assertions passed | PASS |
| P19 | BR09,BR24 | sp_set_preferences | Rank list then duplicate/invalid list after delete | Rollback preserves original preferences | All coded assertions passed | PASS |
| P20 | BR02,BR06 | sp_copy_prior_profile | Copy own earlier submitted snapshot to new intake | New profile copied; old profile unchanged; no verified files copied | All coded assertions passed | PASS |
| P21 | BR07,FR03 | sp_save_college | Create and update college, deny non-admin actor | Persist new display name | All coded assertions passed | PASS |
| P22 | BR07,FR03 | sp_save_major | Create active major; change status; invalid college FK | Persist status; invalid parent denied | All coded assertions passed | PASS |
| P23 | BR08,FR03 | sp_save_admission_period | Create annual period and reject invalid year | Exact Oct 15 (preceding year)/Aug 15 dates | All coded assertions passed | PASS |
| P24 | BR07,BR09 | sp_set_period_major | Add/remove unused major from test intake; protect submitted intake | Membership changes only where permitted | All coded assertions passed | PASS |
| P25 | BR03,BR27 | sp_save_high_school | Create school and reject invalid boolean | Saved school; no invalid classification | All coded assertions passed | PASS |
| P26 | BR13,BR14,FR04 | sp_save_scholarship | Create independently named RuleCode catalogue configuration | RuleCode and rate persist; invalid rate denied | All coded assertions passed | PASS |
| P27 | BR29,BR30,FR01 | sp_set_account_status | Suspend and deactivate account; revoke outstanding token | Login and own case access blocked; event appended | All coded assertions passed | PASS |
| S01 | BR04,FR01,FR06 | sec_login_lookup;sec_session_status;sec_applicant_cases | Read correct login/session and own case scope | Only own applications, unknown login empty | All coded assertions passed | PASS |
| S02 | BR02,BR04,NFR02 | sec_save_identity;sec_applicant_identity;sec_admin_identity | Save randomized encrypted bundle, verify HMAC/digest before AES decrypt; deny wrong actor | Correct plaintext round-trip only after integrity check; own scoped access | All coded assertions passed | PASS |
| S03 | BR04,FR05,FR10 | sec_admin_cases;sec_admin_queue;sec_admin_identity | Assigned admin scoped case and pending queue | Own assigned cases only; identity denied to other admin | All coded assertions passed | PASS |
| S04 | BR04,BR28,FR05 | sec_case_detail_core;sec_applicant_detail;sec_admin_detail | Detail wrapper and core authorization; approved offer hidden from applicant | Allowed detail sets, wrong actor denied, helper inaccessible | All coded assertions passed | PASS |
| S05 | BR04,BR28,NFR03 | sec_admin_search | Search filter, injection-like name, invalid sort, waitlist scope | Search bound safely and only assigned records | All coded assertions passed | PASS |
| S06 | BR04,FR03,FR04 | sec_catalogue_core;sec_applicant_catalogue;sec_admin_catalogue | Catalogue role filtering and private helper denial | Applicant sees active majors only; admin sees scholarship data | All coded assertions passed | PASS |
| S07 | BR29,BR30,FR13 | sec_request_reset;sec_redeem_reset | Known/unknown request; single-use; expiry; other token invalidated | Token digest only, correct TTL, one reset event | All coded assertions passed | PASS |
| S08 | BR29,BR30 | sec_change_password | Change with correct old hash; reject incorrect; outstanding reset removed | Password change and one audit event | All coded assertions passed | PASS |
| S09 | BR30,NFR10 | sec_log_event;sec_security_events | Append safe event, reject invalid event, bound administrator reads | Event append only through auth, unsafe resource rejected | All coded assertions passed | PASS |
| S10 | NFR02,BR04,BR27,BR30 | all six role grants | Actual connections deny direct base reads/writes and non-granted calls | Only owner can read base tables; runtime DML denied | All coded assertions passed | PASS |
| S11 | NFR02,BR04 | 07_security.sql grant inventory | Compare every explicit runtime grant to actual SHOW GRANTS on its real role connection | Exact procedure/select object grants; no role-level broad grants | All coded assertions passed | PASS |
| TR01 | BR26 | trg_application_after_insert | Create draft through actual procedure | One Draft history event with matching actor | All coded assertions passed | PASS |
| TR02 | BR26 | trg_application_after_update | Withdraw draft, confirm history | One Draft to Withdrawn entry | All coded assertions passed | PASS |
| TR03 | BR10 | trg_application_before_insert | Try inserting non-draft directly | Trigger rejects | All coded assertions passed | PASS |
| TR04 | BR11,BR12 | trg_application_before_update | Try leap from Draft to Offered | Trigger rejects; Draft remains | All coded assertions passed | PASS |
| TR05 | BR02-06,BR27 | trg_profile_version_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR06 | BR02-06,BR27 | trg_profile_version_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR07 | BR02-06,BR27 | trg_profile_version_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR08 | BR02-06,BR27 | trg_guardian_version_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR09 | BR02-06,BR27 | trg_guardian_version_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR10 | BR02-06,BR27 | trg_guardian_version_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR11 | BR02-06,BR27 | trg_application_preference_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR12 | BR02-06,BR27 | trg_application_preference_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR13 | BR02-06,BR27 | trg_application_preference_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR14 | BR02-06,BR27 | trg_academic_record_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR15 | BR02-06,BR27 | trg_academic_record_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR16 | BR02-06,BR27 | trg_academic_record_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR17 | BR02-06,BR27 | trg_extracurricular_activity_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR18 | BR02-06,BR27 | trg_extracurricular_activity_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR19 | BR02-06,BR27 | trg_extracurricular_activity_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR20 | BR02-06,BR27 | trg_award_and_honor_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR21 | BR02-06,BR27 | trg_award_and_honor_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR22 | BR02-06,BR27 | trg_award_and_honor_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR23 | BR02-06,BR27 | trg_standardized_test_result_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR24 | BR02-06,BR27 | trg_standardized_test_result_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR25 | BR02-06,BR27 | trg_standardized_test_result_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR26 | BR02-06,BR27 | trg_supporting_document_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR27 | BR02-06,BR27 | trg_supporting_document_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR28 | BR02-06,BR27 | trg_supporting_document_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR29 | BR02-06,BR27 | trg_applicant_reference_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR30 | BR02-06,BR27 | trg_applicant_reference_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR31 | BR02-06,BR27 | trg_applicant_reference_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR32 | BR02-06,BR27 | trg_academic_document_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR33 | BR02-06,BR27 | trg_academic_document_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR34 | BR02-06,BR27 | trg_academic_document_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR35 | BR02-06,BR27 | trg_activity_document_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR36 | BR02-06,BR27 | trg_activity_document_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR37 | BR02-06,BR27 | trg_activity_document_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR38 | BR02-06,BR27 | trg_award_document_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR39 | BR02-06,BR27 | trg_award_document_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR40 | BR02-06,BR27 | trg_award_document_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR41 | BR02-06,BR27 | trg_test_result_document_before_insert | Owner direct INSERT on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR42 | BR02-06,BR27 | trg_test_result_document_before_update | Owner direct UPDATE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR43 | BR02-06,BR27 | trg_test_result_document_before_delete | Owner direct DELETE on submitted profile/evidence | Trigger error 1644; locked row unchanged | All coded assertions passed | PASS |
| TR44 | BR02,BR06 | trg_guardian_before_update | Change guardian type referenced by submitted version | Trigger rejects | All coded assertions passed | PASS |
| TR45 | BR07,BR27 | trg_major_before_update | Move major referenced by submitted preference | Trigger rejects | All coded assertions passed | PASS |
| TR46 | BR14,BR19,BR27 | trg_scholarship_before_update | Try deactivate configuration used by active Approved offer | Trigger rejects; stays Active | All coded assertions passed | PASS |
| TX01 | BR18,BR24,NFR05 | sp_approve_offer | First valid award then invalid second component | No offer or award survives failed transaction | All coded assertions passed | PASS |
| TX02 | BR18,BR24,NFR05 | sp_issue_offer | Two components with first slot available and later slot full | All partial reservations rolled back; approval retained | All coded assertions passed | PASS |
| TX03 | BR18,BR19,BR24 | sp_approve_offer | Reject two merits and duplicate encouragement rule; cap at 100 | No partial approvals; correct capped rate | All coded assertions passed | PASS |
| C01 | BR21-24,NFR05 | sp_issue_offer | Two simultaneous issuances compete for one slot | Exactly one issued; losing offer remains Approved; one commitment | All coded assertions passed | PASS |
| C02 | BR22-24,NFR05 | sp_respond_to_offer;sp_expire_offers | Race acceptance and worker at already-passed deadline | Expired, no response or active commitment | All coded assertions passed | PASS |
| C03 | BR11,BR20,BR24 | sp_issue_offer;sp_withdraw_application | Race issuance and owner withdrawal on Approved offer | One transition wins; no issued offer on Withdrawn case | All coded assertions passed | PASS |
| C04A | BR09,BR24 | sp_create_application | Concurrent duplicate annual application creation | One application, one profile, one history | All coded assertions passed | PASS |
| C04B | BR08-10,BR24 | sp_submit_application | Concurrent duplicate submission on one complete draft during an actual or simulated open window | Exactly one submitted transition | All coded assertions passed; Actual workflow date 2027-01-01 (UTC+07:00) | PASS |
| C05 | BR12,BR19,BR24 | sp_reassign_application;sp_approve_offer | Race reassignment and approval after final Pass | Reassignment denied; original actor approves | All coded assertions passed | PASS |
| C06 | BR21-24,NFR05 | sp_set_slot_capacity;sp_issue_offer | Race reduction to zero with issue for final slot | Either issue or reduction succeeds; no overcommit | All coded assertions passed | PASS |
| C07 | BR29,BR30,BR24 | sec_redeem_reset | Concurrent redemption of same reset token | One committed reset, one used token and audit event | All coded assertions passed | PASS |
| BR01X | BR15,BR17-19 | sp_approve_offer | WomenInTech must match selected major and gender; VingroupFamily requires qualifying parent | Wrong scope and parent denied; verified manual Vinschool attestation permitted in TX02 | All coded assertions passed | PASS |
| TRP01 | BR02-06,BR27 | draft profile/evidence triggers TR05-43 | Exercise allowed draft insert/update/delete for every protected table and all four links | All valid draft operations succeed; rollback restores no draft child items | All coded assertions passed | PASS |

Summary: PASS: 123

Readiness: Executed Python assertions passed; review SQL constraint results and listed backend/coverage gaps separately.
