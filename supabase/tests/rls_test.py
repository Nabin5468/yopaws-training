import os, psycopg2, uuid
c=psycopg2.connect(host=os.environ.get('PGHOST','/tmp'),port=int(os.environ.get('PGPORT','5432')),user=os.environ.get('PGUSER','postgres'),dbname=os.environ.get('PGDATABASE','yp'));c.autocommit=True;cur=c.cursor()
res=[]
def reset():
    cur.execute("reset role");cur.execute("select set_config('request.jwt.claim.sub','',false)")
def as_(uid,role='authenticated'):
    reset();cur.execute(f"set role {role}")
    if uid:cur.execute("select set_config('request.jwt.claim.sub',%s,false)",(str(uid),))
def q(sql,*a):
    cur.execute(sql,a);rc=cur.rowcount
    if cur.description:return cur.fetchall()
    return rc
def ok(name,cond):res.append((name,bool(cond)));print(('PASS ' if cond else 'FAIL ')+name)
def fails(name,sql,*a):
    try:q(sql,*a);ok(name,False)
    except Exception as e:ok(name,True)
reset()
q("truncate auth.users cascade;truncate storage.objects")
U={}
for n in ['alice','bob','coach','coach2','admin']:
    U[n]=q("insert into auth.users(email,raw_user_meta_data) values(%s,%s) returning id",n+'@x.com','{"full_name":"%s"}'%n.title())[0][0]
q("update public.profiles set role='coach' where id in (%s,%s)",U['coach'],U['coach2'])
q("update public.profiles set role='admin' where id=%s",U['admin'])
ok('profile auto-created with role client',q("select role from public.profiles where id=%s",U['alice'])[0][0]=='client')
# alice & bob add dogs
as_(U['alice']);ad=q("insert into dogs(handler_id,name,coach_id,stage,quota_mb) values(%s,'Rey',%s,3,9999) returning id",U['alice'],U['coach'])[0][0]
ok('client insert cannot self-assign coach/stage/quota',q("select coach_id is null and stage=0 and quota_mb=200 from dogs where id=%s",ad)[0][0])
as_(U['bob']);bd=q("insert into dogs(handler_id,name) values(%s,'Juno') returning id",U['bob'])[0][0]
reset();ok('program auto-created: 10 goals, 30 milestones',q("select (select count(*) from goals where dog_id=%s),(select count(*) from milestones where dog_id=%s)",ad,ad)[0]==(10,30))
q("update dogs set coach_id=%s where id=%s",U['coach'],ad)  # admin-style assignment by service role
# --- isolation
as_(U['alice']);ok('alice sees only her dog',q("select count(*) from dogs")[0][0]==1 and q("select id from dogs")[0][0]==ad)
ok('alice cannot see bob goals/milestones',q("select count(*) from goals where dog_id=%s",bd)[0][0]==0 and q("select count(*) from milestones where dog_id=%s",bd)[0][0]==0)
ok('alice cannot see bob profile',q("select count(*) from profiles where id=%s",U['bob'])[0][0]==0)
ok('alice sees her coach profile',q("select count(*) from profiles where id=%s",U['coach'])[0][0]==1)
fails('alice cannot log against bob dog',"insert into logs(dog_id,author_id,log_date,duration_min,environment,outcome) values(%s,%s,current_date,10,'Park','test')",bd,U['alice'])
fails('alice cannot forge author',"insert into logs(dog_id,author_id,log_date,duration_min,environment,outcome) values(%s,%s,current_date,10,'Park','test')",ad,U['bob'])
lid=q("insert into logs(dog_id,author_id,log_date,duration_min,environment,outcome) values(%s,%s,current_date,10,'Park','Good session') returning id",ad,U['alice'])[0][0]
ok('alice can log for her dog',lid)
as_(U['bob']);ok('bob cannot see alice log',q("select count(*) from logs")[0][0]==0)
ok('bob cannot delete alice log',q("delete from logs where id=%s",lid)==0)
reset();ok('alice log survives bob delete attempt',q("select count(*) from logs where id=%s",lid)[0][0]==1)
# --- privilege escalation
as_(U['alice']);q("update profiles set role='admin',full_name='Alice2' where id=%s",U['alice'])
reset();ok('client cannot promote self (name still editable)',q("select role,full_name from profiles where id=%s",U['alice'])[0]==('client','Alice2'))
as_(U['alice']);q("update dogs set quota_mb=5000,coach_id=null,name='Rey2',stage=1 where id=%s",ad)
reset();ok('client cannot change quota/coach; can rename and set stage',q("select quota_mb,coach_id is not null,name,stage from dogs where id=%s",ad)[0]==(200,True,'Rey2',1))
as_(U['alice']);q("update dogs set coach_id=%s where id=%s",U['bob'],ad)
reset();ok('client cannot reassign coach (change silently ignored)',q("select coach_id from dogs where id=%s",ad)[0][0]==U['coach'])
fails('admin cannot assign a non-coach as coach',"update dogs set coach_id=%s where id=%s",U['alice'],ad) if False else None
as_(U['admin']);fails('admin cannot assign a client as coach',"update dogs set coach_id=%s where id=%s",U['alice'],ad)
# --- milestones
as_(U['alice']);mid=q("select id from milestones where dog_id=%s order by position limit 1",ad)[0][0]
q("update milestones set done=true,title='HACK' where id=%s",mid)
reset();ok('milestone tick works; title cannot be changed; done_at set',q("select done,title<>'HACK',done_at is not null from milestones where id=%s",mid)[0]==(True,True,True))
as_(U['bob']);ok('bob cannot tick alice milestone',q("update milestones set done=false where id=%s",mid)==0)
# --- coach
as_(U['coach']);ok('coach sees assigned dog only',q("select count(*) from dogs")[0][0]==1)
ok('coach sees handler name',q("select count(*) from profiles where id=%s",U['alice'])[0][0]==1)
ok('coach cannot see unassigned client',q("select count(*) from profiles where id=%s",U['bob'])[0][0]==0)
fails('coach cannot create logs',"insert into logs(dog_id,author_id,log_date,duration_min,environment,outcome) values(%s,%s,current_date,10,'Park','abc')",ad,U['coach'])
ok('coach can add feedback on assigned dog',q("insert into feedback(log_id,author_id,body) values(%s,%s,'Well done') returning id",lid,U['coach'])[0][0])
fails('coach cannot forge feedback author',"insert into feedback(log_id,author_id,body) values(%s,%s,'x')",lid,U['alice'])
ok('coach cannot delete logs',q("delete from logs where id=%s",lid)==0)
as_(U['coach2']);ok('other coach sees nothing',q("select count(*) from dogs")[0][0]==0 and q("select count(*) from logs")[0][0]==0)
fails('other coach cannot give feedback',"insert into feedback(log_id,author_id,body) values(%s,%s,'x')",lid,U['coach2'])
as_(U['alice']);ok('alice sees coach feedback + coach name',q("select count(*) from feedback")[0][0]==1)
as_(U['bob']);ok('bob sees no feedback',q("select count(*) from feedback")[0][0]==0)
# --- evidence limits
def media(kind,size,dur,i):
    return q("insert into log_media(log_id,dog_id,kind,path,size_bytes,duration_s) values(%s,%s,%s,%s,%s,%s)",lid,ad,kind,f"{ad}/{lid}/{kind}-{i}",size,dur)
as_(U['alice'])
for i in range(3):media('photo',1000,None,i)
fails('4th photo rejected',"insert into log_media(log_id,dog_id,kind,path,size_bytes) values(%s,%s,'photo',%s,1000)",lid,ad,f"{ad}/{lid}/p4")
media('voice',1000,299,0);fails('2nd voice memo rejected',"insert into log_media(log_id,dog_id,kind,path,size_bytes,duration_s) values(%s,%s,'voice',%s,1000,10)",lid,ad,f"{ad}/{lid}/v2")
lid2=q("insert into logs(dog_id,author_id,log_date,duration_min,environment,outcome) values(%s,%s,current_date,5,'Home','Second') returning id",ad,U['alice'])[0][0]
fails('voice over 5 minutes rejected',"insert into log_media(log_id,dog_id,kind,path,size_bytes,duration_s) values(%s,%s,'voice',%s,1000,301)",lid2,ad,f"{ad}/{lid2}/v")
fails('video over 2 minutes rejected',"insert into log_media(log_id,dog_id,kind,path,size_bytes,duration_s) values(%s,%s,'video',%s,1000,121)",lid2,ad,f"{ad}/{lid2}/vid")
fails('video over 100MB rejected',"insert into log_media(log_id,dog_id,kind,path,size_bytes,duration_s) values(%s,%s,'video',%s,104857601,60)",lid2,ad,f"{ad}/{lid2}/vid")
fails('wrong path prefix rejected',"insert into log_media(log_id,dog_id,kind,path,size_bytes) values(%s,%s,'photo','other/x/1',100)",lid2,ad)
reset();q("update dogs set quota_mb=10 where id=%s",ad);as_(U['alice'])
fails('quota exceeded rejected',"insert into log_media(log_id,dog_id,kind,path,size_bytes,duration_s) values(%s,%s,'video',%s,%s,60)",lid2,ad,f"{ad}/{lid2}/big",10*1048576)
as_(U['bob']);fails('bob cannot attach media to alice log',"insert into log_media(log_id,dog_id,kind,path,size_bytes) values(%s,%s,'photo',%s,10)",lid,ad,f"{ad}/{lid}/evil")
ok('bob cannot read alice media',q("select count(*) from log_media")[0][0]==0)
as_(U['coach']);ok('coach can read alice media rows',q("select count(*) from log_media")[0][0]==4)
# --- storage
as_(U['alice']);q("insert into storage.objects(bucket_id,name) values('evidence',%s)",f"{ad}/{lid}/a.jpg")
fails('alice cannot upload into bob folder',"insert into storage.objects(bucket_id,name) values('evidence',%s)",f"{bd}/x/a.jpg")
fails('upload with non-uuid folder rejected',"insert into storage.objects(bucket_id,name) values('evidence','junk/a.jpg')")
ok('alice reads own file',q("select count(*) from storage.objects")[0][0]==1)
as_(U['bob']);ok('bob cannot read alice file',q("select count(*) from storage.objects")[0][0]==0)
ok('bob cannot delete alice file',q("delete from storage.objects where bucket_id='evidence'")==0)
as_(U['coach']);ok('coach can read assigned dog file',q("select count(*) from storage.objects")[0][0]==1)
fails('coach cannot upload evidence',"insert into storage.objects(bucket_id,name) values('evidence',%s)",f"{ad}/{lid}/c.jpg")
as_(U['coach2']);ok('other coach cannot read file',q("select count(*) from storage.objects")[0][0]==0)
# --- admin
as_(U['admin']);ok('admin sees all dogs and profiles',q("select count(*) from dogs")[0][0]==2 and q("select count(*) from profiles")[0][0]==5)
q("update profiles set role='coach' where id=%s",U['bob']);q("update dogs set coach_id=%s,quota_mb=500 where id=%s",U['coach2'],bd)
reset();ok('admin can change roles, assign coach, set quota',q("select role from profiles where id=%s",U['bob'])[0][0]=='coach' and q("select coach_id,quota_mb from dogs where id=%s",bd)[0]==(U['coach2'],500))
# --- data deletion
as_(U['alice']);q("delete from logs where handler is null") if False else None
n=q("delete from logs where dog_id=%s",ad);ok('client can delete own logs (media rows cascade)',n==2 and q("select count(*) from log_media")[0][0]==0)
# --- anonymous
as_(None,'anon')
for t in ['profiles','dogs','logs','log_media','feedback','goals','milestones']:
    try:q(f"select count(*) from public.{t}");ok('anon blocked on '+t,False)
    except Exception:ok('anon blocked on '+t,True)
print('\n%d/%d passed'%(sum(1 for _,p in res if p),len(res)))
