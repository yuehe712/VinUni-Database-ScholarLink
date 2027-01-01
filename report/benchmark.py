# ScholarLink, report section 8. Needs the mysql client and a DBA login on a DISPOSABLE server
# where database scripts 00-07 and the seed are installed.
#   SL_MYSQL="mysql -uroot -S /tmp/mysql.sock" python3 benchmark.py
# 03_indexes.sql now contains the Q4 correction. Each bench copy removes idx_document_status_app first,
# and CREATE TABLE LIKE does not copy the histogram, so 'before' and 'after' keep their original meaning.
# It drops and recreates the schema scholarlink_bench. Schema scholarlink is only read.
import subprocess,re,json,os,statistics as st,sys
import shlex
B=shlex.split(os.environ.get('SL_MYSQL','mysql -uroot'))+['-N','-r']
def q(s,db='scholarlink_bench'):
    r=subprocess.run(B+([db] if db else []),input=s,capture_output=True,text=True)
    if r.returncode: sys.exit(r.stderr)
    return r.stdout
T={'application':['ApplicationID','ApplicantID'],'admission_offer':['OfferID','ApplicationID','PreferenceID'],
'supporting_document':['DocumentID','ApplicationID'],'application_status_history':['HistoryID','ApplicationID']}
IDX={'idx_application_period_status':('application','AdmissionPeriodID,Status,SubmittedAt'),'idx_application_admin_status':('application','AssignedAdminID,Status'),
'idx_history_app_time':('application_status_history','ApplicationID,ChangedAt'),'idx_offer_status_deadline':('admission_offer','OfferStatus,ResponseDeadline'),
'idx_document_verification':('supporting_document','VerificationStatus,UploadedAt')}
FK=[('application','AdmissionPeriodID'),('application','AssignedAdminID'),('application_status_history','ApplicationID')]
Q={
'Q1':"SELECT ApplicationID,Status,SubmittedAt FROM application WHERE AssignedAdminID=7 AND Status IN ('Submitted','UnderReview')",
'Q2':"SELECT ApplicationID,SubmittedAt FROM application WHERE AdmissionPeriodID=4 AND Status='Submitted' ORDER BY SubmittedAt",
'Q3':"SELECT OfferID,ResponseDeadline FROM admission_offer WHERE OfferStatus='Issued' AND ResponseDeadline<='2027-01-12 00:00:00'",
'Q4':"SELECT d.DocumentID,d.ApplicationID,a.AssignedAdminID FROM supporting_document d JOIN application a USING(ApplicationID) WHERE d.VerificationStatus='Pending' AND a.Status IN ('Submitted','UnderReview')",
'Q5':"SELECT NewStatus,ChangedAt FROM application_status_history WHERE ApplicationID=700 ORDER BY ChangedAt"}
N=31
def measure():
    q("ANALYZE LOCAL TABLE "+",".join(T)+";"); o={}
    for k,s in Q.items():
        out=q(("EXPLAIN ANALYZE "+s+";\n")*(N+3)); parts=[p for p in re.split(r'(?m)^(?=-> )',out) if p.strip()]
        assert len(parts)==N+3
        t=[float(re.search(r'actual time=\S+?\.\.(\S+)',p).group(1)) for p in parts[3:]]
        res=sorted(q(s+";").splitlines())
        o[k]=dict(med=st.median(t),lo=min(t),hi=max(t),rows=len(res),plan=parts[-1].strip(),res=hash(tuple(res)))
    return o
def build(f):
    q("DROP DATABASE IF EXISTS scholarlink_bench; CREATE DATABASE scholarlink_bench;",None)
    for t,off in T.items():
        q(f"CREATE TABLE {t} LIKE scholarlink.{t};")
        for i,(x,c) in IDX.items():
            if x==t: 
                for (ft,fc) in FK:
                    if ft==t and c.split(',')[0]==fc: q(f"ALTER TABLE {t} ADD INDEX fk_{fc}({fc});")
                q(f"ALTER TABLE {t} DROP INDEX {i};")
        if t=='supporting_document' and q("SELECT count(*) FROM information_schema.statistics WHERE table_schema='scholarlink_bench' AND index_name='idx_document_status_app'").strip()!='0':
            q('DROP INDEX idx_document_status_app ON supporting_document;')
        cols=q(f"SELECT group_concat(column_name ORDER BY ordinal_position) FROM information_schema.columns WHERE table_schema='scholarlink_bench' AND table_name='{t}'").strip().split(',')
        sel=",".join(f"{c}+%d*1000000" if c in off else (f"concat({c},'-%d')" if c=='FileReference' else c) for c in cols)
        q("".join(f"INSERT INTO {t} SELECT "+sel.replace('%d',str(i))+f" FROM scholarlink.{t} ORDER BY 1;\n" for i in range(f)))
def addidx(): 
    for i,(t,c) in IDX.items(): q(f"CREATE INDEX {i} ON {t}({c});")
def size(): return q("SELECT index_name,stat_value*@@innodb_page_size/1024 FROM mysql.innodb_index_stats WHERE database_name='scholarlink_bench' AND stat_name='size' AND index_name LIKE 'idx%'")
res={}
for f in (1,20):
    build(f); b=measure()
    addidx(); a=measure()
    for k in Q: assert b[k]['res']==a[k]['res'],k
    res[f]=dict(before=b,after=a,size=size())
    if f: 
        q("CREATE INDEX idx_document_status_app ON supporting_document(VerificationStatus,ApplicationID);"); 
        c=measure(); res[f]['cand']=c['Q4']
        q("DROP INDEX idx_document_verification ON supporting_document;"); c=measure(); res[f]['cand_only']=c['Q4']
        q("DROP INDEX idx_document_status_app ON supporting_document;")
    print('== factor',f)
    for k in Q: print(k,b[k]['rows'],'before %.3f [%.3f-%.3f] after %.3f [%.3f-%.3f]  x%.1f'%(b[k]['med'],b[k]['lo'],b[k]['hi'],a[k]['med'],a[k]['lo'],a[k]['hi'],b[k]['med']/a[k]['med']))
    for n in('cand','cand_only'): print(n,res[f][n]['med'],res[f][n]['lo'],res[f][n]['hi']);print(res[f][n]['plan'])
    for k in Q: print(k,'\n B',b[k]['plan'],'\n A',a[k]['plan'])
    print(res[f]['size'])
# write cost: 5 paired loads of 20k status-history rows + documents, each run in one transaction, alternating order
def load():
    s=q("SET @t=NOW(6); START TRANSACTION; INSERT INTO supporting_document SELECT DocumentID+900000000,ApplicationID+900000000,DocumentType,OtherTypeName,concat(FileReference,'-w'),UploadedAt,VerifiedBy,VerificationStatus,VerifiedAt,RejectionReason FROM scholarlink.supporting_document ORDER BY 1; INSERT INTO application_status_history SELECT HistoryID+900000000,ApplicationID+900000000,ChangedBy,OldStatus,NewStatus,ChangedAt,DecisionReason FROM scholarlink.application_status_history ORDER BY 1; SELECT TIMESTAMPDIFF(MICROSECOND,@t,NOW(6))/1000; ROLLBACK;")
    return float(s.strip().splitlines()[-1])
addcand=[("supporting_document","idx_document_verification","VerificationStatus,UploadedAt")]
W={'without':[],'with':[]}
for r in range(7):
    for st_ in (('without','with') if r%2 else ('with','without')):
        have=q("SELECT count(*) FROM information_schema.statistics WHERE table_schema='scholarlink_bench' AND index_name='idx_document_verification'").strip()!='0'
        if st_=='with' and not have: q("CREATE INDEX idx_document_verification ON supporting_document(VerificationStatus,UploadedAt); CREATE INDEX idx_history_app_time ON application_status_history(ApplicationID,ChangedAt);" if q("SELECT count(*) FROM information_schema.statistics WHERE table_schema='scholarlink_bench' AND index_name='idx_history_app_time'").strip()=='0' else "CREATE INDEX idx_document_verification ON supporting_document(VerificationStatus,UploadedAt);")
        if st_=='without' :
            if have: q("DROP INDEX idx_document_verification ON supporting_document;")
            if q("SELECT count(*) FROM information_schema.statistics WHERE table_schema='scholarlink_bench' AND index_name='idx_history_app_time'").strip()!='0': q("DROP INDEX idx_history_app_time ON application_status_history;")
        load(); W[st_].append(load())
print('write ms',W,{k:st.median(v) for k,v in W.items()})
print('== Q4 correction: histogram, then covering index')
for f in (1,20):
    build(f); addidx(); a=measure()['Q4']
    q("ANALYZE LOCAL TABLE application UPDATE HISTOGRAM ON Status WITH 8 BUCKETS;"); h=measure()
    q("CREATE INDEX idx_document_status_app ON supporting_document(VerificationStatus,ApplicationID);"); hcall=measure(); hc=hcall['Q4']
    for n,x in (('index',a),('index+hist',h['Q4']),('index+hist+cand',hc)): print(f,n,x['med'],x['lo'],x['hi'],x['rows']);print(x['plan'])
    print('histogram only',{k:v['med'] for k,v in h.items()})
    print('final state   ',{k:v['med'] for k,v in hcall.items()})
print(size())
print('== write cost of idx_document_status_app, five measured indexes already present')
W={'without':[],'with':[]}
for r in range(7):
    for st_ in (('without','with') if r%2 else ('with','without')):
        have=q("SELECT count(*) FROM information_schema.statistics WHERE table_schema='scholarlink_bench' AND index_name='idx_document_status_app'").strip()!='0'
        if st_=='with' and not have: q("CREATE INDEX idx_document_status_app ON supporting_document(VerificationStatus,ApplicationID);")
        if st_=='without' and have: q("DROP INDEX idx_document_status_app ON supporting_document;")
        load(); W[st_].append(load())
print('write ms',W,{k:st.median(v) for k,v in W.items()})
q('DROP DATABASE scholarlink_bench;',None)
