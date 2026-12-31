#!/usr/bin/env python3
"""ScholarLink Phase 3 — disposable MySQL 8/26. See test_results.md.
--init installs original 00–07 into an EMPTY, disposable instance.
--run executes the registered tests and writes a redacted Markdown run report.
--run --simulate-open-window enables a scoped session clock for P03B/C04B/P03D
outside the annual opening window. Start the disposable server with
--sysdate-is-now and --skip-log-bin; never use these settings on the main DB.
Never point this script at the main or web database. Reinitialize a fresh instance for every run.
"""
import argparse
import collections
import concurrent.futures
from contextlib import contextmanager
import datetime as dt
import decimal
import getpass
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import sys
import threading
import uuid

ROOT = Path(__file__).resolve().parents[1]
SQL = ROOT / "database"
ROLES = ("owner", "applicant", "admin", "reporting", "auth", "worker")
MODE = "STRICT_TRANS_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION"
CONFIG = Path(os.environ.get("SL_PHASE3_CONFIG", "~/.scholarlink-phase3.json")).expanduser()
TESTS = []
RESULTS = []
class Skip(Exception): pass
def check(condition, message="assertion failed"):
    if not condition:
        raise AssertionError(message)
def equal(actual, expected, message="result mismatch"):
    # Avoid publishing hashes, tokens, identities or private data in report.
    check(actual == expected, message)
def test(tid, refs, obj, scenario, expected):
    def register(fn):
        TESTS.append((tid, refs, obj, scenario, expected, fn))
        return fn
    return register
def statements(source):
    delimiter, buf = ";", []
    for line in source.splitlines():
        line = re.sub(r";\s+--.*$", ";", line)  # inline comments after SET in 08_reporting.sql
        s = line.strip()
        if not s or s.startswith("--"): continue
        if s.upper().startswith("DELIMITER "):
            check(not buf, "unexpected delimiter")
            delimiter = s.split()[1]; continue
        buf.append(line)
        if s.endswith(delimiter):
            yield "\n".join(buf).rstrip()[:-len(delimiter)]
            buf = []
    check(not buf, "unfinished SQL")
def source(name): return (SQL / name).read_text(encoding="utf-8")
def connect(config, role):
    import mysql.connector
    kw = dict(config["server"])
    kw.update(user="scholarlink_"+role, password=config["passwords"][role], database="scholarlink",
              autocommit=True, connection_timeout=8)
    c = mysql.connector.connect(**kw)
    query(c,"SET SESSION time_zone='+07:00'")
    query(c,"SET SESSION sql_mode=%s",(MODE,))
    query(c,"SET SESSION innodb_lock_wait_timeout=8")
    return c
def query(c, sql, args=()):
    cur = c.cursor(dictionary=True, buffered=True)
    try:
        cur.execute(sql,args)
        out = []
        while True:
            if cur.with_rows: out.append(cur.fetchall())
            if not cur.nextset(): break
        return out
    finally: cur.close()
def rows(c, sql, args=()):
    out=query(c,sql,args)
    return out[0] if out else []
def scalar(c, sql, args=()):
    r=rows(c,sql,args)
    check(len(r)==1,"expected one row")
    return next(iter(r[0].values()))
def call(c, proc, *args):
    check(re.fullmatch(r"(?:sp|sec)_[a-z_]+",proc),"invalid routine identifier")
    return query(c,"CALL "+proc+"("+",".join(["%s"]*len(args))+")",args)
def in_window(d):
    return (d.month,d.day)>=(10,15) or (d.month,d.day)<=(8,15)
def denied(fn, errno=(1644,), message=None):
    import mysql.connector
    try: fn()
    except mysql.connector.Error as e:
        check(e.errno in errno, f"unexpected MySQL errno {e.errno}; expected {errno}")
        if message is not None:check(message.casefold() in e.msg.casefold(),"rejection reason did not match expected rule")
        return
    raise AssertionError("operation unexpectedly succeeded")
def init():
    import mysql.connector
    check(not CONFIG.exists(),"configuration already exists; use a fresh instance/config path")
    sock=os.environ.get("SL_PHASE3_SOCKET")
    server={"unix_socket":sock} if sock else {"host":"127.0.0.1","port":int(os.environ.get("SL_PHASE3_PORT","33306"))}
    root=mysql.connector.connect(**server,user=os.environ.get("SL_PHASE3_DBA","root"),
        password=getpass.getpass("Disposable MySQL DBA password (Enter if none): "),autocommit=True)
    config={"server":server,"passwords":{},"keys":{k:secrets.token_hex(32) for k in ("aes","mac","lookup")}}
    try:
        version=scalar(root,"SELECT VERSION()")
        check(version.startswith(("8.", "26.")) and "MariaDB" not in version,"MySQL 8 or 26 required")
        check(scalar(root,"SELECT COUNT(*) FROM information_schema.schemata WHERE schema_name NOT IN ('mysql','sys','performance_schema','information_schema')")==0,"instance is not empty")
        check(scalar(root,"SELECT COUNT(*) FROM mysql.user WHERE User LIKE 'scholarlink\\_%'")==0,"role collision")
        for statement in statements(source("00_accounts.sql")):
            for result in query(root,statement):
                for row in result:
                    # MySQL random-password output uses user, host, generated password.
                    values=list(row.values())
                    if len(values)>=3 and str(values[0]).startswith("scholarlink_"):
                        config["passwords"][str(values[0]).removeprefix("scholarlink_")]=values[2]
        equal(set(config["passwords"]),set(ROLES),"did not capture all generated account passwords")
        for s in statements(source("01_schema.sql")): query(root,s)
        with connect(config,"owner") as owner:
            for k,v in config["keys"].items(): query(owner,"SET @sl_identity_"+k+"_key=%s",(bytes.fromhex(v),))
            for name in ("02_seed_data.sql","03_indexes.sql","04_views.sql","05_procedures.sql","06_triggers.sql"):
                for s in statements(source(name)): query(owner,s)
                print("Installed",name)
        for s in statements(source("07_security.sql")): query(root,s)
        config["server_uuid"]=scalar(root,"SELECT @@server_uuid")
        CONFIG.parent.mkdir(parents=True,exist_ok=True)
        fd=os.open(CONFIG,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,"w") as f: json.dump(config,f)
        print("Installed core, saved private test configuration:",CONFIG)
    finally: root.close()
class Suite:
    def __init__(self,config,simulate_open_window=False):
        self.config=config
        self.simulate_open_window=simulate_open_window
        self.clock_epoch=None
        self.clock_note=""
        self.db={r:connect(config,r) for r in ROLES}
        self.o=self.db["owner"]
        self.a=self.db["applicant"]
        self.d=self.db["admin"]
        self.auth=self.db["auth"]
        self.worker=self.db["worker"]
        self.report=self.db["reporting"]
        self.tag=uuid.uuid4().hex[:12]
        self.admins=[r["UserID"] for r in rows(self.o,"SELECT d.UserID FROM administrator d JOIN `user` u USING(UserID) WHERE AccountStatus='Active' ORDER BY UserID LIMIT 2")]
        self.admin,self.other=self.admins
        self.period=scalar(self.o,"SELECT MIN(AdmissionPeriodID) FROM admission_period")
        self.major=scalar(self.o,"SELECT MIN(MajorID) FROM admission_period_major WHERE AdmissionPeriodID=%s",(self.period,))
        self.college=scalar(self.o,"SELECT CollegeID FROM major WHERE MajorID=%s",(self.major,))
        self.school=scalar(self.o,"SELECT MIN(HighSchoolID) FROM high_school")
        self.n=0
    def close(self):
        for c in self.db.values(): c.close()
    def q(self,sql,*args): return rows(self.o,sql,args)
    def s(self,sql,*args): return scalar(self.o,sql,args)
    def x(self,sql,*args): return query(self.o,sql,args)
    def insert(self,sql,*args):
        self.x(sql,*args);return self.s("SELECT LAST_INSERT_ID()")
    def hash(self): return "$argon2id$v=19$m=65536,t=3,p=4$"+secrets.token_hex(16)+"$"+secrets.token_hex(32)
    def user(self):
        self.n+=1
        email=f"p3-{self.tag}-{self.n}@phase3.invalid"
        u=call(self.a,"sec_register","Phase3 synthetic",email,self.hash())[0][0]["UserID"]
        equal(self.s("SELECT COUNT(*) FROM applicant WHERE UserID=%s",(u)),1,"missing subtype")
        return u,email
    def draft(self,period=None,historical=False):
        u,email=self.user(); period=period or self.period
        if historical:
            stamp=self.s("SELECT TIMESTAMP(OpeningDate,'09:00:00') FROM admission_period WHERE AdmissionPeriodID=%s",period)
            app=self.insert("INSERT INTO application(ApplicantID,AdmissionPeriodID,LastChangedBy,LastChangedAt) VALUES(%s,%s,%s,%s)",u,period,u,stamp)
            self.x("INSERT INTO profile_version(ApplicationID,SubmittedName,SubmittedEmail) VALUES(%s,'Phase3 synthetic',%s)",app,email)
        else: app=call(self.a,"sp_create_application",u,period)[0][0]["ApplicationID"]
        return u,app,email
    def bundle(self,u,app):
        keys={k:bytes.fromhex(v) for k,v in self.config["keys"].items()}
        val=f"P3{self.tag}{u}".upper().encode();iv=secrets.token_bytes(16)
        self.x("SET SESSION block_encryption_mode='aes-256-cbc'")
        cipher=bytes(self.s("SELECT AES_ENCRYPT(%s,%s,%s)",val,keys["aes"],iv))
        mac=hmac.digest(keys["mac"],u.to_bytes(8,"big")+iv+cipher,"sha256")
        digest=hmac.digest(keys["lookup"],val,"sha256")
        call(self.a,"sec_save_identity",u,app,cipher,iv,mac,digest)
        return val,iv,cipher,mac,digest
    def filled(self,period=None,historical=False):
        u,app,email=self.draft(period,historical); self.bundle(u,app)
        self.x("UPDATE profile_version SET Gender='Female',PhoneNumber='000',CurrentCountry='Vietnam' WHERE ApplicationID=%s",app)
        g=self.insert("INSERT INTO guardian(ApplicantID,GuardianType) VALUES(%s,'Primary')",u)
        self.x("INSERT INTO guardian_version(ApplicationID,GuardianID,FullName,RelationshipType,PhoneNumber) VALUES(%s,%s,'Synthetic','Mother','000')",app,g)
        call(self.a,"sp_set_preferences",u,app,json.dumps([self.major]))
        for kind in ("CV","IdentityDocument"):
            self.x("INSERT INTO supporting_document(ApplicationID,DocumentType,FileReference) VALUES(%s,%s,%s)",app,kind,f"phase3/{self.tag}/{app}/{kind}")
        return u,app,email
    def submitted(self, reference=False):
        # Owner-only historical fixture, not evidence that sp_submit_application works.
        u,app,email=self.filled(historical=True)
        if reference:
            self.x("INSERT INTO applicant_reference(ApplicationID,FullName,Organization,Relationship,Email) VALUES(%s,'Synthetic','School','Teacher','test@phase3.invalid')",app)
        stamp=self.s("SELECT TIMESTAMP(OpeningDate,'10:00:00') FROM admission_period WHERE AdmissionPeriodID=%s",self.period)
        self.x("UPDATE application SET Status='Submitted',AssignedAdminID=%s,SubmittedAt=%s,LastChangedAt=%s WHERE ApplicationID=%s",self.admin,stamp,stamp,app)
        return u,app
    def ready(self,reference=False):
        u,app=self.submitted(reference)
        call(self.d,"sp_start_review",self.admin,app)
        for r in self.q("SELECT DocumentID FROM supporting_document WHERE ApplicationID=%s",app):
            call(self.d,"sp_verify_document",self.admin,app,r["DocumentID"],"Verified",None)
        for r in self.q("SELECT ReferenceID FROM applicant_reference WHERE ApplicationID=%s",app):
            call(self.d,"sp_verify_reference",self.admin,app,r["ReferenceID"],"Verified",None)
        return u,app
    def passed(self):
        u,app=self.ready()
        # Prepare already-due interview as owner to avoid faking SYSDATE or waiting.
        self.x("INSERT INTO interview(ApplicationID,ScheduledFor,ScheduledAt) VALUES(%s,DATE_SUB(SYSDATE(),INTERVAL 1 SECOND),DATE_SUB(SYSDATE(),INTERVAL 1 DAY))",app)
        self.x("UPDATE application SET Status='Interview',LastChangedBy=%s,LastChangedAt=SYSDATE() WHERE ApplicationID=%s",self.admin,app)
        call(self.d,"sp_record_interview_result",self.admin,app,"Pass")
        return u,app
    def approve(self,app,awards=()):
        pref=self.s("SELECT PreferenceID FROM application_preference WHERE ApplicationID=%s",app)
        return call(self.d,"sp_approve_offer",self.admin,app,pref,json.dumps(list(awards)),1)[0][0]["OfferID"]
    def status(self,app): return self.s("SELECT Status FROM application WHERE ApplicationID=%s",app)
    def offerstatus(self,offer): return self.s("SELECT OfferStatus FROM admission_offer WHERE OfferID=%s",offer)
    def verify_submission_clock(self):
        """Fail before running any tests if the requested clock cannot be used."""
        if not self.simulate_open_window:return
        today=self.s("SELECT DATE(SYSDATE())")
        if in_window(today):return
        equal(self.s("SELECT @@GLOBAL.log_bin"),0,"Simulated clock requires --skip-log-bin on the disposable instance")
        # Use a known timestamp to prove SYSDATE obeys the session clock for every relevant role.
        probe=dt.date(2001,6,15)
        epoch=int(dt.datetime(2001,6,15,12,tzinfo=dt.timezone(dt.timedelta(hours=7))).timestamp())
        for c in (self.o,self.a,self.d):
            query(c,"SET SESSION timestamp=%s",(epoch,))
            try:
                equal(scalar(c,"SELECT DATE(SYSDATE())"),probe,
                      "Session clock ineffective; start disposable mysqld with --sysdate-is-now")
            finally:
                query(c,"SET SESSION timestamp=DEFAULT")
    @contextmanager
    def open_submission_window(self):
        """Use real time when possible; otherwise future January 15 in a new synthetic intake.
        No schema edits, clock privileges or global clock changes. Reset every session.
        """
        today=self.s("SELECT DATE(SYSDATE())")
        if not in_window(today):
            if not self.simulate_open_window:
                raise Skip("outside admission window; use --simulate-open-window on a disposable server started with --sysdate-is-now")
            # Never backdate a draft's audit timestamps or reuse a seeded intake for simulation.
            year=today.year+1
            while self.s("SELECT COUNT(*) FROM admission_period WHERE AcademicYear=%s",f"{year}-{year+1}"):
                year+=1
            check(year<=2037,"synthetic date exceeds portable MySQL timestamp range")
            today=dt.date(year,1,15)
            local=dt.timezone(dt.timedelta(hours=7))
            self.clock_epoch=int(dt.datetime.combine(today,dt.time(12),local).timestamp())
            self.clock_note=f"Simulated workflow date {today} (UTC+07:00; session clock only)"
        else:
            self.clock_note=f"Actual workflow date {today} (UTC+07:00)"
        old_status=None
        period=None
        touched=[]
        try:
            if self.clock_epoch is not None:
                for c in (self.o,self.a,self.d):
                    query(c,"SET SESSION timestamp=%s",(self.clock_epoch,))
                    touched.append(c)
                    equal(scalar(c,"SELECT DATE(SYSDATE())"),today,
                          "Session clock ineffective; start disposable mysqld with --sysdate-is-now")
            start=today.year+1 if (today.month,today.day)>=(10,15) else today.year
            year=f"{start}-{start+1}"
            pr=self.q("SELECT AdmissionPeriodID,Status FROM admission_period WHERE AcademicYear=%s",year)
            if pr:
                period=pr[0]["AdmissionPeriodID"];old_status=pr[0]["Status"]
                call(self.d,"sp_save_admission_period",self.admin,period,year,"Open")
            else:
                period=call(self.d,"sp_save_admission_period",self.admin,None,year,"Open")[0][0]["AdmissionPeriodID"]
            call(self.d,"sp_set_period_major",self.admin,period,self.major,1)
            equal(self.s("SELECT COUNT(*) FROM admission_period WHERE AdmissionPeriodID=%s AND Status='Open' AND %s BETWEEN OpeningDate AND ClosingDate",period,today),1)
            yield period,today
        finally:
            try:
                if period is not None:
                    call(self.d,"sp_save_admission_period",self.admin,period,year,old_status or "Closed")
            finally:
                self.clock_epoch=None
                # All modified connections must be reset, even after an assertion failure.
                for c in touched:
                    query(c,"SET SESSION timestamp=DEFAULT")
    def race(self,operations):
        barrier=threading.Barrier(len(operations))
        def run(op):
            role,proc,args=op
            import mysql.connector
            with connect(self.config,role) as c:
                if self.clock_epoch is not None:
                    query(c,"SET SESSION timestamp=%s",(self.clock_epoch,))
                    equal(scalar(c,"SELECT UNIX_TIMESTAMP(SYSDATE())"),self.clock_epoch,
                          "Race connection did not use the simulated clock")
                barrier.wait(timeout=12)
                try: call(c,proc,*args);return 0
                except mysql.connector.Error as e: return e.errno
        with concurrent.futures.ThreadPoolExecutor(max_workers=len(operations)) as ex:
            fut=[ex.submit(run,op) for op in operations]
            return [x.result(timeout=35) for x in fut]
    def limited(self,capacity):
        name=f"P3 limited {self.tag} {uuid.uuid4().hex[:10]}"
        sid=call(self.d,"sp_save_scholarship",self.admin,None,name,"DisciplinesHonor",50,"AllMajors","Synthetic test","Limited","Active","[]")[0][0]["ScholarshipID"]
        slot=call(self.d,"sp_set_slot_capacity",self.admin,self.college,sid,self.period,capacity)[0][0]["SlotAllocationID"]
        return sid,slot
    def commitments(self,slot):
        return self.s("SELECT COUNT(*) FROM award_slot l JOIN scholarship_award w USING(ScholarshipAwardID) JOIN admission_offer o USING(OfferID) WHERE SlotAllocationID=%s AND OfferStatus IN ('Issued','Accepted')",slot)

@test("I01","NFR04,NFR09","information_schema","Object counts and names exactly match supplied core SQL","33 tables, 195 columns, 11 views, 50 procedures, 46 triggers, 12 explicit indexes")
def installation(s):
    for kind,sql,expected in [
        ("tables","SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='scholarlink' AND table_type='BASE TABLE'",33),
        ("columns","SELECT COUNT(*) FROM information_schema.columns c JOIN information_schema.tables t USING(table_schema,table_name) WHERE c.table_schema='scholarlink' AND t.table_type='BASE TABLE'",195),
        ("views","SELECT COUNT(*) FROM information_schema.views WHERE table_schema='scholarlink'",11),
        ("routines","SELECT COUNT(*) FROM information_schema.routines WHERE routine_schema='scholarlink' AND routine_type='PROCEDURE'",50),
        ("triggers","SELECT COUNT(*) FROM information_schema.triggers WHERE trigger_schema='scholarlink'",46),
        ("indexes","SELECT COUNT(DISTINCT index_name) FROM information_schema.statistics WHERE table_schema='scholarlink' AND index_name LIKE 'idx\\_%'",12)]:
        actual=s.s(sql);equal(actual,expected,f"{kind} count: expected {expected}, found {actual}")
    for file,pattern,sql,column in [
        ("01_schema.sql",r"CREATE TABLE `?([a-z_]+)","SELECT TABLE_NAME FROM information_schema.tables WHERE table_schema='scholarlink' AND table_type='BASE TABLE'","TABLE_NAME"),
        ("04_views.sql",r"VIEW (vw_[a-z_]+)","SELECT TABLE_NAME FROM information_schema.views WHERE table_schema='scholarlink' AND table_name LIKE 'vw\\_%'","TABLE_NAME"),
        ("05_procedures.sql",r"CREATE PROCEDURE (sp_[a-z_]+)","SELECT ROUTINE_NAME FROM information_schema.routines WHERE routine_schema='scholarlink' AND routine_name LIKE 'sp\\_%'","ROUTINE_NAME"),
        ("06_triggers.sql",r"CREATE TRIGGER (trg_[a-z_]+)","SELECT TRIGGER_NAME FROM information_schema.triggers WHERE trigger_schema='scholarlink'","TRIGGER_NAME"),
        ("07_security.sql",r"PROCEDURE (sec_[a-z_]+)\(","SELECT ROUTINE_NAME FROM information_schema.routines WHERE routine_schema='scholarlink' AND routine_name LIKE 'sec\\_%'","ROUTINE_NAME")]:
        equal({r[column] for r in s.q(sql)},set(re.findall(pattern,source(file))),file+" inventory")
@test("I02","BR08,BR11,BR22,BR28,NFR09","seed","Independent counts and acceptance rate","1500 apps, 4 periods, 10 waitlists, 316 issued, 239 accepted, 15 approved, 75.63%")
def seed(s):
    for sql,n in [
        ("SELECT COUNT(*) FROM application",1500),("SELECT COUNT(*) FROM admission_period",4),
        ("SELECT COUNT(*) FROM interview i JOIN application a USING(ApplicationID) WHERE Outcome='Waitlist' AND Status='Interview'",10),
        ("SELECT COUNT(*) FROM admission_offer WHERE IssuedAt IS NOT NULL",316),
        ("SELECT COUNT(*) FROM admission_offer WHERE OfferStatus='Accepted'",239),
        ("SELECT COUNT(*) FROM admission_offer WHERE OfferStatus='Approved' AND IssuedAt IS NULL",15),
        ("SELECT COUNT(*) FROM application a LEFT JOIN profile_version p USING(ApplicationID) WHERE p.ApplicationID IS NULL",0),
        ("SELECT COUNT(*) FROM admission_offer o JOIN scholarship_award w USING(OfferID) JOIN award_slot l USING(ScholarshipAwardID) WHERE o.OfferStatus='Approved'",0),
        ("SELECT COUNT(*) FROM (SELECT AdmissionPeriodID FROM application GROUP BY AdmissionPeriodID HAVING COUNT(*)<>500) x",0)]:
        equal(s.s(sql),n,"seed count mismatch: "+sql)
    equal(s.s("SELECT ROUND(100*SUM(OfferStatus='Accepted')/SUM(IssuedAt IS NOT NULL),2) FROM admission_offer"),decimal.Decimal("75.63"))
@test("I03","NFR02,NFR04","security/engines","Check engine, definer/invoker and six actual identities","All tables InnoDB; views/procedures use intended security; role accounts distinct")
def metadata(s):
    equal(s.s("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='scholarlink' AND table_type='BASE TABLE' AND engine<>'InnoDB'"),0)
    equal(s.s("SELECT COUNT(*) FROM information_schema.views WHERE table_schema='scholarlink' AND ((table_name LIKE 'vw\\_%' AND security_type<>'INVOKER') OR (table_name LIKE 'rpt\\_%' AND (security_type<>'DEFINER' OR definer<>'scholarlink_owner@localhost')))"),0)
    equal(s.s("SELECT COUNT(*) FROM information_schema.routines WHERE routine_schema='scholarlink' AND (security_type<>'DEFINER' OR definer<>'scholarlink_owner@localhost')"),0)
    equal(s.s("SELECT COUNT(*) FROM information_schema.triggers WHERE trigger_schema='scholarlink' AND definer<>'scholarlink_owner@localhost'"),0)
    for role,c in s.db.items(): equal(scalar(c,"SELECT CURRENT_USER()"),"scholarlink_"+role+"@localhost")

# Seven internal views: compare base-table counts, groups and fields, not merely execution.
VIEWS=[
("vw_application_summary","SELECT ApplicationID,Status,SubmittedAt,AssignedAdminID FROM application","SELECT ApplicationID,ApplicationStatus AS Status,SubmittedAt,AssignedAdminID FROM vw_application_summary"),
("vw_admission_statistics","SELECT a.AdmissionPeriodID,DATE(a.SubmittedAt) d,p.MajorID,COUNT(*) n,SUM(a.Status='Offered') offered,SUM(a.Status='Rejected') rejected FROM application a LEFT JOIN application_preference p ON p.ApplicationID=a.ApplicationID AND PreferenceRank=1 WHERE a.SubmittedAt IS NOT NULL GROUP BY a.AdmissionPeriodID,d,p.MajorID","SELECT AdmissionPeriodID,SubmissionDate d,MajorID,TotalSubmittedApplications n,OfferedCount offered,RejectedCount rejected FROM vw_admission_statistics"),
("vw_admission_offer_summary","SELECT o.OfferID,o.OfferStatus,o.ApprovedDiscountPercent,COUNT(w.ScholarshipAwardID) n,LEAST(100,COALESCE(MAX(IF(k.Category='MeritBased',w.ApprovedDiscountPercent,NULL)),35)+COALESCE(SUM(IF(k.Category='SpecialEncouragement',w.ApprovedDiscountPercent,0)),0)) calc FROM admission_offer o LEFT JOIN scholarship_award w USING(OfferID) LEFT JOIN scholarship k USING(ScholarshipID) GROUP BY o.OfferID,o.OfferStatus,o.ApprovedDiscountPercent","SELECT OfferID,OfferStatus,ApprovedDiscountPercent,AwardCount n,CalculatedDiscountPercent calc FROM vw_admission_offer_summary"),
("vw_scholarship_slot_availability","SELECT b.SlotAllocationID,b.MaxSlots,COALESCE(SUM(o.OfferStatus='Issued'),0) r,COALESCE(SUM(o.OfferStatus='Accepted'),0) c,b.MaxSlots-COALESCE(SUM(o.OfferStatus IN ('Issued','Accepted')),0) a FROM scholarship_slot b LEFT JOIN award_slot l USING(SlotAllocationID) LEFT JOIN scholarship_award w USING(ScholarshipAwardID) LEFT JOIN admission_offer o USING(OfferID) GROUP BY b.SlotAllocationID,b.MaxSlots","SELECT SlotAllocationID,MaxSlots,ReservedSlots r,ConsumedSlots c,AvailableSlots a FROM vw_scholarship_slot_availability"),
("vw_acceptance_rate","SELECT a.AdmissionPeriodID,p.MajorID,DATE(o.IssuedAt) d,COUNT(*) n,SUM(o.OfferStatus='Accepted') ac FROM admission_offer o JOIN application a USING(ApplicationID) JOIN application_preference p ON p.PreferenceID=o.PreferenceID WHERE o.IssuedAt IS NOT NULL GROUP BY a.AdmissionPeriodID,p.MajorID,d","SELECT AdmissionPeriodID,MajorID,IssueDate d,SUM(TotalIssuedOffers) n,SUM(AcceptedOffers) ac FROM vw_acceptance_rate GROUP BY AdmissionPeriodID,MajorID,d"),
("vw_verification_queue","SELECT 'Document' typ,DocumentID id,d.ApplicationID FROM supporting_document d JOIN application a USING(ApplicationID) WHERE VerificationStatus='Pending' AND a.SubmittedAt IS NOT NULL AND a.Status IN ('Submitted','UnderReview') UNION ALL SELECT 'Reference',ReferenceID,r.ApplicationID FROM applicant_reference r JOIN application a USING(ApplicationID) WHERE VerificationStatus='Pending' AND a.SubmittedAt IS NOT NULL AND a.Status IN ('Submitted','UnderReview')","SELECT ItemType typ,ItemID id,ApplicationID FROM vw_verification_queue"),
("vw_discount_distribution","SELECT a.AdmissionPeriodID,p.MajorID,DATE(o.ApprovedAt) d,o.ApprovedDiscountPercent,o.OfferStatus,COUNT(*) n FROM admission_offer o JOIN application a USING(ApplicationID) JOIN application_preference p ON p.PreferenceID=o.PreferenceID GROUP BY a.AdmissionPeriodID,p.MajorID,d,o.ApprovedDiscountPercent,o.OfferStatus","SELECT AdmissionPeriodID,MajorID,ApprovalDate d,ApprovedDiscountPercent,OfferStatus,SUM(OfferCount) n FROM vw_discount_distribution GROUP BY AdmissionPeriodID,MajorID,d,ApprovedDiscountPercent,OfferStatus")
]
def bag(rs): return collections.Counter(tuple(r.values()) for r in rs)
for i,(name,base,view) in enumerate(VIEWS,1):
    def run(s,b=base,v=view): equal(bag(s.q(b)),bag(s.q(v)),"base-table/view multiset differs")
    test(f"V{i:02}","FR09,BR28",name,"Compare base-table projection/grouping against view","Row multisets identical")(run)
for i,name in enumerate(("admission_statistics","scholarship_slot_availability","acceptance_rate","discount_distribution"),8):
    def run(s,n=name):
        equal(bag(rows(s.report,"SELECT * FROM rpt_"+n)),bag(s.q("SELECT * FROM vw_"+n)),"report wrapper mismatch")
    test(f"V{i:02}","NFR02,BR28","rpt_"+name,"Query through reporting role and compare independently checked internal view","Rows identical; reporting role succeeds")(run)

# Report script is run as reporting user. Compare every report to raw base data, including a filtered cohort.
def report_queries():
    return [q for q in statements(source("08_reporting.sql")) if not q.upper().startswith("SET ")]
def report_data(s,idx,filtered):
    c=s.report
    for key,val in {"period_id":3 if filtered else None,"college_id":2 if filtered else None,"major_id":4 if filtered else None,"merit_id":None,"date_from":dt.date(2026,3,15) if filtered else None,"date_to":dt.date(2026,12,29) if filtered else None,"slot_scholarship_id":None,"trend_end":dt.date(2026,12,29)}.items():
        query(c,"SET @"+key+"=%s",(val,))
    return rows(c,report_queries()[idx-1])
def base_cohorts(s,filtered):
    apps=s.q("SELECT a.AdmissionPeriodID,y.AcademicYear,DATE(a.SubmittedAt) day,a.Status,p.MajorID,m.CollegeID FROM application a JOIN admission_period y USING(AdmissionPeriodID) LEFT JOIN application_preference p ON p.ApplicationID=a.ApplicationID AND p.PreferenceRank=1 LEFT JOIN major m USING(MajorID) WHERE a.SubmittedAt IS NOT NULL")
    offers=s.q("SELECT o.OfferID,a.AdmissionPeriodID,y.AcademicYear,p.MajorID,m.CollegeID,DATE(o.ApprovedAt) ad,DATE(o.IssuedAt) id,o.OfferStatus,o.ApprovedDiscountPercent,(SELECT MAX(w.ScholarshipID) FROM scholarship_award w JOIN scholarship k USING(ScholarshipID) WHERE w.OfferID=o.OfferID AND k.Category='MeritBased') MeritScholarshipID FROM admission_offer o JOIN application a USING(ApplicationID) JOIN admission_period y USING(AdmissionPeriodID) JOIN application_preference p ON p.PreferenceID=o.PreferenceID JOIN major m USING(MajorID)")
    def scoped(r): return not filtered or (r["AdmissionPeriodID"],r["CollegeID"],r["MajorID"])==(3,2,4)
    def dateok(day): return day is not None and (not filtered or dt.date(2026,3,15)<=day<=dt.date(2026,12,29))
    return [r for r in apps if scoped(r) and dateok(r["day"])],[r for r in offers if scoped(r)],dateok
def pct(n,d): return (decimal.Decimal(n)*100/d).quantize(decimal.Decimal(".01"),rounding=decimal.ROUND_HALF_UP) if d else None
def verify_report(s,idx):
    for filtered in (False,True):
        result=report_data(s,idx,filtered);apps,offers,dateok=base_cohorts(s,filtered)
        issued=[r for r in offers if dateok(r["id"])];approved=[r for r in offers if dateok(r["ad"])]
        acc=lambda rs:sum(r["OfferStatus"]=="Accepted" for r in rs)
        if idx==1:
            for row in result:
                p=row["AdmissionPeriodID"];ar=[r for r in apps if r["AdmissionPeriodID"]==p];ir=[r for r in issued if r["AdmissionPeriodID"]==p]
                equal((row["Applications"],row["OffersIssued"],row["OffersAccepted"],row["AcceptancePct"]),(len(ar),len(ir),acc(ir),pct(acc(ir),len(ir))))
            equal(sum(r["Applications"] for r in result),len(apps))
            equal(sum(r["OffersIssued"] for r in result),len(issued))
        elif idx==2:
            for row in result:
                lo,hi=row["StartDay"],row["LastDay"]
                ar=[r for r in apps if lo<=r["day"]<=hi];ir=[r for r in issued if lo<=r["id"]<=hi];ap=[r for r in approved if lo<=r["ad"]<=hi]
                equal((row["Applications"],row["OffersApproved"],row["OffersIssued"],row["OffersAccepted"],row["AcceptancePct"]),(len(ar),len(ap),len(ir),acc(ir),pct(acc(ir),len(ir))),"trend bucket mismatch")
            equal(len(result),41,"expected 14+12+12+3 buckets")
            running=collections.Counter()
            for r in result:
                running[r["Frequency"]]+=r["Applications"];equal(r["RunningApplications"],running[r["Frequency"]])
        elif idx==3:
            for row in result:
                ar=[r for r in apps if (r["AdmissionPeriodID"],r["CollegeID"])==(row["AdmissionPeriodID"],row["CollegeID"])]
                equal(row["Applications"],len(ar))
                for col,st in (("AwaitingReview","Submitted"),("UnderReview","UnderReview"),("Interview","Interview"),("Offered","Offered"),("Rejected","Rejected"),("Withdrawn","Withdrawn")): equal(row[col],sum(r["Status"]==st for r in ar))
            equal(sum(r["Applications"] for r in result),len(apps))
        elif idx==4:
            for row in result:
                ar=[r for r in apps if r["AcademicYear"]==row["AcademicYear"]]
                counts=collections.Counter(r["MajorID"] for r in ar);n=counts[row["MajorID"]]
                equal((row["FirstChoices"],row["DemandRank"],row["SharePct"]),(n,1+sum(v>n for v in set(counts.values())),pct(n,len(ar))))
            equal(sum(r["FirstChoices"] for r in result),len(apps))
        elif idx==5:
            equal(sum(r["OffersIssued"] for r in result),len(issued));equal(sum(r["Accepted"] for r in result),acc(issued))
            for r in result:
                group=[x for x in issued if (x["AdmissionPeriodID"],x["MajorID"],x["MeritScholarshipID"])==(r["AdmissionPeriodID"],r["MajorID"],r["MeritScholarshipID"])]
                equal(r["OffersIssued"],len(group))
                for col,status in (("Accepted","Accepted"),("Declined","Declined"),("Expired","Expired"),("Pending","Issued")):equal(r[col],sum(x["OfferStatus"]==status for x in group))
                equal(r["AcceptancePct"],pct(acc(group),len(group)))
        elif idx==6:
            equal(sum(r["ApprovedOffers"] for r in result),len(approved));equal(sum(r["AcceptedOffers"] for r in result),acc(approved))
            for r in result:
                group=[x for x in approved if (x["AdmissionPeriodID"],x["MeritScholarshipID"],x["ApprovedDiscountPercent"])==(r["AdmissionPeriodID"],r["MeritScholarshipID"],r["TuitionCoveragePct"])]
                equal(r["ApprovedOffers"],len(group));equal(r["AcceptedOffers"],acc(group))
                den=sum(x["AdmissionPeriodID"]==r["AdmissionPeriodID"] for x in approved);equal(r["ShareOfApprovalsPct"],pct(r["ApprovedOffers"],den))
        elif idx==7:
            base=s.q("SELECT SlotAllocationID,AdmissionPeriodID,CollegeID,ScholarshipID,MaxSlots FROM scholarship_slot")
            if filtered:base=[r for r in base if (r["AdmissionPeriodID"],r["CollegeID"])==(3,2)]
            equal(len(result),len(base))
            for r in result:
                b=next(b for b in base if all(b[k]==r[k] for k in ("AdmissionPeriodID","CollegeID","ScholarshipID")))
                equal(r["MaxSlots"],b["MaxSlots"])
                for c,status in (("ReservedSlots","Issued"),("ConsumedSlots","Accepted")):
                    equal(r[c],s.s("SELECT COUNT(*) FROM award_slot l JOIN scholarship_award w USING(ScholarshipAwardID) JOIN admission_offer o USING(OfferID) WHERE SlotAllocationID=%s AND OfferStatus=%s",b["SlotAllocationID"],status))
                equal(r["AvailableSlots"],r["MaxSlots"]-r["ReservedSlots"]-r["ConsumedSlots"])
                equal(r["CommittedPct"],pct(r["ReservedSlots"]+r["ConsumedSlots"],r["MaxSlots"]))
                equal(r["UsedPct"],pct(r["ConsumedSlots"],r["MaxSlots"]))
        check(all(not any(k in r for k in ("Email","ApplicantName","IdentityNumberEncrypted","PasswordHash")) for r in result),"sensitive report field")
for i in range(1,8):
    test(f"R{i:02}","FR09,BR28,NFR07",f"08_reporting.sql query {i}","Run original report SQL with all data and period/college/major/date filters","Independent base-cohort totals, applicable rates and groups match")(lambda s,i=i:verify_report(s,i))

@test("P01","BR01,FR01","sp_create_account;sec_register","Register applicant, reject malformed/duplicate requests","Matching subtype and no duplicate")
def register(s):
    u,email=s.user()
    denied(lambda:call(s.a,"sec_register","Synthetic",email,s.hash()),(1062,))
    denied(lambda:call(s.a,"sec_register","Synthetic","bad@phase3.invalid","plaintext"))
    denied(lambda:call(s.o,"sp_create_account",u,"Administrator","Synthetic","new@phase3.invalid",s.hash(),"P3"))
    new=call(s.o,"sp_create_account",s.admin,"Administrator","P3 admin",f"staff-{s.tag}@phase3.invalid",s.hash(),s.tag)[0][0]["UserID"]
    equal(s.s("SELECT COUNT(*) FROM administrator WHERE UserID=%s",new),1)
@test("P02","BR02,BR09,BR26,FR06","sp_create_application;TR01","Draft creation, history, duplicate intake","One profile and one initial history; duplicate denied")
def create_application(s):
    u,a,_=s.draft()
    equal(s.status(a),"Draft");equal(s.s("SELECT COUNT(*) FROM profile_version WHERE ApplicationID=%s",a),1)
    equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s AND OldStatus IS NULL AND NewStatus='Draft' AND ChangedBy=%s",a,u),1)
    denied(lambda:call(s.a,"sp_create_application",u,s.period),(1062,))
@test("P03A","BR03,BR08-10,FR06","sp_submit_application","Reject closed intake even for complete application","Draft/history unchanged")
def submit_closed(s):
    u,a,_=s.filled();h=s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a)
    denied(lambda:call(s.a,"sp_submit_application",u,a));equal(s.status(a),"Draft");equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a),h)
@test("P03B","BR03,BR05,BR08-10","sp_submit_application","Open admission window (actual or explicitly simulated); missing CV and valid submit","Missing CV denied; complete application submitted and assigned")
def submit_open(s):
    with s.open_submission_window() as (period,today):
        u,a,_=s.filled(period)
        before=s.q("SELECT * FROM application WHERE ApplicationID=%s",a)
        history=s.q("SELECT * FROM application_status_history WHERE ApplicationID=%s",a)
        s.x("DELETE FROM supporting_document WHERE ApplicationID=%s AND DocumentType='CV'",a)
        denied(lambda:call(s.a,"sp_submit_application",u,a),message="Exactly one CV")
        equal(s.q("SELECT * FROM application WHERE ApplicationID=%s",a),before)
        equal(s.q("SELECT * FROM application_status_history WHERE ApplicationID=%s",a),history)
        s.x("INSERT INTO supporting_document(ApplicationID,DocumentType,FileReference) VALUES(%s,'CV',%s)",a,f"phase3/{s.tag}/{a}/newcv")
        call(s.a,"sp_submit_application",u,a);equal(s.status(a),"Submitted")
        equal(s.s("SELECT COUNT(*) FROM application WHERE ApplicationID=%s AND AssignedAdminID IS NOT NULL AND DATE(SubmittedAt)=%s",a,today),1)
        equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s AND NewStatus='Submitted'",a),1)
@test("P03C","BR03,BR05,BR08-10","sp_submit_application","Test missing identity, excessive essay, nonconsecutive rank and missing mandatory documents","Every invalid submission remains Draft; no history side effects")
def submit_negative(s):
    u,a,_=s.filled()
    s.x("UPDATE applicant SET IdentityNumberEncrypted=NULL,IdentityNumberIV=NULL,IdentityNumberMAC=NULL,IdentityNumberLookupHMAC=NULL WHERE UserID=%s",u)
    denied(lambda:call(s.a,"sp_submit_application",u,a),message="protected identification");s.bundle(u,a)
    s.x("UPDATE profile_version SET PersonalEssay=%s WHERE ApplicationID=%s","word "*401,a)
    denied(lambda:call(s.a,"sp_submit_application",u,a),message="Essay exceeds")
    s.x("UPDATE profile_version SET PersonalEssay=%s WHERE ApplicationID=%s",("word "*400).strip(),a)
    old=s.s("SELECT Status FROM admission_period WHERE AdmissionPeriodID=%s",s.period)
    s.x("UPDATE admission_period SET Status='Open' WHERE AdmissionPeriodID=%s",s.period)
    try:
        s.x("UPDATE application_preference SET PreferenceRank=3 WHERE ApplicationID=%s",a)
        denied(lambda:call(s.a,"sp_submit_application",u,a),message="Rank 1 to 3")
        s.x("UPDATE application_preference SET PreferenceRank=1 WHERE ApplicationID=%s",a)
        s.x("DELETE FROM supporting_document WHERE ApplicationID=%s AND DocumentType='IdentityDocument'",a)
        denied(lambda:call(s.a,"sp_submit_application",u,a),message="Exactly one CV")
        s.x("INSERT INTO supporting_document(ApplicationID,DocumentType,FileReference) VALUES(%s,'IdentityDocument',%s)",a,"phase3/"+uuid.uuid4().hex)
        # The historical period is Open but not within today's actual window.
        today=s.s("SELECT DATE(SYSDATE())")
        opening=s.s("SELECT OpeningDate FROM admission_period WHERE AdmissionPeriodID=%s",s.period)
        closing=s.s("SELECT ClosingDate FROM admission_period WHERE AdmissionPeriodID=%s",s.period)
        if not opening<=today<=closing:denied(lambda:call(s.a,"sp_submit_application",u,a))
        equal(s.status(a),"Draft")
        equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a),1)
    finally:s.x("UPDATE admission_period SET Status=%s WHERE AdmissionPeriodID=%s",old,s.period)

WINDOW_DATES=[("2023-10-15","2024-2025"),("2024-08-15","2024-2025"),("2024-08-16",None),("2024-10-15","2025-2026"),
    ("2025-08-15","2025-2026"),("2025-10-15","2026-2027"),("2026-08-15","2026-2027"),("2026-10-14",None),
    ("2026-10-15","2027-2028"),("2026-12-31","2027-2028"),("2027-08-15","2027-2028"),("2027-08-16",None)]
@test("P03D","BR08,FR03,FR06","sp_submit_application, sec_applicant_catalogue","Twelve boundary dates under the scoped session clock","Only the intake containing the date is Open; it alone accepts the submission")
def window_dates(s):
    if not s.simulate_open_window:raise Skip("use --simulate-open-window on a disposable server started with --sysdate-is-now")
    equal(s.s("SELECT @@GLOBAL.log_bin"),0,"Simulated clock requires --skip-log-bin on the disposable instance")
    periods=s.q("SELECT AdmissionPeriodID,AcademicYear,Status FROM admission_period WHERE AdmissionPeriodID<=4 ORDER BY 1")
    try:
        # Dates alone must decide: no period carries a staff closure during this check.
        s.x("UPDATE admission_period SET Status='Planned' WHERE AdmissionPeriodID<=4")
        for day,expected in WINDOW_DATES:
            for clock in ("00:00:00","23:59:59"):
                epoch=int(dt.datetime.fromisoformat(f"{day}T{clock}+07:00").timestamp())
                for c in (s.o,s.a,s.d):
                    query(c,"SET SESSION timestamp=%s",(epoch,))
                    equal(str(scalar(c,"SELECT DATE(SYSDATE())")),day,"Session clock ineffective; start disposable mysqld with --sysdate-is-now")
                for p in periods:
                    u,a,_=s.filled(p["AdmissionPeriodID"])
                    shown=next(r for rs in call(s.a,"sec_applicant_catalogue",u) for r in rs if r.get("AcademicYear")==p["AcademicYear"])
                    equal(shown["Status"]=="Open",p["AcademicYear"]==expected,f"{day} {p['AcademicYear']} status")
                    if p["AcademicYear"]==expected:
                        call(s.a,"sp_submit_application",u,a);equal(s.status(a),"Submitted")
                    else:
                        denied(lambda:call(s.a,"sp_submit_application",u,a),message="intake closed");equal(s.status(a),"Draft")
    finally:
        for c in (s.o,s.a,s.d):query(c,"SET SESSION timestamp=DEFAULT")
        for p in periods:s.x("UPDATE admission_period SET Status=%s WHERE AdmissionPeriodID=%s",p["Status"],p["AdmissionPeriodID"])

@test("P04","BR04,BR11,BR26","sp_withdraw_application","Owner withdraws draft; wrong owner/repeat denied","Withdrawn terminal and one transition")
def withdraw(s):
    u,a,_=s.draft();other,_=s.user()
    denied(lambda:call(s.a,"sp_withdraw_application",other,a))
    call(s.a,"sp_withdraw_application",u,a);equal(s.status(a),"Withdrawn")
    denied(lambda:call(s.a,"sp_withdraw_application",u,a));equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a),2)
@test("P05","BR11,BR12","sp_start_review","Wrong assignee denied; assigned starts review","UnderReview, audit row once")
def review(s):
    u,a=s.submitted();denied(lambda:call(s.d,"sp_start_review",s.other,a))
    equal(s.status(a),"Submitted");call(s.d,"sp_start_review",s.admin,a);equal(s.status(a),"UnderReview")
    denied(lambda:call(s.d,"sp_start_review",s.admin,a))
@test("P06","BR05,BR06,BR12,FR10","sp_verify_document","Invalid reviewer/rejection reason; verify mandatory document","Correct actor/time, repeat denied")
def verify_doc(s):
    _,a=s.submitted();doc=s.s("SELECT MIN(DocumentID) FROM supporting_document WHERE ApplicationID=%s",a)
    denied(lambda:call(s.d,"sp_verify_document",s.other,a,doc,"Verified",None))
    denied(lambda:call(s.d,"sp_verify_document",s.admin,a,doc,"Rejected",None))
    call(s.d,"sp_verify_document",s.admin,a,doc,"Verified",None)
    equal(s.s("SELECT COUNT(*) FROM supporting_document WHERE DocumentID=%s AND VerificationStatus='Verified' AND VerifiedBy=%s AND VerifiedAt IS NOT NULL",doc,s.admin),1)
    denied(lambda:call(s.d,"sp_verify_document",s.admin,a,doc,"Verified",None))
@test("P07","BR05,BR06,BR12","sp_verify_reference","Reference Pending blocks interview; verify by assignee","Correct verification and actor")
def verify_ref(s):
    _,a=s.submitted(True);call(s.d,"sp_start_review",s.admin,a)
    ref=s.s("SELECT MIN(ReferenceID) FROM applicant_reference WHERE ApplicationID=%s",a)
    for d in s.q("SELECT DocumentID FROM supporting_document WHERE ApplicationID=%s",a):call(s.d,"sp_verify_document",s.admin,a,d["DocumentID"],"Verified",None)
    future=s.s("SELECT DATE_ADD(SYSDATE(),INTERVAL 1 DAY)")
    denied(lambda:call(s.d,"sp_schedule_interview",s.admin,a,future));equal(s.status(a),"UnderReview")
    denied(lambda:call(s.d,"sp_verify_reference",s.other,a,ref,"Verified",None))
    call(s.d,"sp_verify_reference",s.admin,a,ref,"Verified",None)
    equal(s.s("SELECT COUNT(*) FROM applicant_reference WHERE ReferenceID=%s AND VerificationStatus='Verified' AND VerifiedBy=%s",ref,s.admin),1)
@test("P08","BR11,BR26","sp_reject_application","Reject with reason while reviewing; cannot reject approved","Audit reason; approved remains")
def reject(s):
    _,a=s.ready();denied(lambda:call(s.d,"sp_reject_application",s.admin,a,""))
    call(s.d,"sp_reject_application",s.admin,a,"Synthetic reason");equal(s.status(a),"Rejected")
    equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s AND NewStatus='Rejected' AND DecisionReason='Synthetic reason'",a),1)
    _,b=s.passed();o=s.approve(b);denied(lambda:call(s.d,"sp_reject_application",s.admin,b,"Synthetic reason"));equal(s.offerstatus(o),"Approved");equal(s.status(b),"Interview")
@test("P09","BR05,BR06,BR11","sp_schedule_interview","Mandatory evidence and date checks; no optional reference required","Single scheduled interview; future outcome cannot be recorded")
def schedule(s):
    _,a=s.submitted();call(s.d,"sp_start_review",s.admin,a);future=s.s("SELECT DATE_ADD(SYSDATE(),INTERVAL 1 DAY)")
    denied(lambda:call(s.d,"sp_schedule_interview",s.admin,a,future))
    for d in s.q("SELECT DocumentID FROM supporting_document WHERE ApplicationID=%s",a):call(s.d,"sp_verify_document",s.admin,a,d["DocumentID"],"Verified",None)
    denied(lambda:call(s.d,"sp_schedule_interview",s.admin,a,s.s("SELECT DATE_SUB(SYSDATE(),INTERVAL 1 DAY)")))
    call(s.d,"sp_schedule_interview",s.admin,a,future);equal(s.status(a),"Interview");equal(s.s("SELECT COUNT(*) FROM interview WHERE ApplicationID=%s",a),1)
    denied(lambda:call(s.d,"sp_record_interview_result",s.admin,a,"Pass"))
@test("P10","BR11,BR12","sp_record_interview_result","Two existing Waitlist cases transition to Pass and Fail","Same interview IDs; failure rejects; repeat denied")
def waitlist(s):
    cases=s.q("SELECT i.InterviewID,i.ApplicationID,a.AssignedAdminID FROM interview i JOIN application a USING(ApplicationID) WHERE Outcome='Waitlist' AND Status='Interview' AND ScheduledFor<=SYSDATE() ORDER BY InterviewID LIMIT 2")
    if len(cases)<2:raise Skip("not enough due waitlist fixtures")
    for r,outcome in zip(cases,("Pass","Fail")):
        a=r["ApplicationID"];actor=r["AssignedAdminID"]
        call(s.d,"sp_record_interview_result",actor,a,outcome)
        equal(s.q("SELECT InterviewID,Outcome,RecordedBy FROM interview WHERE ApplicationID=%s",a),[{"InterviewID":r["InterviewID"],"Outcome":outcome,"RecordedBy":actor}])
        equal(s.status(a),"Interview" if outcome=="Pass" else "Rejected")
        denied(lambda:call(s.d,"sp_record_interview_result",actor,a,"Waitlist"))
@test("P11","BR21,BR23,BR24","sp_set_slot_capacity","Capacity creation, zero, negative and below commitments","Nonnegative capacity and no reduction below commitments")
def slot_capacity(s):
    sid,slot=s.limited(0)
    denied(lambda:call(s.d,"sp_set_slot_capacity",s.admin,s.college,sid,s.period,-1));equal(s.s("SELECT MaxSlots FROM scholarship_slot WHERE SlotAllocationID=%s",slot),0)
    call(s.d,"sp_set_slot_capacity",s.admin,s.college,sid,s.period,1)
    _,a=s.passed();o=s.approve(a,[sid]);call(s.d,"sp_issue_offer",s.admin,o)
    denied(lambda:call(s.d,"sp_set_slot_capacity",s.admin,s.college,sid,s.period,0));equal(s.commitments(slot),1)
@test("P12","BR13-20,BR24","sp_approve_offer","Unconfirmed, invalid component, duplicate merit and fallback approval","No partial offer on failure; one 35% approval without reservation")
def approval(s):
    _,a=s.passed();p=s.s("SELECT PreferenceID FROM application_preference WHERE ApplicationID=%s",a)
    denied(lambda:call(s.d,"sp_approve_offer",s.admin,a,p,"[]",0))
    denied(lambda:call(s.d,"sp_approve_offer",s.admin,a,p,"[2147483647]",1))
    equal(s.s("SELECT COUNT(*) FROM admission_offer WHERE ApplicationID=%s",a),0)
    o=s.approve(a);equal(s.s("SELECT ApprovedDiscountPercent FROM admission_offer WHERE OfferID=%s",o),35)
    equal(s.s("SELECT COUNT(*) FROM scholarship_award WHERE OfferID=%s",o),0)
    before=s.q("SELECT * FROM admission_offer WHERE ApplicationID=%s",a)
    awards=s.q("SELECT * FROM scholarship_award WHERE OfferID=%s",o)
    history=s.q("SELECT * FROM application_status_history WHERE ApplicationID=%s",a)
    state=s.status(a)
    denied(lambda:call(s.d,"sp_approve_offer",s.admin,a,p,"[]",1),(1062,))
    equal(s.q("SELECT * FROM admission_offer WHERE ApplicationID=%s",a),before)
    equal(s.q("SELECT * FROM scholarship_award WHERE OfferID=%s",o),awards)
    equal(s.q("SELECT * FROM application_status_history WHERE ApplicationID=%s",a),history)
    equal(s.status(a),state)
@test("P13","BR20-24","sp_issue_offer","Wrong actor, insufficient slot, then successful issue","No partial allocation; deadline exactly 14 days; status Offered")
def issue(s):
    sid,slot=s.limited(0);_,a=s.passed();o=s.approve(a,[sid])
    denied(lambda:call(s.d,"sp_issue_offer",s.other,o));denied(lambda:call(s.d,"sp_issue_offer",s.admin,o))
    equal(s.status(a),"Interview");equal(s.offerstatus(o),"Approved")
    equal(s.s("SELECT COUNT(*) FROM award_slot l JOIN scholarship_award w USING(ScholarshipAwardID) WHERE OfferID=%s",o),0)
    call(s.d,"sp_set_slot_capacity",s.admin,s.college,sid,s.period,1)
    call(s.d,"sp_issue_offer",s.admin,o);equal(s.offerstatus(o),"Issued");equal(s.status(a),"Offered");equal(s.commitments(slot),1)
    equal(s.s("SELECT TIMESTAMPDIFF(DAY,IssuedAt,ResponseDeadline) FROM admission_offer WHERE OfferID=%s",o),14)
    denied(lambda:call(s.d,"sp_issue_offer",s.admin,o))
@test("P14","BR22,BR23","sp_respond_to_offer","Accept and decline limited awards; unauthorized/repeat responses","Accept consumes; decline releases; exactly one response")
def respond(s):
    sid,slot=s.limited(2)
    for action,outcome,n in (("Accept","Accepted",1),("Decline","Declined",1)):
        u,a=s.passed();o=s.approve(a,[sid]);call(s.d,"sp_issue_offer",s.admin,o)
        denied(lambda:call(s.a,"sp_respond_to_offer",s.admin,o,action))
        call(s.a,"sp_respond_to_offer",u,o,action);equal(s.offerstatus(o),outcome);equal(s.commitments(slot),n)
        equal(s.s("SELECT RespondedBy FROM admission_offer WHERE OfferID=%s",o),u)
        denied(lambda:call(s.a,"sp_respond_to_offer",u,o,action))
@test("P15","BR22-24","sp_expire_offers","Expired deadline denies response and worker expires, repeat safe","Expired with timestamp; reservation released")
def expire(s):
    u,a=s.passed();sid,slot=s.limited(1);o=s.approve(a,[sid]);call(s.d,"sp_issue_offer",s.admin,o)
    # Owner-only backdated offer fixture (there is no offer update trigger).
    s.x("UPDATE admission_offer SET ApprovedAt=DATE_SUB(SYSDATE(),INTERVAL 16 DAY),IssuedAt=DATE_SUB(SYSDATE(),INTERVAL 15 DAY),ResponseDeadline=DATE_SUB(SYSDATE(),INTERVAL 1 DAY) WHERE OfferID=%s",o)
    denied(lambda:call(s.a,"sp_respond_to_offer",u,o,"Accept"))
    call(s.worker,"sp_expire_offers");equal(s.offerstatus(o),"Expired");equal(s.commitments(slot),0)
    equal(s.s("SELECT COUNT(*) FROM admission_offer WHERE OfferID=%s AND ExpiredAt>=ResponseDeadline AND RespondedAt IS NULL",o),1)
    call(s.worker,"sp_expire_offers");equal(s.offerstatus(o),"Expired")
@test("P16","BR25","sp_apply_discount","Apply only after acceptance and only once","Correct actor/time; no duplicate application")
def discount(s):
    u,a=s.passed();o=s.approve(a);call(s.d,"sp_issue_offer",s.admin,o)
    denied(lambda:call(s.d,"sp_apply_discount",s.admin,o))
    call(s.a,"sp_respond_to_offer",u,o,"Accept");call(s.d,"sp_apply_discount",s.admin,o)
    equal(s.s("SELECT COUNT(*) FROM admission_offer WHERE OfferID=%s AND DiscountAppliedBy=%s AND DiscountAppliedAt IS NOT NULL",o,s.admin),1)
    denied(lambda:call(s.d,"sp_apply_discount",s.admin,o))
@test("P17","BR12,BR26","sp_reassign_application","Reassign before final, no fake status transition; block after Pass","New assignee, unchanged history count")
def reassign(s):
    _,a=s.submitted();h=s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a)
    call(s.d,"sp_reassign_application",s.admin,a,s.other);equal(s.s("SELECT AssignedAdminID FROM application WHERE ApplicationID=%s",a),s.other)
    equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a),h)
    _,b=s.passed();denied(lambda:call(s.d,"sp_reassign_application",s.admin,b,s.other))
@test("P18","BR02-06,FR02","sp_draft_write","Controlled JSON profile write and wrong-owner write","Saved field; unauthorized unchanged")
def draft_write(s):
    u,a,_=s.draft();payload=json.dumps({"PreferredName":"Synthetic P3","Gender":"Female","PhoneNumber":"000"})
    denied(lambda:call(s.a,"sp_draft_write",s.admin,a,"profile_version","Save",None,None,payload))
    call(s.a,"sp_draft_write",u,a,"profile_version","Save",None,None,payload)
    equal(s.s("SELECT PreferredName FROM profile_version WHERE ApplicationID=%s",a),"Synthetic P3")
@test("P19","BR09,BR24","sp_set_preferences","Rank list then duplicate/invalid list after delete","Rollback preserves original preferences")
def preferences(s):
    u,a,_=s.draft();call(s.a,"sp_set_preferences",u,a,json.dumps([s.major]))
    before=s.q("SELECT MajorID,PreferenceRank FROM application_preference WHERE ApplicationID=%s",a)
    denied(lambda:call(s.a,"sp_set_preferences",u,a,json.dumps([s.major,s.major])),(1062,1644))
    equal(s.q("SELECT MajorID,PreferenceRank FROM application_preference WHERE ApplicationID=%s",a),before)
@test("P20","BR02,BR06","sp_copy_prior_profile","Copy own earlier submitted snapshot to new intake","New profile copied; old profile unchanged; no verified files copied")
def copy_profile(s):
    u,a=s.submitted();later=s.s("SELECT AdmissionPeriodID FROM admission_period WHERE AcademicYear='2026-2027'")
    b=call(s.a,"sp_create_application",u,later)[0][0]["ApplicationID"]
    before=s.q("SELECT * FROM profile_version WHERE ApplicationID=%s",a)
    call(s.a,"sp_copy_prior_profile",u,a,b)
    equal(s.s("SELECT PhoneNumber FROM profile_version WHERE ApplicationID=%s",b),before[0]["PhoneNumber"])
    equal(s.q("SELECT * FROM profile_version WHERE ApplicationID=%s",a),before)
    equal(s.s("SELECT COUNT(*) FROM supporting_document WHERE ApplicationID=%s",b),0)
    denied(lambda:call(s.a,"sp_copy_prior_profile",u,a,b))
@test("P21","BR07,FR03","sp_save_college","Create and update college, deny non-admin actor","Persist new display name")
def college(s):
    cid=call(s.d,"sp_save_college",s.admin,None,"P3 college "+s.tag)[0][0]["CollegeID"]
    call(s.d,"sp_save_college",s.admin,cid,"P3 renamed "+s.tag)
    equal(s.s("SELECT CollegeName FROM college WHERE CollegeID=%s",cid),"P3 renamed "+s.tag)
    denied(lambda:call(s.d,"sp_save_college",2147483647,cid,"Denied"))
@test("P22","BR07,FR03","sp_save_major","Create active major; change status; invalid college FK","Persist status; invalid parent denied")
def major(s):
    m=call(s.d,"sp_save_major",s.admin,None,s.college,"P3 major "+s.tag,"Active")[0][0]["MajorID"]
    call(s.d,"sp_save_major",s.admin,m,s.college,"P3 major "+s.tag,"Inactive")
    equal(s.s("SELECT Status FROM major WHERE MajorID=%s",m),"Inactive")
    denied(lambda:call(s.d,"sp_save_major",s.admin,m,-1,"P3 major "+s.tag,"Inactive"),(1452,))
@test("P23","BR08,FR03","sp_save_admission_period","Create annual period and reject invalid year","Exact Oct 15 (preceding year)/Aug 15 dates")
def period(s):
    yr=2090
    p=call(s.d,"sp_save_admission_period",s.admin,None,f"{yr}-{yr+1}","Planned")[0][0]["AdmissionPeriodID"]
    equal(s.q("SELECT OpeningDate,ClosingDate FROM admission_period WHERE AdmissionPeriodID=%s",p),[{"OpeningDate":dt.date(yr-1,10,15),"ClosingDate":dt.date(yr,8,15)}])
    denied(lambda:call(s.d,"sp_save_admission_period",s.admin,p,"2090-2092","Open"))
@test("P24","BR07,BR09","sp_set_period_major","Add/remove unused major from test intake; protect submitted intake","Membership changes only where permitted")
def period_major(s):
    p=s.s("SELECT AdmissionPeriodID FROM admission_period WHERE AcademicYear='2090-2091'")
    call(s.d,"sp_set_period_major",s.admin,p,s.major,1)
    equal(s.s("SELECT COUNT(*) FROM admission_period_major WHERE AdmissionPeriodID=%s AND MajorID=%s",p,s.major),1)
    call(s.d,"sp_set_period_major",s.admin,p,s.major,0)
    equal(s.s("SELECT COUNT(*) FROM admission_period_major WHERE AdmissionPeriodID=%s AND MajorID=%s",p,s.major),0)
    denied(lambda:call(s.d,"sp_set_period_major",s.admin,s.period,s.major,0))
@test("P25","BR03,BR27","sp_save_high_school","Create school and reject invalid boolean","Saved school; no invalid classification")
def school(s):
    h=call(s.d,"sp_save_high_school",s.admin,None,"P3 school "+s.tag,"Vietnam","Hanoi",0)[0][0]["HighSchoolID"]
    equal(s.s("SELECT IsVinschool FROM high_school WHERE HighSchoolID=%s",h),0)
    denied(lambda:call(s.d,"sp_save_high_school",s.admin,h,"P3 school","Vietnam","Hanoi",2))
@test("P26","BR13,BR14,FR04","sp_save_scholarship","Create independently named RuleCode catalogue configuration","RuleCode and rate persist; invalid rate denied")
def scholarship(s):
    sid,_=s.limited(1);equal(s.s("SELECT RuleCode FROM scholarship WHERE ScholarshipID=%s",sid),"DisciplinesHonor")
    denied(lambda:call(s.d,"sp_save_scholarship",s.admin,None,"Invalid "+s.tag,"DisciplinesHonor",101,"AllMajors","Invalid","Limited","Active","[]"))
@test("P27","BR29,BR30,FR01","sp_set_account_status","Suspend and deactivate account; revoke outstanding token","Login and own case access blocked; event appended")
def account_status(s):
    u,a,email=s.draft();token=secrets.token_bytes(32);call(s.auth,"sec_request_reset",email,token)
    call(s.auth,"sp_set_account_status",s.admin,u,"Suspended")
    equal(s.s("SELECT AccountStatus FROM `user` WHERE UserID=%s",u),"Suspended")
    equal(s.s("SELECT COUNT(*) FROM password_reset_token WHERE UserID=%s AND UsedAt IS NULL",u),0)
    equal(call(s.auth,"sec_login_lookup",email)[0],[])
    denied(lambda:call(s.a,"sp_withdraw_application",u,a))
    call(s.auth,"sp_set_account_status",s.admin,u,"Deactivated")
    equal(s.s("SELECT AccountStatus FROM `user` WHERE UserID=%s",u),"Deactivated")
    equal(s.s("SELECT COUNT(*) FROM security_event_log WHERE EventType='ACCOUNT_STATUS_CHANGE' AND TargetResource=%s",f"User:{u}"),2)

    # An administrator with open cases must hand them over first; otherwise nobody could act on them.
    _,case=s.submitted();staff=s.s("SELECT AssignedAdminID FROM application WHERE ApplicationID=%s",case)
    denied(lambda:call(s.auth,"sp_set_account_status",s.other,staff,"Deactivated"),message="open cases")
    equal(s.s("SELECT AccountStatus FROM `user` WHERE UserID=%s",staff),"Active")
    free=call(s.auth,"sec_create_admin",s.admin,"P3 free",f"free-{s.tag}@phase3.invalid",s.hash(),"F"+s.tag)[0][0]["UserID"]
    call(s.auth,"sp_set_account_status",s.admin,free,"Deactivated")
    equal(s.s("SELECT AccountStatus FROM `user` WHERE UserID=%s",free),"Deactivated")
@test("P28","BR11,BR19,FR08","sp_cancel_approval","Cancel an approval blocked by a full slot; wrong actor and issued offer denied","Offer and awards removed, event logged; case can be approved again or rejected")
def cancel_approval(s):
    sid,slot=s.limited(0);_,a=s.passed();o=s.approve(a,[sid])
    denied(lambda:call(s.d,"sp_issue_offer",s.admin,o))
    denied(lambda:call(s.d,"sp_cancel_approval",s.other,o),message="Unauthorized");equal(s.offerstatus(o),"Approved")
    call(s.d,"sp_cancel_approval",s.admin,o)
    equal(s.s("SELECT COUNT(*) FROM admission_offer WHERE ApplicationID=%s",a),0)
    equal(s.s("SELECT COUNT(*) FROM scholarship_award WHERE OfferID=%s",o),0);equal(s.status(a),"Interview")
    equal(s.s("SELECT COUNT(*) FROM security_event_log WHERE EventType='OFFER_APPROVAL_CANCELLED' AND UserID=%s AND TargetResource=%s",s.admin,f"Application:{a}"),1)
    again=s.approve(a);call(s.d,"sp_issue_offer",s.admin,again)
    denied(lambda:call(s.d,"sp_cancel_approval",s.admin,again));equal(s.offerstatus(again),"Issued")
    _,b=s.passed();call(s.d,"sp_cancel_approval",s.admin,s.approve(b));call(s.d,"sp_reject_application",s.admin,b,"Synthetic reason");equal(s.status(b),"Rejected")
@test("P29","BR03,NFR05","sp_draft_write","Values outside the allowed lists","Validation error, no open transaction or lock, draft unchanged")
def draft_enums(s):
    u,a,_=s.draft()
    for entity,op,data in (("profile_version","Save",{"Gender":"X"}),("standardized_test_result","Create",{"TestName":"HSK 5","ScoreOrLevel":"5","ObtainedDate":"2026-01-01"}),
        ("award_and_honor","Create",{"AwardName":"A","IssuingOrganization":"B","ReceivedDate":"2026-01-01","AwardLevel":"X"}),("supporting_document","Create",{"DocumentType":"X","FileReference":"p3"})):
        denied(lambda:call(s.a,"sp_draft_write",u,a,entity,op,None,None,json.dumps(data)),message="allowed list")
        # Another connection can lock the row at once, so the failed call left no transaction behind.
        s.o.start_transaction();rows(s.o,"SELECT ApplicationID FROM application WHERE ApplicationID=%s FOR UPDATE NOWAIT",(a,));s.o.rollback()
    call(s.a,"sp_draft_write",u,a,"standardized_test_result","Create",None,None,json.dumps({"TestName":"IELTS","ScoreOrLevel":"7","ObtainedDate":"2026-01-01"}))
    equal(s.s("SELECT COUNT(*) FROM standardized_test_result WHERE ApplicationID=%s",a),1)

# Security procedure tests. Core helper routines are reached through the public wrappers
# and explicitly denied to runtime accounts; owner-level calls verify the helper itself.
@test("S01","BR04,FR01,FR06","sec_login_lookup;sec_session_status;sec_applicant_cases","Read correct login/session and own case scope","Only own applications, unknown login empty")
def scoped_applicant(s):
    u,a,email=s.draft()
    equal(call(s.auth,"sec_login_lookup",email)[0][0]["UserID"],u)
    equal(call(s.auth,"sec_login_lookup","missing@phase3.invalid")[0],[])
    equal(call(s.a,"sec_session_status",u)[0][0]["AccountStatus"],"Active")
    equal({r["ApplicationID"] for r in call(s.a,"sec_applicant_cases",u)[0]},{a})
    denied(lambda:call(s.a,"sec_login_lookup",email),(1370,))
@test("S02","BR02,BR04,NFR02","sec_save_identity;sec_applicant_identity;sec_admin_identity","Save randomized encrypted bundle, verify HMAC/digest before AES decrypt; deny wrong actor","Correct plaintext round-trip only after integrity check; own scoped access")
def crypto(s):
    u,a,_=s.draft();val,iv,cipher,mac,digest=s.bundle(u,a);keys={k:bytes.fromhex(v) for k,v in s.config["keys"].items()}
    r=call(s.a,"sec_applicant_identity",u,a)[0][0]
    equal(bytes(r["IdentityNumberEncrypted"]),cipher);equal(bytes(r["IdentityNumberIV"]),iv)
    equal(bytes(r["IdentityNumberMAC"]),mac)
    equal(s.s("SELECT IdentityNumberLookupHMAC FROM applicant WHERE UserID=%s",u),digest)
    check(hmac.compare_digest(hmac.digest(keys["mac"],u.to_bytes(8,"big")+iv+cipher,"sha256"),mac))
    check(not hmac.compare_digest(hmac.digest(keys["mac"],u.to_bytes(8,"big")+iv+cipher[:-1]+bytes([cipher[-1]^1]),"sha256"),mac))
    equal(bytes(s.s("SELECT AES_DECRYPT(%s,%s,%s)",cipher,keys["aes"],iv)),val)
    other,_=s.user();equal(call(s.a,"sec_applicant_identity",other,a)[0],[])
    denied(lambda:call(s.a,"sec_save_identity",other,a,cipher,iv,mac,digest))
    denied(lambda:call(s.a,"sec_save_identity",u,a,cipher,b"short",mac,digest))
    equal(call(s.d,"sec_admin_identity",s.admin,a)[0],[])
    # Independently validate a seed row using UserID, not ApplicationID.
    seed=s.q("SELECT UserID,IdentityNumberEncrypted,IdentityNumberIV,IdentityNumberMAC,IdentityNumberLookupHMAC FROM applicant WHERE UserID<100 AND IdentityNumberEncrypted IS NOT NULL LIMIT 1")[0]
    su=seed["UserID"];sv=f"SYN{su:09d}".encode();si=bytes(seed["IdentityNumberIV"]);sc=bytes(seed["IdentityNumberEncrypted"])
    check(hmac.compare_digest(hmac.digest(keys["mac"],su.to_bytes(8,"big")+si+sc,"sha256"),bytes(seed["IdentityNumberMAC"])),"seed MAC mismatch")
    check(hmac.compare_digest(hmac.digest(keys["lookup"],sv,"sha256"),bytes(seed["IdentityNumberLookupHMAC"])),"seed lookup mismatch")
    equal(bytes(s.s("SELECT AES_DECRYPT(%s,%s,%s)",sc,keys["aes"],si)),sv)
@test("S12","BR02,BR06","sec_save_identity","Later draft saves the same identity, then another one, after an earlier submission","Same number accepted with a fresh IV; a different number denied; stored identity unchanged")
def identity_lock(s):
    u,a=s.submitted();later=s.s("SELECT AdmissionPeriodID FROM admission_period WHERE AcademicYear='2026-2027'")
    b=call(s.a,"sp_create_application",u,later)[0][0]["ApplicationID"]
    s.bundle(u,b);before=s.q("SELECT * FROM applicant WHERE UserID=%s",u)
    denied(lambda:call(s.a,"sec_save_identity",u,b,secrets.token_bytes(16),secrets.token_bytes(16),secrets.token_bytes(32),secrets.token_bytes(32)),message="locked")
    equal(s.q("SELECT * FROM applicant WHERE UserID=%s",u),before)
@test("S13","FR01,BR01,BR30","sec_create_admin","Administrator creates an administrator; applicant actor, duplicate employee ID and other roles denied","Matching subtype, active sign-in, one event")
def create_admin(s):
    mail=f"new-{s.tag}@phase3.invalid"
    uid=call(s.auth,"sec_create_admin",s.admin,"P3 new admin",mail,s.hash(),"N"+s.tag)[0][0]["UserID"]
    equal(s.s("SELECT EmployeeID FROM administrator WHERE UserID=%s",uid),"N"+s.tag)
    equal(call(s.auth,"sec_login_lookup",mail)[0][0]["Role"],"Administrator")
    equal(s.s("SELECT COUNT(*) FROM security_event_log WHERE EventType='ADMIN_ACCOUNT_CREATED' AND UserID=%s AND TargetResource=%s",s.admin,f"User:{uid}"),1)
    u,_=s.user()
    denied(lambda:call(s.auth,"sec_create_admin",u,"X","x-"+mail,s.hash(),"X"+s.tag))
    denied(lambda:call(s.auth,"sec_create_admin",s.admin,"X","x-"+mail,s.hash(),"N"+s.tag),(1062,))
    equal(s.s("SELECT COUNT(*) FROM `user` WHERE Email=%s","x-"+mail),0)
    denied(lambda:call(s.d,"sec_create_admin",s.admin,"X","x-"+mail,s.hash(),"X"+s.tag),(1370,))
    call(s.auth,"sp_set_account_status",s.admin,uid,"Deactivated")
@test("S03","BR04,FR05,FR10","sec_admin_cases;sec_admin_queue;sec_admin_identity","Assigned admin scoped case and pending queue","Own assigned cases only; identity denied to other admin")
def admin_scope(s):
    u,a=s.submitted(True)
    cs=call(s.d,"sec_admin_cases",s.admin)[0];check(a in [r["ApplicationID"] for r in cs]);check(all(r["AssignedAdminID"]==s.admin for r in cs))
    q=call(s.d,"sec_admin_queue",s.admin)[0];check(a in [r["ApplicationID"] for r in q]);check(all(r["AssignedAdminID"]==s.admin for r in q))
    equal(call(s.d,"sec_admin_identity",s.other,a)[0],[]);equal(call(s.d,"sec_admin_identity",s.admin,a)[0][0]["UserID"],u)
@test("S04","BR04,BR28,FR05","sec_case_detail_core;sec_applicant_detail;sec_admin_detail","Detail wrapper and core authorization; approved offer hidden from applicant","Allowed detail sets, wrong actor denied, helper inaccessible")
def detail(s):
    u,a=s.passed();o=s.approve(a)
    ar=call(s.a,"sec_applicant_detail",u,a)
    check(ar[0][0]["ApplicationID"]==a);check(not any(r.get("OfferID")==o for batch in ar for r in batch))
    dr=call(s.d,"sec_admin_detail",s.admin,a);check(any(r.get("OfferID")==o for batch in dr for r in batch))
    core=call(s.o,"sec_case_detail_core",u,a,"Applicant");equal(core,ar)
    denied(lambda:call(s.d,"sec_admin_detail",s.other,a))
    denied(lambda:call(s.a,"sec_applicant_detail",s.admin,a))
    denied(lambda:call(s.a,"sec_case_detail_core",u,a,"Applicant"),(1370,))
@test("S05","BR04,BR28,NFR03","sec_admin_search","Search filter, injection-like name, invalid sort, waitlist scope","Search bound safely and only assigned records")
def search(s):
    args=[s.admin,None,None,None,None,None,None,None,None,None,None,"SubmittedAt","DESC"]
    rs=call(s.d,"sec_admin_search",*args)[0];check(rs and all(r["AssignedAdminID"]==s.admin for r in rs))
    args[1]="\' OR 1=1 --";equal(call(s.d,"sec_admin_search",*args)[0],[])
    args[1]=None;args[11]="Email; DROP TABLE x";denied(lambda:call(s.d,"sec_admin_search",*args),message="Invalid search filter or sort")
    args[11]="SubmittedAt";args[7]="Waitlist";rs=call(s.d,"sec_admin_search",*args)[0]
    check(all(r["Outcome"]=="Waitlist" and r["ApplicationStatus"]=="Interview" for r in rs))
@test("S06","BR04,FR03,FR04","sec_catalogue_core;sec_applicant_catalogue;sec_admin_catalogue","Catalogue role filtering and private helper denial","Applicant sees active majors only; admin sees scholarship data")
def catalogue(s):
    u,_=s.user()
    ar=call(s.a,"sec_applicant_catalogue",u);dr=call(s.d,"sec_admin_catalogue",s.admin)
    check(all(r["Status"]=="Active" for r in ar[1]));check(len(dr)>len(ar))
    equal(call(s.o,"sec_catalogue_core",u,"Applicant"),ar)
    denied(lambda:call(s.a,"sec_catalogue_core",u,"Applicant"),(1370,))
    denied(lambda:call(s.d,"sec_admin_catalogue",u))
@test("S07","BR29,BR30,FR13","sec_request_reset;sec_redeem_reset","Known/unknown request; single-use; expiry; other token invalidated","Token digest only, correct TTL, one reset event")
def reset(s):
    u,email=s.user();t1,t2,expired=(secrets.token_bytes(32) for _ in range(3))
    equal(call(s.auth,"sec_request_reset","missing@phase3.invalid",t1)[0][0]["DeliveryUserID"],None)
    equal(s.s("SELECT COUNT(*) FROM password_reset_token WHERE TokenHash=%s",t1),0)
    call(s.auth,"sec_request_reset",email,t1);call(s.auth,"sec_request_reset",email,t2)
    equal(s.s("SELECT TIMESTAMPDIFF(MINUTE,CreatedAt,ExpiresAt) FROM password_reset_token WHERE TokenHash=%s",t1),15)
    s.x("INSERT INTO password_reset_token(UserID,TokenHash,CreatedAt,ExpiresAt) VALUES(%s,%s,DATE_SUB(UTC_TIMESTAMP(),INTERVAL 20 MINUTE),DATE_SUB(UTC_TIMESTAMP(),INTERVAL 5 MINUTE))",u,expired)
    denied(lambda:call(s.auth,"sec_redeem_reset",expired,s.hash()))
    h=s.hash();call(s.auth,"sec_redeem_reset",t1,h)
    equal(s.s("SELECT PasswordHash FROM `user` WHERE UserID=%s",u),h)
    equal(s.s("SELECT COUNT(*) FROM password_reset_token WHERE UserID=%s AND UsedAt IS NULL",u),0)
    denied(lambda:call(s.auth,"sec_redeem_reset",t1,s.hash()));denied(lambda:call(s.auth,"sec_redeem_reset",t2,s.hash()))
    equal(s.s("SELECT COUNT(*) FROM security_event_log WHERE UserID=%s AND EventType='PASSWORD_RESET_SUCCESS'",u),1)
@test("S08","BR29,BR30","sec_change_password","Change with correct old hash; reject incorrect; outstanding reset removed","Password change and one audit event")
def change_password(s):
    u,email=s.user();token=secrets.token_bytes(32);call(s.auth,"sec_request_reset",email,token)
    old=s.s("SELECT PasswordHash FROM `user` WHERE UserID=%s",u);new=s.hash()
    denied(lambda:call(s.auth,"sec_change_password",u,s.hash(),new));equal(s.s("SELECT PasswordHash FROM `user` WHERE UserID=%s",u),old)
    call(s.auth,"sec_change_password",u,old,new);equal(s.s("SELECT PasswordHash FROM `user` WHERE UserID=%s",u),new)
    equal(s.s("SELECT COUNT(*) FROM password_reset_token WHERE TokenHash=%s",token),0)
@test("S09","BR30,NFR10","sec_log_event;sec_security_events","Append safe event, reject invalid event, bound administrator reads","Event append only through auth, unsafe resource rejected")
def audit(s):
    u,_=s.user();call(s.auth,"sec_log_event",u,"LOGIN_FAILURE","Failure","Account","127.0.0.1")
    denied(lambda:call(s.auth,"sec_log_event",u,"LOGIN_FAILURE","Success","Account",None))
    denied(lambda:call(s.auth,"sec_log_event",u,"LOGIN_FAILURE","Failure","secret content",None))
    rs=call(s.auth,"sec_security_events",s.admin,u,dt.datetime(2000,1,1),dt.datetime(2100,1,1))[0]
    equal(sum(r["EventType"]=="LOGIN_FAILURE" for r in rs),1)
    denied(lambda:call(s.auth,"sec_security_events",u,u,dt.datetime(2000,1,1),dt.datetime(2100,1,1)))
@test("S10","NFR02,BR04,BR27,BR30","all six role grants","Actual connections deny direct base reads/writes and non-granted calls","Only owner can read base tables; runtime DML denied")
def grants(s):
    for role,c in s.db.items():
        if role=="owner":continue
        for table in ("user","applicant","application","admission_offer","security_event_log","password_reset_token","application_status_history"):
            denied(lambda c=c,t=table:query(c,"SELECT * FROM `"+t+"` LIMIT 0"),(1142,1143))
        # WHERE false makes an accidentally granted operation non-destructive.
        denied(lambda c=c:query(c,"UPDATE application SET Status=Status WHERE 1=0"),(1142,1143))
        denied(lambda c=c:query(c,"DELETE FROM security_event_log WHERE 1=0"),(1142,1143))
        if role!="reporting":denied(lambda c=c:query(c,"SELECT * FROM rpt_acceptance_rate LIMIT 0"),(1142,1143))
        if role!="worker":denied(lambda c=c:call(c,"sp_expire_offers"),(1370,))
    denied(lambda:call(s.report,"sec_login_lookup","missing@phase3.invalid"),(1370,))
    denied(lambda:call(s.a,"sp_approve_offer",0,0,0,"[]",0),(1370,))
    denied(lambda:call(s.d,"sp_withdraw_application",0,0),(1370,))

@test("S11","NFR02,BR04","07_security.sql grant inventory","Compare every explicit runtime grant to actual SHOW GRANTS on its real role connection","Exact procedure/select object grants; no role-level broad grants")
def grant_inventory(s):
    expected=collections.defaultdict(set)
    for op,obj,role in re.findall(r"GRANT (EXECUTE|SELECT) ON (?:PROCEDURE )?scholarlink\.([a-z_]+) TO 'scholarlink_([a-z]+)'@'localhost'",source("07_security.sql")):
        expected[role].add((op,obj))
    for role,c in s.db.items():
        if role=="owner":continue
        actual=set()
        for r in rows(c,"SHOW GRANTS"):
            grant=next(iter(r.values()))
            if grant.startswith("GRANT USAGE ON *.*"):continue
            m=re.fullmatch(r"GRANT (EXECUTE|SELECT) ON (?:PROCEDURE )?`?scholarlink`?\.`?([a-z_]+)`? TO .+",grant)
            check(m is not None,"unexpected broad or additional grant for "+role)
            actual.add(m.groups())
        equal(actual,expected[role],"grant set mismatch for "+role)

# Every trigger has a distinct case. P02/P04 also cover actual after-trigger effects.
@test("TR01","BR26","trg_application_after_insert","Create draft through actual procedure","One Draft history event with matching actor")
def tr01(s):
    u,a,_=s.draft();equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s AND OldStatus IS NULL AND NewStatus='Draft' AND ChangedBy=%s",a,u),1)
@test("TR02","BR26","trg_application_after_update","Withdraw draft, confirm history","One Draft to Withdrawn entry")
def tr02(s):
    u,a,_=s.draft();call(s.a,"sp_withdraw_application",u,a)
    equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s AND OldStatus='Draft' AND NewStatus='Withdrawn' AND ChangedBy=%s",a,u),1)
@test("TR03","BR10","trg_application_before_insert","Try inserting non-draft directly","Trigger rejects")
def tr03(s):
    u,_=s.user();denied(lambda:s.x("INSERT INTO application(ApplicantID,AdmissionPeriodID,LastChangedBy,Status) VALUES(%s,%s,%s,'Withdrawn')",u,s.period,u))
@test("TR04","BR11,BR12","trg_application_before_update","Try leap from Draft to Offered","Trigger rejects; Draft remains")
def tr04(s):
    u,a,_=s.draft();denied(lambda:s.x("UPDATE application SET Status='Offered' WHERE ApplicationID=%s",a));equal(s.status(a),"Draft")
# Derive explicit row inputs from seed data; each table's existing submitted row is valid
# under the original constraints. BEFORE triggers must reject INSERT/UPDATE/DELETE on
# this locked application before duplicate/foreign-key checking can succeed.
TRIPLE_TABLES=[
("profile_version",["ApplicationID"],None),
("guardian_version",["ApplicationID","GuardianID"],None),
("application_preference",["PreferenceID"],"PreferenceID"),
("academic_record",["AcademicRecordID"],"AcademicRecordID"),
("extracurricular_activity",["ActivityID"],"ActivityID"),
("award_and_honor",["AwardID"],"AwardID"),
("standardized_test_result",["TestResultID"],"TestResultID"),
("supporting_document",["DocumentID"],"DocumentID"),
("applicant_reference",["ReferenceID"],"ReferenceID"),
("academic_document",["AcademicRecordID","DocumentID"],None),
("activity_document",["ActivityID","DocumentID"],None),
("award_document",["AwardID","DocumentID"],None),
("test_result_document",["TestResultID","DocumentID"],None),
]
LINKS={"academic_document":("academic_record","AcademicRecordID"),"activity_document":("extracurricular_activity","ActivityID"),"award_document":("award_and_honor","AwardID"),"test_result_document":("standardized_test_result","TestResultID")}
def locked_row(s,table):
    join=(f"JOIN {LINKS[table][0]} r USING({LINKS[table][1]}) JOIN application a ON a.ApplicationID=r.ApplicationID" if table in LINKS else "JOIN application a ON a.ApplicationID=t.ApplicationID")
    r=s.q(f"SELECT t.* FROM `{table}` t {join} WHERE a.SubmittedAt IS NOT NULL LIMIT 1")
    if not r:raise Skip("no locked row for this trigger")
    return r[0]
for j,(table,pk,auto) in enumerate(TRIPLE_TABLES):
    for k,op in enumerate(("insert","update","delete")):
        def test_trigger(s,table=table,pk=pk,auto=auto,op=op):
            r=locked_row(s,table)
            condition=" AND ".join(f"`{key}`=%s" for key in pk);args=tuple(r[key] for key in pk)
            if op=="insert":
                data={k:v for k,v in r.items() if k!=auto}
                if table=="supporting_document":data["FileReference"]="phase3/locked/"+uuid.uuid4().hex
                sql="INSERT INTO `"+table+"` ("+",".join("`"+k+"`" for k in data)+") VALUES ("+",".join(["%s"]*len(data))+")"
                vals=tuple(data.values())
            elif op=="update":
                # For evidence verification triggers an invalid content edit is explicit.
                change={"supporting_document":"FileReference","applicant_reference":"FullName"}.get(table)
                if change:sql=f"UPDATE `{table}` SET `{change}`=%s WHERE "+condition;vals=("phase3 forbidden edit",)+args
                else:sql=f"UPDATE `{table}` SET `{pk[0]}`=`{pk[0]}` WHERE "+condition;vals=args
            else:sql=f"DELETE FROM `{table}` WHERE "+condition;vals=args
            s.o.start_transaction()
            try:
                denied(lambda:query(s.o,sql,vals))
                equal(rows(s.o,f"SELECT * FROM `{table}` WHERE "+condition,args),[r],"locked row changed")
            finally:s.o.rollback()
        test(f"TR{5+3*j+k:02}","BR02-06,BR27",f"trg_{table}_before_{op}",f"Owner direct {op.upper()} on submitted profile/evidence","Trigger error 1644; locked row unchanged")(test_trigger)
@test("TR44","BR02,BR06","trg_guardian_before_update","Change guardian type referenced by submitted version","Trigger rejects")
def tr44(s):
    g=s.s("SELECT g.GuardianID FROM guardian g JOIN guardian_version v USING(GuardianID) JOIN application a USING(ApplicationID) WHERE a.SubmittedAt IS NOT NULL LIMIT 1")
    denied(lambda:s.x("UPDATE guardian SET GuardianType=IF(GuardianType='Primary','Secondary','Primary') WHERE GuardianID=%s",g))
@test("TR45","BR07,BR27","trg_major_before_update","Move major referenced by submitted preference","Trigger rejects")
def tr45(s):
    r=s.q("SELECT m.MajorID,m.CollegeID FROM major m JOIN application_preference p USING(MajorID) JOIN application a USING(ApplicationID) WHERE a.SubmittedAt IS NOT NULL LIMIT 1")[0]
    c=s.s("SELECT MIN(CollegeID) FROM college WHERE CollegeID<>%s",r["CollegeID"])
    denied(lambda:s.x("UPDATE major SET CollegeID=%s WHERE MajorID=%s",c,r["MajorID"]))
@test("TR46","BR14,BR19,BR27","trg_scholarship_before_update","Try deactivate configuration used by active Approved offer","Trigger rejects; stays Active")
def tr46(s):
    sid,_=s.limited(1);_,a=s.passed();s.approve(a,[sid])
    denied(lambda:s.x("UPDATE scholarship SET Status='Inactive' WHERE ScholarshipID=%s",sid));equal(s.s("SELECT Status FROM scholarship WHERE ScholarshipID=%s",sid),"Active")

# Transaction tests and synchronized independent-connection races.
@test("TX01","BR18,BR24,NFR05","sp_approve_offer","First valid award then invalid second component","No offer or award survives failed transaction")
def rollback_approval(s):
    sid,_=s.limited(1);_,a=s.passed();pref=s.s("SELECT PreferenceID FROM application_preference WHERE ApplicationID=%s",a)
    n=s.s("SELECT COUNT(*) FROM scholarship_award")
    denied(lambda:call(s.d,"sp_approve_offer",s.admin,a,pref,json.dumps([sid,2147483647]),1))
    equal(s.s("SELECT COUNT(*) FROM admission_offer WHERE ApplicationID=%s",a),0)
    equal(s.s("SELECT COUNT(*) FROM scholarship_award"),n);equal(s.status(a),"Interview")
@test("TX02","BR18,BR24,NFR05","sp_issue_offer","Two components with first slot available and later slot full","All partial reservations rolled back; approval retained")
def rollback_issue(s):
    sid,slot=s.limited(1)
    special=call(s.d,"sp_save_scholarship",s.admin,None,"P3 special "+uuid.uuid4().hex[:12],"VinschoolVinUni",5,"AllMajors","Confirmed synthetic graduation","Limited","Active","[]")[0][0]["ScholarshipID"]
    other=call(s.d,"sp_set_slot_capacity",s.admin,s.college,special,s.period,0)[0][0]["SlotAllocationID"]
    check(slot<other,"fixture allocation order")
    _,a=s.passed();o=s.approve(a,[sid,special])
    equal(s.s("SELECT ApprovedDiscountPercent FROM admission_offer WHERE OfferID=%s",o),55)
    before=s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a)
    denied(lambda:call(s.d,"sp_issue_offer",s.admin,o))
    equal(s.s("SELECT COUNT(*) FROM award_slot l JOIN scholarship_award w USING(ScholarshipAwardID) WHERE OfferID=%s",o),0)
    equal(s.commitments(slot),0);equal(s.offerstatus(o),"Approved");equal(s.status(a),"Interview")
    equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a),before)
    # Re-attempt with adequate capacity; Vinschool manual attestation does not require grade 12.
    call(s.d,"sp_set_slot_capacity",s.admin,s.college,special,s.period,1)
    call(s.d,"sp_issue_offer",s.admin,o);equal(s.commitments(slot),1);equal(s.commitments(other),1)
@test("TX03","BR18,BR19,BR24","sp_approve_offer","Reject two merits and duplicate encouragement rule; cap at 100","No partial approvals; correct capped rate")
def stacking(s):
    m1=call(s.d,"sp_save_scholarship",s.admin,None,"P3 merit A "+s.tag,"PresidentsExcellence",100,"AllMajors","Synthetic","Unlimited","Active","[]")[0][0]["ScholarshipID"]
    m2=call(s.d,"sp_save_scholarship",s.admin,None,"P3 merit B "+s.tag,"ProvostsMerit",100,"AllMajors","Synthetic","Unlimited","Active","[]")[0][0]["ScholarshipID"]
    e1=call(s.d,"sp_save_scholarship",s.admin,None,"P3 encouragement A "+s.tag,"VinschoolVinUni",5,"AllMajors","Synthetic","Unlimited","Active","[]")[0][0]["ScholarshipID"]
    e2=call(s.d,"sp_save_scholarship",s.admin,None,"P3 encouragement B "+s.tag,"VinschoolVinUni",5,"AllMajors","Synthetic","Unlimited","Active","[]")[0][0]["ScholarshipID"]
    _,a=s.passed();p=s.s("SELECT PreferenceID FROM application_preference WHERE ApplicationID=%s",a)
    for ids in ([m1,m2],[e1,e2]):
        denied(lambda:call(s.d,"sp_approve_offer",s.admin,a,p,json.dumps(ids),1));equal(s.s("SELECT COUNT(*) FROM admission_offer WHERE ApplicationID=%s",a),0)
    o=s.approve(a,[m1,e1]);equal(s.s("SELECT ApprovedDiscountPercent FROM admission_offer WHERE OfferID=%s",o),100)
@test("C01","BR21-24,NFR05","sp_issue_offer","Two simultaneous issuances compete for one slot","Exactly one issued; losing offer remains Approved; one commitment")
def race_last_slot(s):
    sid,slot=s.limited(1);_,a=s.passed();_,b=s.passed();o1=s.approve(a,[sid]);o2=s.approve(b,[sid])
    codes=s.race([("admin","sp_issue_offer",(s.admin,o1)),("admin","sp_issue_offer",(s.admin,o2))])
    equal(codes.count(0),1);check(all(c in (0,1644,1213) for c in codes))
    equal(sorted([s.offerstatus(o1),s.offerstatus(o2)]),["Approved","Issued"]);equal(s.commitments(slot),1)
    for a,o in [(a,o1),(b,o2)]:equal(s.status(a),"Offered" if s.offerstatus(o)=="Issued" else "Interview")
@test("C02","BR22-24,NFR05","sp_respond_to_offer;sp_expire_offers","Race acceptance and worker at already-passed deadline","Expired, no response or active commitment")
def race_expiry(s):
    u,a=s.passed();sid,slot=s.limited(1);o=s.approve(a,[sid]);call(s.d,"sp_issue_offer",s.admin,o)
    s.x("UPDATE admission_offer SET ApprovedAt=DATE_SUB(SYSDATE(),INTERVAL 16 DAY),IssuedAt=DATE_SUB(SYSDATE(),INTERVAL 15 DAY),ResponseDeadline=DATE_SUB(SYSDATE(),INTERVAL 1 DAY) WHERE OfferID=%s",o)
    codes=s.race([("applicant","sp_respond_to_offer",(u,o,"Accept")),("worker","sp_expire_offers",())])
    equal(codes,[1644,0]);equal(s.offerstatus(o),"Expired");equal(s.commitments(slot),0)
    equal(s.s("SELECT COUNT(*) FROM admission_offer WHERE OfferID=%s AND RespondedAt IS NULL AND ExpiredAt>=ResponseDeadline",o),1)
@test("C03","BR11,BR20,BR24","sp_issue_offer;sp_withdraw_application","Race issuance and owner withdrawal on Approved offer","One transition wins; no issued offer on Withdrawn case")
def race_withdraw(s):
    u,a=s.passed();sid,slot=s.limited(1);o=s.approve(a,[sid])
    codes=s.race([("admin","sp_issue_offer",(s.admin,o)),("applicant","sp_withdraw_application",(u,a))])
    equal(codes.count(0),1)
    if s.status(a)=="Withdrawn":equal(s.offerstatus(o),"Approved");equal(s.commitments(slot),0)
    else:equal(s.status(a),"Offered");equal(s.offerstatus(o),"Issued");equal(s.commitments(slot),1)
    equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s AND NewStatus IN ('Offered','Withdrawn')",a),1)
@test("C04A","BR09,BR24","sp_create_application","Concurrent duplicate annual application creation","One application, one profile, one history")
def race_duplicate(s):
    u,_=s.user()
    codes=s.race([("applicant","sp_create_application",(u,s.period))]*2)
    equal(codes.count(0),1);check(all(c in (0,1062,1213) for c in codes))
    a=s.s("SELECT ApplicationID FROM application WHERE ApplicantID=%s AND AdmissionPeriodID=%s",u,s.period)
    equal(s.s("SELECT COUNT(*) FROM profile_version WHERE ApplicationID=%s",a),1)
    equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s",a),1)
@test("C04B","BR08-10,BR24","sp_submit_application","Concurrent duplicate submission on one complete draft during an actual or simulated open window","Exactly one submitted transition")
def race_submit(s):
    with s.open_submission_window() as (p,today):
        u,a,_=s.filled(p)
        codes=s.race([("applicant","sp_submit_application",(u,a))]*2)
        equal(codes.count(0),1);check(all(c in (0,1644,1213) for c in codes))
        equal(s.status(a),"Submitted")
        equal(s.s("SELECT COUNT(*) FROM application WHERE ApplicationID=%s AND AssignedAdminID IS NOT NULL AND DATE(SubmittedAt)=%s",a,today),1)
        equal(s.s("SELECT COUNT(*) FROM application_status_history WHERE ApplicationID=%s AND NewStatus='Submitted'",a),1)
@test("C05","BR12,BR19,BR24","sp_reassign_application;sp_approve_offer","Race reassignment and approval after final Pass","Reassignment denied; original actor approves")
def race_reassign(s):
    _,a=s.passed();p=s.s("SELECT PreferenceID FROM application_preference WHERE ApplicationID=%s",a)
    codes=s.race([("admin","sp_reassign_application",(s.admin,a,s.other)),("admin","sp_approve_offer",(s.admin,a,p,"[]",1))])
    equal(codes,[1644,0]);equal(s.s("SELECT AssignedAdminID FROM application WHERE ApplicationID=%s",a),s.admin)
    equal(s.s("SELECT ApprovedBy FROM admission_offer WHERE ApplicationID=%s",a),s.admin)
@test("C06","BR21-24,NFR05","sp_set_slot_capacity;sp_issue_offer","Race reduction to zero with issue for final slot","Either issue or reduction succeeds; no overcommit")
def race_capacity(s):
    sid,slot=s.limited(1);_,a=s.passed();o=s.approve(a,[sid])
    codes=s.race([("admin","sp_set_slot_capacity",(s.admin,s.college,sid,s.period,0)),("admin","sp_issue_offer",(s.admin,o))])
    equal(codes.count(0),1)
    maxslots=s.s("SELECT MaxSlots FROM scholarship_slot WHERE SlotAllocationID=%s",slot)
    equal(s.commitments(slot),maxslots);equal(s.offerstatus(o),"Issued" if maxslots else "Approved")
@test("C07","BR29,BR30,BR24","sec_redeem_reset","Concurrent redemption of same reset token","One committed reset, one used token and audit event")
def race_reset(s):
    u,email=s.user();h1,h2=s.hash(),s.hash();token=secrets.token_bytes(32);call(s.auth,"sec_request_reset",email,token)
    codes=s.race([("auth","sec_redeem_reset",(token,h1)),("auth","sec_redeem_reset",(token,h2))])
    equal(codes.count(0),1);check(all(c in (0,1644,1213) for c in codes))
    equal(s.s("SELECT PasswordHash FROM `user` WHERE UserID=%s",u),h1 if codes[0]==0 else h2)
    equal(s.s("SELECT COUNT(*) FROM password_reset_token WHERE TokenHash=%s AND UsedAt IS NOT NULL",token),1)
    equal(s.s("SELECT COUNT(*) FROM security_event_log WHERE UserID=%s AND EventType='PASSWORD_RESET_SUCCESS'",u),1)

@test("I05","NFR04,NFR09","01_schema.sql;information_schema.columns","Compare all physical columns, types, nullability, CHECK constraints","Installed column definitions and named CHECK inventory match source")
def column_definitions(s):
    ddl=source("01_schema.sql")
    expected={}
    for name,body in re.findall(r"CREATE TABLE `?(\w+)`? \((.*?)\) ENGINE=InnoDB;",ddl,re.S):
        for col,typ,tail in re.findall(r"^    `?(\w+)`? ((?:INT|BIGINT|VARCHAR|CHAR|ENUM|TINYINT|TEXT|DATETIME|DATE|DECIMAL|VARBINARY|BINARY)(?:\([^\n]*?\))?)([^\n]*)$",body,re.M):
            expected[name,col]=(typ.split("(")[0].lower(), "NO" if "NOT NULL" in tail or "PRIMARY KEY" in tail else "YES")
    actual={(r["TABLE_NAME"],r["COLUMN_NAME"]):(r["DATA_TYPE"],r["IS_NULLABLE"]) for r in s.q("SELECT c.TABLE_NAME,c.COLUMN_NAME,c.DATA_TYPE,c.IS_NULLABLE FROM information_schema.columns c JOIN information_schema.tables t USING(TABLE_SCHEMA,TABLE_NAME) WHERE c.TABLE_SCHEMA='scholarlink' AND t.TABLE_TYPE='BASE TABLE'")}
    equal(len(expected),195,"source parser column count")
    equal(actual,expected,"installed attribute names/types/nullability differ")
    expected_checks=set(re.findall(r"CONSTRAINT (\w+) CHECK",ddl))
    actual_checks={r["CONSTRAINT_NAME"] for r in s.q("SELECT CONSTRAINT_NAME FROM information_schema.table_constraints WHERE TABLE_SCHEMA='scholarlink' AND CONSTRAINT_TYPE='CHECK'")}
    equal(actual_checks,expected_checks,"named CHECK constraints differ")

@test("I04","NFR04,BR27","all installed foreign keys","Inspect every FK and independently check seeded orphan counts","Every FK has zero non-null orphan references")
def every_fk(s):
    items=s.q("SELECT TABLE_NAME,CONSTRAINT_NAME,COLUMN_NAME,REFERENCED_TABLE_NAME,REFERENCED_COLUMN_NAME FROM information_schema.key_column_usage WHERE table_schema='scholarlink' AND referenced_table_name IS NOT NULL ORDER BY TABLE_NAME,CONSTRAINT_NAME,ORDINAL_POSITION")
    groups=collections.defaultdict(list)
    for r in items:groups[(r["TABLE_NAME"],r["CONSTRAINT_NAME"],r["REFERENCED_TABLE_NAME"])].append(r)
    expected=len(re.findall(r"FOREIGN KEY",source("01_schema.sql"),re.I));equal(len(groups),expected,"FK inventory mismatch")
    def ident(x):check(re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*",x),"invalid identifier");return "`"+x+"`"
    for (child,name,parent),parts in groups.items():
        cond=" AND ".join("c."+ident(r["COLUMN_NAME"])+"=p."+ident(r["REFERENCED_COLUMN_NAME"]) for r in parts)
        nonnull=" AND ".join("c."+ident(r["COLUMN_NAME"])+" IS NOT NULL" for r in parts)
        equal(s.s("SELECT COUNT(*) FROM "+ident(child)+" c LEFT JOIN "+ident(parent)+" p ON "+cond+" WHERE "+nonnull+" AND p."+ident(parts[0]["REFERENCED_COLUMN_NAME"])+" IS NULL"),0,"orphans for "+name)

@test("BR01X","BR15,BR17-19","sp_approve_offer","WomenInTech must match selected major and gender; VingroupFamily requires qualifying parent","Wrong scope and parent denied; verified manual Vinschool attestation permitted in TX02")
def eligibility(s):
    _,a=s.passed();pref=s.s("SELECT PreferenceID FROM application_preference WHERE ApplicationID=%s",a)
    other=s.s("SELECT MIN(MajorID) FROM major WHERE MajorID<>%s AND Status='Active'",s.major)
    wit=call(s.d,"sp_save_scholarship",s.admin,None,"P3 WIT "+s.tag,"WomenInTech",5,"SelectedMajors","Synthetic","Unlimited","Active",json.dumps([other]))[0][0]["ScholarshipID"]
    family=call(s.d,"sp_save_scholarship",s.admin,None,"P3 Family "+s.tag,"VingroupFamily",5,"AllMajors","Synthetic","Unlimited","Active","[]")[0][0]["ScholarshipID"]
    for sid in (wit,family):
        denied(lambda:call(s.d,"sp_approve_offer",s.admin,a,pref,json.dumps([sid]),1));equal(s.s("SELECT COUNT(*) FROM admission_offer WHERE ApplicationID=%s",a),0)

@test("TRP01","BR02-06,BR27","draft profile/evidence triggers TR05-43","Exercise allowed draft insert/update/delete for every protected table and all four links","All valid draft operations succeed; rollback restores no draft child items")
def positive_triggers(s):
    u,a,_=s.draft()
    s.o.start_transaction()
    try:
        s.x("UPDATE profile_version SET PreferredName='P3' WHERE ApplicationID=%s",a)
        s.x("DELETE FROM profile_version WHERE ApplicationID=%s",a);s.x("INSERT INTO profile_version(ApplicationID) VALUES(%s)",a)
        g=s.insert("INSERT INTO guardian(ApplicantID,GuardianType) VALUES(%s,'Primary')",u)
        s.x("INSERT INTO guardian_version(ApplicationID,GuardianID,FullName,RelationshipType,PhoneNumber) VALUES(%s,%s,'Synthetic','Mother','000')",a,g)
        s.x("UPDATE guardian_version SET FullName='Changed' WHERE ApplicationID=%s AND GuardianID=%s",a,g)
        s.x("DELETE FROM guardian_version WHERE ApplicationID=%s AND GuardianID=%s",a,g)
        p=s.insert("INSERT INTO application_preference(ApplicationID,MajorID,PreferenceRank) VALUES(%s,%s,1)",a,s.major)
        s.x("UPDATE application_preference SET PreferenceRank=2 WHERE PreferenceID=%s",p);s.x("DELETE FROM application_preference WHERE PreferenceID=%s",p)
        d=s.insert("INSERT INTO supporting_document(ApplicationID,DocumentType,FileReference) VALUES(%s,'Transcript',%s)",a,"phase3/"+uuid.uuid4().hex)
        s.x("UPDATE supporting_document SET DocumentType='Certificate' WHERE DocumentID=%s",d)
        r=s.insert("INSERT INTO applicant_reference(ApplicationID,FullName,Organization,Relationship,Email) VALUES(%s,'Synthetic','School','Teacher','test@phase3.invalid')",a)
        s.x("UPDATE applicant_reference SET FullName='Changed' WHERE ReferenceID=%s",r);s.x("DELETE FROM applicant_reference WHERE ReferenceID=%s",r)
        fixtures=[
            ("academic_record","AcademicRecordID","academic_document","INSERT INTO academic_record(ApplicationID,HighSchoolID,GradeLevel,Semester,GPA) VALUES(%s,%s,9,1,8)",(a,s.school),"GPA=9"),
            ("extracurricular_activity","ActivityID","activity_document","INSERT INTO extracurricular_activity(ApplicationID,ActivityName,StartDate) VALUES(%s,'Synthetic','2025-01-01')",(a,),"ActivityName='Changed'"),
            ("award_and_honor","AwardID","award_document","INSERT INTO award_and_honor(ApplicationID,AwardName,IssuingOrganization,ReceivedDate,AwardLevel) VALUES(%s,'Synthetic','School','2025-01-01','School')",(a,),"AwardName='Changed'"),
            ("standardized_test_result","TestResultID","test_result_document","INSERT INTO standardized_test_result(ApplicationID,TestName,ScoreOrLevel,ObtainedDate) VALUES(%s,'IELTS','7','2025-01-01')",(a,),"ScoreOrLevel='8'")]
        for table,pk,link,sql,args,change in fixtures:
            key=s.insert(sql,*args);s.x(f"UPDATE {table} SET {change} WHERE {pk}=%s",key)
            s.x(f"INSERT INTO {link}({pk},DocumentID) VALUES(%s,%s)",key,d)
            s.x(f"UPDATE {link} SET DocumentID=DocumentID WHERE {pk}=%s AND DocumentID=%s",key,d)
            s.x(f"DELETE FROM {link} WHERE {pk}=%s AND DocumentID=%s",key,d)
            s.x(f"DELETE FROM {table} WHERE {pk}=%s",key)
            equal(s.s(f"SELECT COUNT(*) FROM {table} WHERE {pk}=%s",key),0)
        s.x("DELETE FROM supporting_document WHERE DocumentID=%s",d)
    finally:s.o.rollback()
    equal(s.s("SELECT COUNT(*) FROM supporting_document WHERE ApplicationID=%s",a),0)

def constraint_run(config,path):
    with connect(config,"owner") as conn:
        equal(scalar(conn,"SELECT @@server_uuid"),config["server_uuid"],"instance identity mismatch")
        query(conn,"SET @phase3_isolated=1")
        result=[]
        for statement in statements((ROOT/"tests"/"test_constraints.sql").read_text()):
            # Script's final NOT NULL gate signals after results are collected; preserve report.
            try:
                for rs in query(conn,statement):
                    if rs and "TestID" in rs[0]:
                        result=rs
                        for r in rs: print(r["Status"],r["TestID"],r["Scenario"],r["Actual"])
                        evidence=[(r["TestID"],"NFR04,BR02-10,BR20-29","See SQL scenario",r["Scenario"],r["Expected"],r["Actual"],r["Status"]) for r in result]
                        report(path,evidence,"MySQL "+str(scalar(conn,"SELECT VERSION()"))+"; owner; rollback-only fixture")
            except Exception:
                if result and any(r["Status"]=="FAIL" for r in result):return 1
                raise
        check(bool(result),"SQL results not captured")
        return int(any(r["Status"]!="PASS" for r in result))

def md(v):return str(v).replace("|","\\|").replace("\n"," ")
def report(path,results,env):
    counts=collections.Counter(r[-1] for r in results)
    lines=["# ScholarLink Phase 3 execution evidence","",f"Environment: {env}","",
           "This report records only actual execution. See test_results.md for static review, coverage limitations and setup.","",
           "| Test ID | BR/FR/NFR | Database object | Test scenario | Expected result | Actual result | Status |",
           "|---|---|---|---|---|---|---|"]
    for row in results:lines.append("| "+" | ".join(md(x) for x in row)+" |")
    lines+=["","Summary: "+", ".join(f"{k}: {v}" for k,v in sorted(counts.items())),"",
            "Readiness: "+("NOT ESTABLISHED" if any(k in counts for k in ("FAIL","SKIP","NOT RUN")) else "Executed Python assertions passed; review SQL constraint results and listed backend/coverage gaps separately.")]
    path.write_text("\n".join(lines)+"\n",encoding="utf-8")
def main():
    p=argparse.ArgumentParser(description=__doc__)
    group=p.add_mutually_exclusive_group(required=True);group.add_argument("--init",action="store_true");group.add_argument("--run",action="store_true");group.add_argument("--list",action="store_true");group.add_argument("--constraints",action="store_true")
    p.add_argument("--isolated",action="store_true",help="confirm dedicated disposable instance, never the main database")
    p.add_argument("--output",type=Path)
    p.add_argument("--simulate-open-window",action="store_true",
                   help="allow session clock for P03B/C04B/P03D only; requires disposable mysqld --sysdate-is-now")
    args=p.parse_args()
    if args.simulate_open_window and not args.run:p.error("--simulate-open-window requires --run")
    if args.list:
        for tid,refs,obj,scenario,expected,_ in TESTS: print(f"{tid}: {obj} — {scenario}")
        return 0
    if not args.isolated:p.error("--isolated must be supplied explicitly")
    if args.init:init();return 0
    check(CONFIG.exists(),"run --init on a new disposable instance first")
    check(CONFIG.stat().st_mode & 0o077 == 0,"configuration must be owner-only (chmod 600)")
    config=json.loads(CONFIG.read_text())
    if args.constraints:return constraint_run(config,args.output or ROOT/"tests"/"phase3_constraints_run.md")
    args.output=args.output or ROOT/"tests"/"phase3_run.md"
    suite=Suite(config,args.simulate_open_window)
    try:
        equal(suite.s("SELECT @@server_uuid"),config["server_uuid"],"instance identity mismatch")
        equal(suite.s("SELECT COUNT(*) FROM application"),1500,"fresh seed required: recreate instance")
        equal(suite.s("SELECT COUNT(*) FROM `user` WHERE Email LIKE '%@phase3.invalid'"),0,"tests already ran: recreate instance")
        suite.verify_submission_clock()
        env=f"MySQL {suite.s('SELECT VERSION()')}; server date {suite.s('SELECT DATE(SYSDATE())')}; workflow UTC+07:00; separate role connections; scoped submission-clock opt-in: {args.simulate_open_window}"
        results=[]
        for tid,refs,obj,scenario,expected,fn in sorted(TESTS,key=lambda t: (0 if t[0].startswith("I") else 1,TESTS.index(t))):
            suite.clock_note=""
            try:
                fn(suite);actual="All coded assertions passed";status="PASS"
                if suite.clock_note:actual+="; "+suite.clock_note
            except Skip as e:actual=str(e);status="SKIP"
            except Exception as e:
                # Only controlled assertion text or MySQL error number, never raw SQL/error payload.
                actual=str(e) if isinstance(e,AssertionError) else (f"MySQL errno {e.errno}" if hasattr(e,"errno") else type(e).__name__)
                status="FAIL"
                for c in suite.db.values():c.rollback()
            print(f"{status:4} {tid} {obj}: {actual}",flush=True)
            results.append((tid,refs,obj,scenario,expected,actual,status))
            report(args.output,results,env)
        tally=collections.Counter(r[-1] for r in results)
        print("SUMMARY",dict(tally),"; evidence:",args.output)
        return int(tally["FAIL"]>0)
    finally:suite.close()
if __name__=="__main__":
    try:sys.exit(main())
    except Exception as e:
        print("Phase 3 aborted:",str(e) if isinstance(e,AssertionError) else f"{type(e).__name__}"+(f" errno {e.errno}" if hasattr(e,"errno") else ""),file=sys.stderr)
        sys.exit(2)
