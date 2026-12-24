"""Run on the synthetic ScholarLink database only. Uses four independent sessions."""
import getpass, os, secrets, hmac
import mysql.connector as mysql

def connect(role):
    return mysql.connect(host='127.0.0.1', port=int(os.getenv('SL_PORT','3306')),
        user='scholarlink_'+role,password=os.getenv('SL_'+role.upper()+'_PASSWORD') or getpass.getpass(role+' password: '),
        database='scholarlink',ssl_disabled=False,use_pure=True)

def query(db,sql,args=()):
    with db.cursor() as cur:
        cur.execute(sql,args)
        result=cur.fetchall() if cur.with_rows else []
        while cur.nextset():
            if cur.with_rows: cur.fetchall()
        return result

def deny(db,sql):
    try: query(db,sql)
    except mysql.Error as e:
        if e.errno not in (1142,1143,1370): raise
    else: raise RuntimeError('Unexpected permission: '+sql)
    print('PASS denied',sql.split('(')[0])

def check(ok,label):
    if not ok: raise RuntimeError(label)
    print('PASS',label)

def test(o,a,d,r):
    for db in (o,a,d,r):
        check(query(db,"SHOW SESSION STATUS LIKE 'Ssl_cipher'")[0][1], 'TLS '+query(db,'SELECT CURRENT_USER()')[0][0])
    for v in ['admission_statistics','acceptance_rate','discount_distribution','scholarship_slot_availability']:
        check(query(r,'SELECT COUNT(*) FROM rpt_'+v)[0][0]>0,'aggregate '+v)
    for db in (a,d,r):
        deny(db,'SELECT * FROM profile_version LIMIT 0')
        deny(db,'SELECT * FROM vw_application_summary LIMIT 0')
        deny(db,'DELETE FROM security_event_log WHERE FALSE')
    deny(r,'UPDATE application SET Status=Status WHERE FALSE')
    deny(a,'CALL sp_start_review(NULL,NULL)')
    deny(d,'CALL sp_create_application(NULL,NULL)')
    deny(a,"CALL sp_create_account(NULL,NULL,NULL,NULL,NULL,NULL)")
    deny(r,'CALL sec_admin_identity(NULL,NULL)')
    app,uid=query(o,"SELECT a.ApplicationID,x.UserID FROM application a JOIN applicant x USING(ApplicantID) JOIN `user` u USING(UserID) WHERE a.Status='Draft' AND u.AccountStatus='Active' LIMIT 1")[0]
    case,admin=query(o,"SELECT a.ApplicationID,a.AssignedAdminID FROM application a JOIN `user` u ON u.UserID=a.AssignedAdminID WHERE a.SubmittedAt IS NOT NULL AND u.AccountStatus='Active' LIMIT 1")[0]
    other=lambda role,uid:query(o,"SELECT UserID FROM `user` WHERE Role=%s AND UserID<>%s AND AccountStatus='Active' LIMIT 1",(role,uid))[0][0]
    for db,role,actor,target in [(a,'applicant',uid,app),(d,'admin',admin,case)]:
        sql='CALL sec_'+role+'_identity(%s,%s)'
        check(len(query(db,sql,(actor,target)))==1,role+' permitted')
        check(not query(db,sql,(other('Administrator' if db==d else 'Applicant',actor),target)),role+' other user filtered')
        check(any(x[0]==target for x in query(db,'CALL sec_'+role+'_cases(%s)',(actor,))),role+' case list')
    query(d,'CALL sec_admin_queue(%s)',(admin,))
    o.rollback()
    query(o,'SET SESSION TRANSACTION ISOLATION LEVEL READ UNCOMMITTED')
    marker=secrets.token_hex(10)
    query(a,"CALL sec_log_event(NULL,'LOGIN_FAILURE','Failure',%s,NULL)",(marker,))
    check(query(o,'SELECT COUNT(*) FROM security_event_log WHERE TargetResource=%s',(marker,))[0][0]==1,'append security event')
    query(a,"SET SESSION block_encryption_mode='aes-256-cbc'")
    key,mac_key,iv=secrets.token_bytes(32),secrets.token_bytes(32),secrets.token_bytes(16)
    value=f'{secrets.randbelow(10**12):012d}'.encode()
    def aes(fn,data):
        with a.cursor(prepared=True) as cur:
            cur.execute('SELECT '+fn+'(%s,%s,%s)',(data,key,iv))
            return bytes(cur.fetchall()[0][0])
    cipher=aes('AES_ENCRYPT',value)
    def tag(ct):return hmac.digest(mac_key,app.to_bytes(8,'big')+iv+ct,'sha256')
    query(a,'CALL sec_save_identity(%s,%s,%s,%s,%s)',(uid,app,cipher,iv,tag(cipher)))
    _,ct,stored_iv,mac=query(a,'CALL sec_applicant_identity(%s,%s)',(uid,app))[0]
    check(iv==stored_iv and hmac.compare_digest(tag(ct),mac),'stored MAC')
    check(not hmac.compare_digest(tag(ct+b'x'),mac),'tampered data rejected by service')
    check(aes('AES_DECRYPT',ct)==value,'MySQL AES round trip')
    a.rollback()
    check(query(a,'CALL sec_applicant_identity(%s,%s)',(uid,app))[0][1]!=cipher,'rollback')

if __name__=='__main__':
    sessions=[]
    try:
        for role in ('owner','applicant','admin','reporting'):sessions.append(connect(role))
        test(*sessions)
    finally:
        for db in sessions:
            db.rollback()
            db.close()
