import os,secrets,hashlib,json,uuid
from datetime import datetime,timezone
from decimal import Decimal as D
from fastapi import FastAPI,Request,HTTPException,Response,Depends
from fastapi.responses import FileResponse,JSONResponse,StreamingResponse
from fastapi.staticfiles import StaticFiles
from .db import engine,q,rows,one,js,verify,ROOT
from .calculation import *
app=FastAPI(title='Nexora')
def fail(msg,code=400): raise HTTPException(code,msg)
def now(): return datetime.now(timezone.utc).replace(tzinfo=None)
def auth(request:Request):
 token=request.cookies.get('nx_session','')
 with engine.connect() as c:
  u=one(c,'SELECT u.id,u.login,u.full_name,COALESCE(s.active_role,u.role_code) role_code,u.department_id,d.name department FROM web_sessions s JOIN users u ON u.id=s.user_id LEFT JOIN departments d ON d.id=u.department_id WHERE s.token=:t AND s.expires_at>CURRENT_TIMESTAMP AND u.is_active=1',t=hashlib.sha256(token.encode()).hexdigest())
  if u:
   u['roles']=[x['role_code'] for x in rows(c,'SELECT role_code FROM user_roles WHERE user_id=:i ORDER BY role_code',i=u['id'])]
   if u['role_code'] not in u['roles']: u=None
 if not u: fail('Войдите в систему',401)
 return u
def role(u,*r):
 if u['role_code'] not in r: fail('Нет полномочий',403)
@app.middleware('http')
async def csrf(request,call_next):
 if request.method not in ('GET','HEAD','OPTIONS') and request.url.path.startswith('/api/') and request.headers.get('x-nexora')!='1': return JSONResponse({'detail':'Недопустимый запрос'},403)
 return await call_next(request)
@app.get('/api/health')
def health():
 with engine.connect() as c: q(c,'SELECT 1')
 return {'status':'ok'}
@app.post('/api/login')
def login(data:dict,response:Response):
 with engine.begin() as c:
  u=one(c,'SELECT * FROM users WHERE login=:l AND is_active=1',l=str(data.get('login',''))[:50]); p=str(data.get('password',''))
  if not u or len(p)>256 or not verify(p,u['password_hash']): fail('Неверный логин или пароль',401)
  token=secrets.token_urlsafe(32); q(c,'DELETE FROM web_sessions WHERE expires_at<=CURRENT_TIMESTAMP'); q(c,"INSERT INTO web_sessions(token,user_id,expires_at) VALUES (:t,:u,datetime(CURRENT_TIMESTAMP,'+8 hours'))",t=hashlib.sha256(token.encode()).hexdigest(),u=u['id'])
 response.set_cookie('nx_session',token,httponly=True,samesite='strict',secure=bool(os.getenv('RAILWAY_ENVIRONMENT')),max_age=28800)
 return {'ok':True}
@app.post('/api/logout')
def logout(request:Request,response:Response):
 with engine.begin() as c: q(c,'DELETE FROM web_sessions WHERE token=:t',t=hashlib.sha256(request.cookies.get('nx_session','').encode()).hexdigest())
 response.delete_cookie('nx_session'); return {'ok':True}
@app.get('/api/me')
def me(u=Depends(auth)): return u
@app.post('/api/me/role')
def switch_role(data:dict,request:Request,u=Depends(auth)):
 r=data.get('role_code')
 if r not in u['roles']:fail('Роль не назначена',403)
 with engine.begin() as c:q(c,'UPDATE web_sessions SET active_role=:r WHERE token=:t AND user_id=:u',r=r,t=hashlib.sha256(request.cookies.get('nx_session','').encode()).hexdigest(),u=u['id'])
 return {'ok':True}
@app.get('/api/reference')
def reference(u=Depends(auth),department_id:int|None=None):
 if u['role_code']=='INI' and department_id is not None: u=dict(u,department_id=department_id)
 with engine.connect() as c: return dict(departments=rows(c,'SELECT * FROM departments WHERE id IN (SELECT department_id FROM bi_department_scope WHERE user_id=:u)' if u['role_code']=='BI' else 'SELECT * FROM departments',u=u['id']),statuses=rows(c,'SELECT * FROM request_statuses'),tariffs=rows(c,'SELECT * FROM tariffs'),pools=rows(c,'SELECT id,name,is_demo FROM resource_pools WHERE id IN (SELECT pool_id FROM department_limits WHERE department_id=:d)' if u['role_code']=='INI' else 'SELECT id,name,is_demo FROM resource_pools',d=u['department_id']),catalog=rows(c,'SELECT category,name FROM web_catalog ORDER BY category,name'),allocations=rows(c,'SELECT * FROM resource_allocations WHERE department_id=:d',d=u['department_id']) if u['role_code']=='INI' else [],budget_numbers=rows(c,'SELECT number FROM web_budget_numbers WHERE department_id=:d',d=u['department_id']),current=one(c,'SELECT waf_services,neuro_users FROM v_bi_current_resources WHERE department_id=:d',d=u['department_id']))
def tariffmap(c,year):
 return {r['resource']:dict(r,price=D(str(r['price']))) for r in rows(c,'SELECT * FROM tariffs WHERE valid_from<=:d ORDER BY valid_from',d=f'{year}-01-01')}
def accessible(c,r,u):
 # BI sees aggregate analytics, not individual request cards or personal request data.
 if u['role_code']=='BI': return False
 if u['role_code']=='INI': return r['author_id']==u['id']
 if u['role_code']=='MGR': return r['version_no']>0 and (u['login']=='head' or bool(one(c,"SELECT user_id FROM request_assignments WHERE request_id=:i AND role_code='MGR' AND user_id=:u",i=r['id'],u=u['id'])))
 return u['role_code'] in ('OWN','DIR','APR','EXE') and bool(one(c,'SELECT user_id FROM request_assignments WHERE request_id=:i AND user_id=:u AND role_code=:r',i=r['id'],u=u['id'],r=u['role_code']))
def get(c,i,u):
 r=one(c,'SELECT r.*,d.name department,s.title status_title FROM requests r JOIN departments d ON d.id=r.department_id JOIN request_statuses s ON s.code=r.status WHERE r.id=:i',i=i)
 if not r: fail('Заявка не найдена',404)
 if not accessible(c,r,u): fail('Нет доступа к заявке',403)
 return r
def items(c,i): return rows(c,'SELECT * FROM request_items WHERE request_id=:i ORDER BY id',i=i)
def history(c,r,u,action,to=None,comment=None,changes=None,transition=None):
 q(c,'INSERT INTO request_history(request_id,actor_id,actor_kind,action,from_status,to_status,comment,changes,version_no,transition_code) VALUES(:i,:a,:k,:ac,:f,:t,:co,:ch,:v,:tr)',i=r['id'],a=u['id'] if u else None,k='user' if u else 'system',ac=action,f=r['status'],t=to or r['status'],co=comment,ch=js(changes) if changes is not None else None,v=r['version_no'],tr=transition)
def transition(c,r,u,code,comment=None):
 t=one(c,'SELECT * FROM workflow_transitions WHERE code=:code',code=code)
 if not t or t['from_status']!=r['status']: fail('Переход запрещён',409)
 if u and t['actor_role']!=u['role_code']: fail('Нет полномочий',403)
 if u is None and code not in ('T05','T06','T17','T20'): fail('Недопустимый системный переход',409)
 if t['reason_required'] and not str(comment or '').strip(): fail('Укажите причину')
 step={'S02':1,'S03':2,'S05':3,'S06':4}.get(t['to_status']); q(c,'UPDATE requests SET status=:s,current_step=:st WHERE id=:i',s=t['to_status'],st=step,i=r['id']); history(c,r,u,code,t['to_status'],comment,transition=code); r['status']=t['to_status']
def assign(c,r,rolecode):
 if rolecode=='OWN':
  # One assigned owner must cover all categories in the demo; fail closed otherwise.
  us=rows(c,"SELECT u.id FROM users u JOIN user_roles ur ON ur.user_id=u.id AND ur.role_code='OWN' WHERE u.is_active=1 AND NOT EXISTS (SELECT 1 FROM request_items i WHERE i.request_id=:i AND NOT EXISTS (SELECT 1 FROM resource_owner_assignments a WHERE a.category=i.category AND a.user_id=u.id)) ORDER BY u.id LIMIT 1",i=r['id'])
 else: us=rows(c,'SELECT u.id FROM users u JOIN user_roles ur ON ur.user_id=u.id WHERE ur.role_code=:r AND u.is_active=1 ORDER BY u.id LIMIT 1',r=rolecode)
 configured=one(c,'SELECT user_id FROM web_role_assignments WHERE role_code=:r AND department_id=:d',r=rolecode,d=r['department_id'])
 if rolecode=='MGR':
  us=rows(c,"SELECT u.id FROM users u JOIN user_roles ur ON ur.user_id=u.id WHERE ur.role_code='MGR' AND u.is_active=1 AND u.login='head' AND u.id<>:a",a=r['author_id'])
  configured=None
 elif rolecode=='OWN':
  us=rows(c,"SELECT u.id FROM users u JOIN user_roles ur ON ur.user_id=u.id AND ur.role_code='OWN' WHERE u.is_active=1 AND u.id<>:a AND NOT EXISTS (SELECT 1 FROM request_items i WHERE i.request_id=:i AND NOT EXISTS (SELECT 1 FROM resource_owner_assignments a WHERE a.category=i.category AND a.user_id=u.id)) ORDER BY u.id",i=r['id'],a=r['author_id'])
 else: us=rows(c,'SELECT u.id FROM users u JOIN user_roles ur ON ur.user_id=u.id WHERE ur.role_code=:r AND u.is_active=1 AND u.id<>:a ORDER BY u.id',r=rolecode,a=r['author_id'])
 if configured:
  us=[x for x in us if x['id']==configured['user_id']]
 if not us: fail('Не назначен подходящий сотрудник: '+rolecode)
 q(c,'INSERT OR IGNORE INTO request_assignments(request_id,version_no,role_code,user_id) VALUES(:i,:v,:r,:u)',i=r['id'],v=r['version_no'],r=rolecode,u=us[0]['id'])
 return us[0]['id']
def lock(c): q(c,'SELECT id FROM resource_pools ORDER BY id').all()
def estimate(c,data):
 try:
  year=num(data.get('planning_year',2027))
  if year!=2027: raise ValueError()
  year=int(year)
 except (ValueError,TypeError): fail('Допустим только плановый 2027 год')
 if not isinstance(data.get('items',[]),list) or len(data.get('items',[]))>30 or any(not isinstance(x,dict) for x in data.get('items',[])): fail('Некорректный список позиций')
 if len(data.get('items',[]))==1 and not data['items'][0].get('reason'): data['items'][0]['reason']=data.get('justification') or ''
 t=tariffmap(c,year); out=[]
 for i in data.get('items',[]):
  try:
   m=months_from_dates(i) if i.get('category')=='virtualization' else None; out.append(dict(pricing(i,t,m),months=m))
  except (ValueError,KeyError,TypeError,ArithmeticError): out.append(dict(annual=None,monthly=None,period=None,tokens=None,tariffs=[],confirmed=False))
 vals=[x['annual'] for x in out]; return dict(items=out,annual=sum(vals) if vals and all(x is not None for x in vals) else None,known=sum(x for x in vals if x is not None) if any(x is not None for x in vals) else None,errors=validate(data)[0],warnings=validate(data)[1],field_errors=field_errors(data))
def context_errors(c,data,dep):
 e={}
 if any(x.get('category') in ('waf','vipnet') for x in data.get('items',[])) and data.get('budget_number'):
  if not isinstance(data['budget_number'],str) or not one(c,'SELECT number FROM web_budget_numbers WHERE number=:n AND department_id=:d',n=data['budget_number'],d=dep): e['budget_number']='Номер отсутствует в справочнике бюджетов вашего подразделения'
 return e

def context_warnings(c,data,dep):
 e=[]; current=one(c,'SELECT waf_services,neuro_users FROM v_bi_current_resources WHERE department_id=:d',d=dep) or {}
 for n,i in enumerate(data.get('items',[]),1):
  k={'waf':'waf_services','neuro':'neuro_users'}.get(i.get('category')) if isinstance(i.get('category'),str) else None
  if k and current.get(k) is not None:
   try:
    if num(i.get('qty'))<current[k]: e.append(f'Позиция {n}: общий объём ниже текущего ({current[k]}). Обоснуйте сокращение; владелец должен проверить объём.')
   except ValueError: pass
 return e

def refresh_prices(c,r):
 ii=items(c,r['id']); t=tariffmap(c,r['planning_year']); vals=[]
 for x in ii:
  payload=dict(x,reported_cost=x['item_cost'] if x['category']=='vipnet' else None); p=pricing(payload,t,months_from_dates(x));vals.append(p['annual'])
  q(c,"UPDATE request_items SET item_cost=:a,cost_month=:m,review_state='pending' WHERE id=:i",a=p['annual'],m=p['monthly'],i=x['id'])
  q(c,'DELETE FROM item_tariff_snapshots WHERE item_id=:i',i=x['id'])
  for z in p['tariffs']: q(c,'INSERT INTO item_tariff_snapshots VALUES(:i,:t,:p,:period,:confirmed)',i=x['id'],t=z['id'],p=z['price'],period=z['period'],confirmed=z['is_confirmed'])
 total=sum(vals) if vals and all(v is not None for v in vals) else None
 q(c,'UPDATE requests SET total_cost=:a,budget_confirmed=0 WHERE id=:i',a=total,i=r['id']);r['total_cost']=total;r['budget_confirmed']=0
 return items(c,r['id'])

@app.post('/api/estimate')
def est(data:dict,u=Depends(auth)):
 role(u,'INI','OWN','BI')
 with engine.connect() as c:
  e=estimate(c,data)
  if u['role_code']=='INI':
   u=dict(u,department_id=data.get('department_id') or u['department_id'])
   e['field_errors'].update(context_errors(c,data,u['department_id']))
   e['warnings']+=context_warnings(c,data,u['department_id'])
   vm=[]
   for n,x in enumerate(data.get('items',[])):
    if x.get('category')!='virtualization':continue
    try:
     pool=one(c,'SELECT pool_id FROM department_limits WHERE department_id=:d AND (:p IS NULL OR pool_id=:p) ORDER BY pool_id LIMIT 1',d=u['department_id'],p=x.get('pool_id') or None)
     if not pool:e['field_errors'][f'items.{n}.pool_id']='Нет лимита выбранного пула';continue
     v=vector(x)
     if any(v) and not any(k.startswith(f'items.{n}.') and k.rsplit('.',1)[-1] in KEYS for k in e['field_errors']):vm.append(dict(x,pool_id=pool['pool_id']))
    except (ValueError,TypeError):continue
   if vm:e['availability']=balance_summary(c,dict(department_id=u['department_id']),vm)
  return e
@app.get('/api/requests')
def listing(source:str='all',u=Depends(auth)):
 role(u,'INI','MGR','OWN','DIR','APR','EXE')
 if source not in ('all','demo','app'): fail('Неизвестный источник')
 with engine.connect() as c: return [dict(r,categories=sorted({x['category'] for x in items(c,r['id'])})) for r in rows(c,'SELECT r.*,d.name department,s.title status_title,u.full_name author FROM requests r JOIN users u ON u.id=r.author_id JOIN departments d ON d.id=r.department_id JOIN request_statuses s ON s.code=r.status ORDER BY r.id DESC') if accessible(c,r,u) and (source=='all' or r['source_type']==source)]
def actions(c,r,u):
 if u['role_code']=='BI': return []
 if r['author_id']==u['id'] and u['role_code']!='INI': return []
 if u['role_code']=='MGR':
  if u['login']!='head' or not one(c,"SELECT user_id FROM request_assignments WHERE request_id=:i AND version_no=:v AND role_code='MGR' AND user_id=:u",i=r['id'],v=r['version_no'],u=u['id']):return []
 if u['role_code'] in ('OWN','DIR','APR','EXE') and not one(c,'SELECT user_id FROM request_assignments WHERE request_id=:i AND version_no=:v AND role_code=:r AND user_id=:u',i=r['id'],v=r['version_no'],r=u['role_code'],u=u['id']): return []
 return [x['code'] for x in rows(c,'SELECT code FROM workflow_transitions WHERE from_status=:s AND actor_role=:r',s=r['status'],r=u['role_code'])]
def execution_facts(c,i):
 facts=rows(c,'SELECT f.* FROM fulfillment_events f JOIN request_items i ON i.id=f.item_id WHERE i.request_id=:i ORDER BY f.id',i=i)
 by_key={f['external_key']:f for f in facts}; by_id={f['id']:f for f in facts}
 for h in rows(c,"SELECT action,changes FROM request_history WHERE request_id=:i AND action IN ('fact','actual_cost') ORDER BY id",i=i):
  try: d=json.loads(h['changes'] or '{}')
  except (ValueError,TypeError): continue
  if not isinstance(d,dict): continue
  f=by_key.get(d.get('external_key')) if h['action']=='fact' else by_id.get(d.get('event_id'))
  if f is None: continue
  prices={k:d.get('price_'+k) for k in KEYS} if h['action']=='fact' else d.get('resource_prices') or {}
  f['resource_prices']={k:v for k,v in prices.items() if v not in (None,'')}
 return facts
@app.get('/api/requests/{i}')
def detail(i:int,u=Depends(auth)):
 with engine.connect() as c:
  r=get(c,i,u); ii=items(c,i); availability=None
  if any(x['category']=='virtualization' for x in ii) and r['status'] in ('S02','S03','S04','S05','S06'):
   availability=dict(balance_summary(c,r),waiting=waiting(c,r))
  plans=[]
  for x in ii:
   a=one(c,'SELECT * FROM item_approvals WHERE item_id=:i',i=x['id'])
   if not a:continue
   f=one(c,'SELECT SUM(qty) qty,SUM(vcpu) vcpu,SUM(ram_gb) ram_gb,SUM(hdd_gb) hdd_gb,SUM(actual_cost) actual_cost FROM fulfillment_events WHERE item_id=:i',i=x['id'])
   for k in (KEYS if x['category']=='virtualization' else ('qty',)):
    p=a['approved_'+k];p=1 if p is None and x['category']=='vipnet' else p
    if p is None:continue
    p=D(str(p));done=D(str(f[k] or 0));plans.append(dict(item_id=x['id'],key=k,approved=p,fulfilled=done,remaining=max(D(0),p-done),percent=money(done*100/p) if p else None))
  return dict(request=r,items=ii,availability=availability,plan_fact=plans,budget=one(c,'SELECT * FROM v_bi_request_budget WHERE request_id=:i',i=i),tariffs=rows(c,'SELECT s.*,t.resource FROM item_tariff_snapshots s JOIN request_items i ON i.id=s.item_id JOIN tariffs t ON t.id=s.tariff_id WHERE i.request_id=:i',i=i),position_reviews=rows(c,'SELECT * FROM web_position_reviews WHERE request_id=:i ORDER BY version_no,item_id',i=i),version_tariffs=rows(c,'SELECT s.*,t.resource FROM web_version_tariffs s JOIN tariffs t ON t.id=s.tariff_id WHERE s.request_id=:i',i=i),actions=actions(c,r,u),history=rows(c,'SELECT h.*,u.full_name FROM request_history h LEFT JOIN users u ON u.id=h.actor_id WHERE request_id=:i ORDER BY h.id DESC',i=i),versions=rows(c,'SELECT * FROM request_versions WHERE request_id=:i ORDER BY version_no DESC',i=i),facts=execution_facts(c,i))
def save(c,data,u,i=None,source='app',audit_actor=None):
 role(u,'INI'); lock(c)
 dep=data.get('department_id') or u['department_id']
 if not one(c,'SELECT id FROM departments WHERE id=:d',d=dep): fail('Выберите подразделение')
 u=dict(u,department_id=int(dep))
 if data.get('need_type','new') not in ('new','change','release'): fail('Неизвестный тип операции')
 if data.get('need_type','new')!='new': fail('Изменение и возврат требуют подтверждённого источника выделения; в этой версии доступен новый запрос')
 try:
  year=num(data.get('planning_year',2027)); raw_months=data.get('period_months'); months=num(raw_months) if raw_months not in (None,'') else None
  if months is not None and months!=int(months): raise ValueError()
  year=int(year) if year==int(year) else None; months=int(months) if months is not None else None
  if year!=2027 or (months is not None and not 1<=months<=12): raise ValueError()
 except (ValueError,TypeError,ArithmeticError): fail('Некорректный год или период')
 if not isinstance(data.get('items'),list) or any(not isinstance(x,dict) for x in data['items']): fail('Некорректный список позиций')
 if len(data.get('items',[]))>30: fail('Максимум 30 позиций')
 if len(data['items'])==1 and not data['items'][0].get('reason'): data['items'][0]['reason']=data.get('justification') or ''
 fields=field_errors(data)
 if data.get('submit') is True: fields.update(context_errors(c,data,u['department_id']))
 if fields and data.get('submit') is True: fail(list(fields.values()))
 # Drafts may be incomplete but supplied values must have valid primitive types.
 for k in ('contact','justification','budget_number'):
  if data.get(k) is not None and not isinstance(data[k],str): fail('Некорректное поле '+k)
 for x in data['items']:
  for k in ('name','reason','start_date','end_date','employees','expected_effect'):
   if x.get(k) is not None and not isinstance(x[k],str): fail('Некорректное поле позиции '+k)
  for k in ('vcpu','ram_gb','hdd_gb','qty','unit_price','reported_cost','tokens_per_employee_day'):
   if x.get(k) not in (None,''):
    try: num(x[k])
    except ValueError as ex: fail(str(ex))
 # A draft can have empty fields, but not oversized or incorrectly typed supplied values.
 for k,msg in fields.items():
  if 'слишком длинное' in msg: fail(msg)
  if k.startswith('items.'):
   _,idx,f=k.split('.',2); x=data['items'][int(idx)]
   if f in ('vcpu','ram_gb','hdd_gb','qty','unit_price','reported_cost','tokens_per_employee_day','quarter') and x.get(f) not in (None,'') and ('допустимо' in msg or 'знаков после' in msg): fail(msg)
 derived=[months_from_dates(x) for x in data['items'] if x.get('category')=='virtualization']
 if derived: months=max(derived) if all(x is not None for x in derived) else None
 e=estimate(c,data); old=None
 if i:
  r=get(c,i,u)
  if r['status'] not in ('S01','S07') or type(data.get('version_no')) is not int or data.get('version_no')!=r['version_no']: fail('Редактирование запрещено или версия устарела',409)
  old=dict(request=r,items=items(c,i)); q(c,'DELETE FROM item_tariff_snapshots WHERE item_id IN (SELECT id FROM request_items WHERE request_id=:i)',i=i); q(c,'DELETE FROM request_items WHERE request_id=:i',i=i)
  q(c,'UPDATE requests SET department_id=:dep,contact=:co,justification=:j,planning_year=:y,period_months=:m,budget_number=:b,total_cost=:t,budget_confirmed=0 WHERE id=:i',dep=u['department_id'],co=data.get('contact'),j=data.get('justification') or '',y=year,m=months,b=data.get('budget_number') or None,t=e['annual'],i=i)
 else:
  i=q(c,"INSERT INTO requests(number,author_id,department_id,status,planning_year,justification,contact,period_months,budget_number,total_cost,need_type,source_type) VALUES(:n,:a,:d,'S01',:y,:j,:co,:m,:b,:t,'new',:source)",source=source,n='REQ-'+str(year)+'-'+uuid.uuid4().hex[:8].upper(),a=u['id'],d=u['department_id'],y=year,j=data.get('justification') or '',co=data.get('contact'),m=months,b=data.get('budget_number') or None,t=e['annual']).lastrowid
 for x,p in zip(data.get('items',[]),e['items']):
  cat=x.get('category');
  if not isinstance(cat,str) or cat not in CATEGORIES: fail('Неизвестная категория')
  def n(k): return num(x[k]) if x.get(k) not in (None,'') else None
  try:
   qty=n('qty'); v=vector(x) if cat=='virtualization' else (None,None,None); price=n('unit_price'); tokens=n('tokens_per_employee_day'); quarter=int(x['quarter']) if x.get('quarter') else None
   if qty is None and cat not in ('virtualization','vipnet'): qty=0
   if qty is not None and qty!=int(qty): raise ValueError()
   if quarter is not None and not 1<=quarter<=4: raise ValueError()
   pool=None
   if cat=='virtualization':
    found=one(c,'SELECT pool_id FROM department_limits WHERE department_id=:d AND (:p IS NULL OR pool_id=:p) ORDER BY pool_id LIMIT 1',d=u['department_id'],p=x.get('pool_id') or None)
    if not found: fail('Для этого подразделения нет лимита выбранного пула')
    pool=found['pool_id']
   ix=q(c,'INSERT INTO request_items(request_id,category,name,qty,pool_id,vcpu,ram_gb,hdd_gb,quarter,employees,unit_price,reason,item_cost,cost_month,start_date,end_date,tokens_per_employee_day,expected_effect,quantity_basis,budget_owner_department_id) VALUES(:i,:cat,:name,:qty,:pool,:v,:r,:h,:qu,:emp,:pr,:reason,:cost,:mo,:sd,:ed,:tok,:eff,:basis,:bd)',i=i,cat=cat,name=x.get('name') or '',qty=qty,pool=pool,v=v[0],r=v[1],h=v[2],qu=quarter,emp=x.get('employees'),pr=price,reason=x.get('reason') or '',cost=p['annual'],mo=p['monthly'],sd=x.get('start_date') or None,ed=x.get('end_date') or None,tok=tokens,eff=x.get('expected_effect'),basis='total' if cat in ('waf','neuro') else 'additional' if cat=='virtualization' else 'unknown',bd=5 if cat=='neuro' else u['department_id']).lastrowid
  except (ValueError,TypeError): fail('Некорректные параметры позиции')
  for t in p['tariffs']: q(c,'INSERT INTO item_tariff_snapshots VALUES(:i,:t,:p,:period,:confirmed)',i=ix,t=t['id'],p=t['price'],period=t['period'],confirmed=t['is_confirmed'])
 r=get(c,i,u); history(c,r,audit_actor or u,'save',changes={'before':old,'after':dict(request=r,items=items(c,i))}); return i
@app.post('/api/requests')
def create(data:dict,u=Depends(auth)):
 source=data.get('source_type','app')
 if source not in ('app','demo'): fail('Недопустимый источник заявки')
 with engine.begin() as c: return {'id':save(c,data,u,source=source)}
@app.put('/api/requests/{i}')
def edit(i:int,data:dict,u=Depends(auth)):
 with engine.begin() as c: return {'id':save(c,data,u,i)}
def free_vector(c,table,where,**args):
 z=one(c,'SELECT vcpu_free,ram_free,hdd_free FROM '+table+' WHERE '+where,**args)
 return tuple(D(str(z[k])).quantize(D('.000001')) for k in ('vcpu_free','ram_free','hdd_free')) if z else (D(0),)*3

def need_by_pool(ii):
 result={}
 for i in ii:
  if i['category']!='virtualization':continue
  p=i['pool_id'];v=vector(i);result[p]=tuple(a+b for a,b in zip(result.get(p,(D(0),)*3),v))
 return result

def balances(c,r,ii=None):
 result=[]
 for pool,need in need_by_pool(items(c,r['id']) if ii is None else ii).items():
  df=free_vector(c,'v_department_available','pool_id=:p AND department_id=:d',p=pool,d=r['department_id']);ff=free_vector(c,'v_help_fund_available','pool_id=:p',p=pool);pf=free_vector(c,'v_pool_available','id=:p',p=pool)
  own,fund,missing=coverage(need,df,ff,pf)
  result.append(dict(pool_id=pool,pool_name=one(c,'SELECT name FROM resource_pools WHERE id=:p',p=pool)['name'],need=need,own=own,fund=fund,missing=missing,department_free=df,fund_free=ff,physical_free=pf,fund_after=tuple(a-b for a,b in zip(ff,fund))))
 return result

def balance_summary(c,r,ii=None):
 a=balances(c,r,ii)
 return dict(pools=a,**{k:tuple(sum((x[k][j] for x in a),D(0)) for j in range(3)) for k in ('need','own','fund','missing')},is_demo=True)

def waiting(c,r):
 # Simulate the earlier feasible demands against current unreserved balances. A later
 # request waits only if its own/fund/physical coverage would actually change.
 for b in balances(c,r):
  p=b['pool_id'];physical=b['physical_free'];fund=b['fund_free'];depts={r['department_id']:b['department_free']};baseline=(b['own'],b['fund'],b['missing'])
  earlier=rows(c,'SELECT DISTINCT request_id,department_id FROM v_fifo_candidates WHERE pool_id=:p AND (submitted_at<:t OR (submitted_at=:t AND request_id<:i)) ORDER BY submitted_at,request_id',p=p,i=r['id'],t=r['submitted_at'])
  for e in earlier:
   dep=e['department_id'];need=need_by_pool(items(c,e['request_id'])).get(p,(D(0),)*3)
   if dep not in depts:depts[dep]=free_vector(c,'v_department_available','pool_id=:p AND department_id=:d',p=p,d=dep)
   own,f,m=coverage(need,depts[dep],fund,physical)
   # Requests that cannot be covered at all will be returned, not reserve a partial quantity.
   if any(m):continue
   depts[dep]=tuple(a-z for a,z in zip(depts[dep],own));fund=tuple(a-z for a,z in zip(fund,f));physical=tuple(a-z-w for a,z,w in zip(physical,own,f))
  if coverage(b['need'],depts[r['department_id']],fund,physical)!=baseline:return True
 return False

def queue(c):
 for r in rows(c,"SELECT * FROM requests WHERE status='S04' ORDER BY submitted_at,id"):
  if waiting(c,r): continue
  b=balance_summary(c,r)
  if any(b['missing']): transition(c,r,None,'T17','Недостаточно физического остатка или фонда')
  elif any(b['fund']): transition(c,r,None,'T05'); assign(c,r,'DIR')
  else: transition(c,r,None,'T06'); assign(c,r,'APR')

def reserve(c,r,p,own,fund):
 left=list(own)
 for i in items(c,r['id']):
  if i['category']!='virtualization' or i['pool_id']!=p: continue
  v=vector(i); a=tuple(min(x,y) for x,y in zip(v,left)); b=tuple(x-y for x,y in zip(v,a)); left=[x-y for x,y in zip(left,a)]
  for source,x in [('department',a),('help_fund',b)]:
   if any(x): q(c,'INSERT INTO resource_reservations(request_id,pool_id,vcpu,ram_gb,hdd_gb,funding_source,version_no,item_id) VALUES(:i,:p,:v,:r,:h,:s,:ver,:it)',i=r['id'],p=p,v=x[0],r=x[1],h=x[2],s=source,ver=r['version_no'],it=i['id'])
def submit_request(c,r,u,code,registrar=None):
 i=r['id']; ii=items(c,i)
 payload=dict(r,items=[dict(x,reported_cost=x['item_cost'] if x['category']=='vipnet' else None) for x in ii]); errors,warnings=validate(payload)
 if any(x['category'] in ('waf','vipnet') for x in ii) and not one(c,'SELECT number FROM web_budget_numbers WHERE number=:n AND department_id=:d',n=r['budget_number'],d=r['department_id']): errors.append('Номер бюджета не найден в демонстрационном справочнике')
 errors=list(dict.fromkeys(errors+list(field_errors(payload).values())+list(context_errors(c,payload,r['department_id']).values())))
 if errors: fail(errors)
 ii=refresh_prices(c,r)
 ver=r['version_no']+1; stamp=now(); q(c,'UPDATE requests SET version_no=:v,submitted_at=:t WHERE id=:i',v=ver,t=stamp,i=i); r['version_no']=ver;r['submitted_at']=stamp
 snap=dict(request=r,items=ii,tariffs=rows(c,'SELECT s.* FROM item_tariff_snapshots s JOIN request_items i ON i.id=s.item_id WHERE i.request_id=:i',i=i)); q(c,'INSERT INTO request_versions VALUES(:i,:v,:t,:u,:s)',i=i,v=ver,t=stamp,u=(registrar or u)['id'],s=js(snap))
 ordinal={x['id']:n for n,x in enumerate(ii,1)}
 for t in snap['tariffs']:q(c,'INSERT INTO web_version_tariffs VALUES(:i,:v,:n,:t,:p,:period,:confirmed)',i=i,v=ver,n=ordinal[t['item_id']],t=t['tariff_id'],p=t['price'],period=t['period'],confirmed=t['is_confirmed'])
 assign(c,r,'MGR')
 if registrar:
  q(c,"UPDATE requests SET status='S02',current_step=1 WHERE id=:i",i=i)
  history(c,r,registrar,'import_submit','S02',comment='Регистрация потребности из Excel руководителем')
 else: transition(c,r,u,code)

@app.post('/api/requests/{i}/action')
def act(i:int,data:dict,u=Depends(auth)):
 with engine.begin() as c:
  lock(c); r=get(c,i,u); code=data.get('code'); comment=data.get('comment'); ii=items(c,i)
  if code not in actions(c,r,u): fail('Действие недоступно',403)
  if type(data.get('version_no')) is not int or data.get('version_no')!=r['version_no']: fail('Версия устарела',409)
  if comment is not None and (not isinstance(comment,str) or len(comment)>2000): fail('Комментарий должен быть текстом до 2000 символов')
  if code in ('T01','T12'):
   submit_request(c,r,u,code)
  elif code=='T02': transition(c,r,u,code); assign(c,r,'OWN')
  elif code in ('T03','T04'):
   has=any(x['category']=='virtualization' for x in ii)
   if (code=='T03')!=has: fail('Неверная ветка согласования')
   if data.get('confirmed') is not True or not str(comment or '').strip(): fail('Подтвердите проверку состава, цены и обоснования с комментарием')
   for z in data.get('reviews') or []:
    x=next((x for x in ii if x['id']==z.get('item_id')),None)
    if x and x['category'] in ('equipment','software') and z.get('unit_price') not in (None,''):
     try: price=num(z['unit_price']); cost=money(price*num(x['qty']))
     except (ValueError,TypeError,ArithmeticError): fail('Некорректная цена')
     q(c,'UPDATE request_items SET unit_price=:p,item_cost=:a WHERE id=:i',p=price,a=cost,i=x['id'])
   ii=items(c,r['id'])
   if any(x['item_cost'] is None for x in ii): fail('Стоимость не определена; верните на доработку')
   q(c,'UPDATE requests SET total_cost=:t WHERE id=:i',t=sum(D(str(x['item_cost'])) for x in ii),i=i)
   if any(x['category'] in ('virtualization','neuro','waf') and not one(c,'SELECT item_id FROM item_tariff_snapshots WHERE item_id=:i GROUP BY item_id HAVING MIN(is_confirmed)=1',i=x['id']) for x in ii): fail('Тариф не подтверждён')
   reviews=data.get('reviews')
   if reviews is None and len(ii)==1:reviews=[dict(item_id=ii[0]['id'],decision='confirmed',note=comment)]
   if not isinstance(reviews,list) or len(reviews)!=len(ii) or any(not isinstance(z,dict) or type(z.get('item_id')) is not int for z in reviews) or {z['item_id'] for z in reviews}!={x['id'] for x in ii}:fail('Подтвердите каждую позицию отдельно')
   for z in reviews:
    if z.get('decision')!='confirmed' or not isinstance(z.get('note'),str) or not z['note'].strip() or len(z['note'])>1000:fail('Для каждой позиции необходимо основание подтверждения')
    q(c,"INSERT INTO web_position_reviews(request_id,version_no,item_id,user_id,decision,note) VALUES(:i,:v,:it,:u,'confirmed',:n)",i=i,v=r['version_no'],it=z['item_id'],u=u['id'],n=z['note'])
    q(c,"UPDATE request_items SET review_state='confirmed',is_domestic=CASE WHEN category IN ('equipment','software') THEN 1 ELSE is_domestic END WHERE id=:it",it=z['item_id'])
   history(c,r,u,'position_review',comment=comment,changes=reviews)
   q(c,'UPDATE requests SET budget_confirmed=1 WHERE id=:i',i=i); transition(c,r,u,code,comment); 
   if not has: assign(c,r,'APR')
  elif code=='T15':
   reviews=data.get('reviews') or []
   if not isinstance(reviews,list) or any(not isinstance(z,dict) or z.get('item_id') not in {x['id'] for x in ii} or not isinstance(z.get('note'),str) or len(z['note'])>1000 for z in reviews):fail('Некорректное замечание по позиции')
   if len({z['item_id'] for z in reviews})!=len(reviews):fail('Повторная позиция')
   for z in reviews:
    if z['note'].strip():q(c,"INSERT INTO web_position_reviews(request_id,version_no,item_id,user_id,decision,note) VALUES(:i,:v,:it,:u,'return',:n)",i=i,v=r['version_no'],it=z['item_id'],u=u['id'],n=z['note'])
   if reviews:history(c,r,u,'position_review',comment=comment,changes=reviews)
   transition(c,r,u,code,comment)
  elif code=='T07':
   bb=balances(c,r)
   if any(any(b['missing']) for b in bb): fail('Резерв уже недостаточен; верните заявку')
   for b in bb:
    f=b['fund']
    if any(f): q(c,'INSERT INTO fund_permissions(request_id,version_no,pool_id,director_id,allowed_vcpu,allowed_ram,allowed_hdd) VALUES(:i,:v,:p,:u,:a,:b,:h)',i=i,v=r['version_no'],p=b['pool_id'],u=u['id'],a=f[0],b=f[1],h=f[2])
   transition(c,r,u,code,comment); assign(c,r,'APR')
  elif code=='T08':
   b=one(c,'SELECT * FROM v_bi_request_budget WHERE request_id=:i',i=i)
   if not b['budget_ready'] or b['confirmed_cost'] is None or r['total_cost'] is None or money(D(str(b['confirmed_cost'])))!=money(D(str(r['total_cost']))) or one(c,'SELECT COUNT(*) n FROM v_bi_item_budget b JOIN request_items i ON i.id=b.item_id WHERE b.request_id=:i AND (b.estimated_annual_cost IS NULL OR i.item_cost IS NULL OR ABS(b.estimated_annual_cost-i.item_cost)>0.005)',i=i)['n']: fail('Бюджет не подтверждён')
   if any(x['category']=='virtualization' for x in ii):
    if waiting(c,r): return {'status':r['status'],'message':'Ожидание более ранней заявки FIFO'}
    bb=balances(c,r)
    for b in bb:
     p=b['pool_id'];f=b['fund'];perm=one(c,'SELECT * FROM fund_permissions WHERE request_id=:i AND version_no=:v AND pool_id=:p',i=i,v=r['version_no'],p=p); allowed=tuple(perm[k] for k in ('allowed_vcpu','allowed_ram','allowed_hdd')) if perm else (D(0),)*3
     if any(b['missing']) or any(x>y for x,y in zip(f,allowed)):
      transition(c,r,None,'T20','Изменились остатки или разрешение фонда'); queue(c); return {'status':r['status']}
    for b in bb:reserve(c,r,b['pool_id'],b['own'],b['fund'])
   for x in ii: q(c,'INSERT INTO item_approvals VALUES(:i,:q,:v,:r,:h,:co,:t)',i=x['id'],q=x['qty'],v=x['vcpu'],r=x['ram_gb'],h=x['hdd_gb'],co=x['item_cost'],t=now())
   ex=assign(c,r,'EXE'); q(c,'UPDATE requests SET approved_at=:t,executor_id=:e WHERE id=:i',t=now(),e=ex,i=i); transition(c,r,u,code)
  elif code=='T10': fail('Используйте фиксацию факта по позициям')
  elif code=='T11':
   if not full_fact(c,i): fail('Нельзя закрыть: исполнены не все позиции',409)
   transition(c,r,u,code); q(c,'UPDATE requests SET closed_at=:t WHERE id=:i',t=now(),i=i)
  else: transition(c,r,u,code,comment)
  queue(c); result={'status':one(c,'SELECT status FROM requests WHERE id=:i',i=i)['status']}
  if code in ('T01','T12'):
   result['manager']=one(c,"SELECT u.login,u.full_name FROM request_assignments a JOIN users u ON u.id=a.user_id WHERE a.request_id=:i AND a.version_no=:v AND a.role_code='MGR'",i=i,v=r['version_no'])
  return result
def full_fact(c,i):
 complete=True
 for x in items(c,i):
  s=one(c,'SELECT COALESCE(SUM(vcpu),0) vcpu,COALESCE(SUM(ram_gb),0) ram_gb,COALESCE(SUM(hdd_gb),0) hdd_gb,COALESCE(SUM(qty),0) qty FROM fulfillment_events WHERE item_id=:i',i=x['id']); complete=complete and (all(D(str(s[k]))+D('.0000001')>=D(str(x[k])) for k in KEYS) if x['category']=='virtualization' else s['qty']>=(x['qty'] if x['qty'] is not None else 1) and bool(one(c,"SELECT id FROM fulfillment_events WHERE item_id=:i AND event_type='allocate' LIMIT 1",i=x['id'])))
 return complete and bool(items(c,i))
@app.post('/api/requests/{i}/fact')
def fact(i:int,data:dict,u=Depends(auth)):
 role(u,'EXE')
 with engine.begin() as c:
  lock(c); r=get(c,i,u)
  if r['status']!='S10' or r['executor_id']!=u['id'] or type(data.get('version_no')) is not int or data.get('version_no')!=r['version_no']: fail('Фиксация недоступна',409)
  x=one(c,'SELECT * FROM request_items WHERE id=:x AND request_id=:i',x=data.get('item_id'),i=i)
  if not x: fail('Позиция не найдена')
  key=data.get('external_key')
  if not isinstance(key,str) or not key.strip() or len(key)>100: fail('Некорректный ключ операции')
  old=one(c,'SELECT item_id FROM fulfillment_events WHERE external_key=:k',k=key)
  if old:
   if old['item_id']!=x['id']: fail('Ключ уже использован',409)
   return {'status':r['status']}
  try:
   v=vector(data) if x['category']=='virtualization' else (D(0),)*3; qty=num(data.get('qty') or 0) if x['category']!='virtualization' else None; cost=fulfillment_cost(data,qty,x['category']=='virtualization')
   if x['category']=='virtualization' and any(v) and cost is None: raise ValueError('Укажите фактические цены всех выдаваемых ресурсов')
  except ValueError as e: fail(str(e))
  sums=one(c,'SELECT COALESCE(SUM(vcpu),0) vcpu,COALESCE(SUM(ram_gb),0) ram_gb,COALESCE(SUM(hdd_gb),0) hdd_gb,COALESCE(SUM(qty),0) qty FROM fulfillment_events WHERE item_id=:i',i=x['id'])
  if x['category']=='virtualization':
   if v[0]!=int(v[0]) or any(a!=a.quantize(D('.001')) for a in v): fail('vCPU — целое число, RAM/HDD — до 3 знаков после запятой')
   if not any(v) or any(D(str(sums[k]))+a>D(str(x[k]))+D('.0000001') for k,a in zip(KEYS,v)): fail('Факт превышает утверждённый объём или пуст')
   remaining=list(v)
   for z in rows(c,'SELECT * FROM resource_reservations WHERE item_id=:i AND released_at IS NULL ORDER BY id',i=x['id']):
    alloc=tuple(min(a,z[k]) for a,k in zip(remaining,KEYS)); remaining=[a-b for a,b in zip(remaining,alloc)]
    if not any(a>D('.0000001') for a in alloc): continue
    a,b,h=alloc; args=dict(a=a,b=b,h=h,p=z['pool_id'],d=r['department_id'],id=z['id'])
    q(c,'UPDATE resource_pools SET vcpu_used=vcpu_used+:a,ram_used=ram_used+:b,hdd_used=hdd_used+:h WHERE id=:p',**args);q(c,'UPDATE department_resources SET vcpu=vcpu+:a,ram_gb=ram_gb+:b,hdd_gb=hdd_gb+:h WHERE department_id=:d',**args)
    if z['funding_source']=='help_fund':
     q(c,'UPDATE resource_help_fund SET vcpu_used=vcpu_used+:a,ram_used=ram_used+:b,hdd_used=hdd_used+:h WHERE pool_id=:p',**args);q(c,'UPDATE department_limits SET fund_vcpu_used=fund_vcpu_used+:a,fund_ram_used=fund_ram_used+:b,fund_hdd_used=fund_hdd_used+:h WHERE pool_id=:p AND department_id=:d',**args)
    q(c,'UPDATE resource_reservations SET vcpu=vcpu-:a,ram_gb=ram_gb-:b,hdd_gb=hdd_gb-:h WHERE id=:id',**args);q(c,'UPDATE resource_reservations SET released_at=CURRENT_TIMESTAMP WHERE id=:id AND ABS(vcpu)<0.0000001 AND ABS(ram_gb)<0.0000001 AND ABS(hdd_gb)<0.0000001',**args)
    q(c,"INSERT INTO resource_allocations(department_id,pool_id,item_id,reservation_id,funding_source,vcpu,ram_gb,hdd_gb,allocated_at,source_type) VALUES(:d,:p,:it,:id,:s,:a,:b,:h,CURRENT_TIMESTAMP,:source)",source=r['source_type'],it=x['id'],s=z['funding_source'],**args)
   if any(a>D('.0000001') for a in remaining): fail('Резерв не соответствует факту',409)
  elif qty!=int(qty) or (qty<=0 and x['qty']!=0): fail('Укажите положительное целое количество')
  elif sums['qty']+qty>(x['qty'] if x['qty'] is not None else 1): fail('Факт превышает остаток утверждённого количества')
  q(c,"INSERT INTO fulfillment_events(item_id,external_key,event_type,occurred_at,qty,vcpu,ram_gb,hdd_gb,actual_cost,source_type,actor_id) VALUES(:i,:k,'allocate',:t,:q,:v,:r,:h,:co,:source,:u)",source=r['source_type'],i=x['id'],k=key,t=now(),q=qty,v=v[0],r=v[1],h=v[2],co=cost,u=u['id']);history(c,r,u,'fact',changes=data)
  if full_fact(c,i): transition(c,r,u,'T10')
  return {'status':r['status']}
@app.post('/api/requests/{i}/fact/{event_id}/price')
def correct_fact_price(i:int,event_id:int,data:dict,u=Depends(auth)):
 role(u,'EXE')
 with engine.begin() as c:
  lock(c); r=get(c,i,u)
  if r['executor_id']!=u['id'] or r['status'] not in ('S10','S11','S12'): fail('Коррекция недоступна',403)
  f=one(c,"SELECT f.*,x.category FROM fulfillment_events f JOIN request_items x ON x.id=f.item_id WHERE f.id=:e AND x.request_id=:i AND f.event_type='allocate'",e=event_id,i=i)
  if not f: fail('Операция не найдена')
  note=str(data.get('note') or '').strip()
  if not note or len(note)>1000: fail('Укажите основание исправления')
  try:
   if f['category']=='virtualization':
    amount=fulfillment_cost({**data,**{k:f[k] for k in KEYS}},None,True)
   elif f['qty'] and f['qty']>0:
    amount=fulfillment_cost({'unit_price':data.get('unit_price')},D(str(f['qty'])))
   else: amount=fulfillment_cost({'actual_cost':data.get('actual_cost')},None)
   if amount is None: raise ValueError('Укажите стоимость')
  except ValueError as e: fail(str(e))
  q(c,'UPDATE fulfillment_events SET actual_cost=:a WHERE id=:e',a=amount,e=event_id)
  history(c,r,u,'actual_cost',comment=note,changes=dict(event_id=event_id,old_actual_cost=f['actual_cost'],actual_cost=amount,unit_price=data.get('unit_price'),resource_prices={k:data.get('price_'+k) for k in KEYS}))
  return {'ok':True}
@app.post('/api/requests/{i}/cost')
def add_cost(i:int,data:dict,u=Depends(auth)):
 role(u,'EXE')
 with engine.begin() as c:
  r=get(c,i,u)
  if r['executor_id']!=u['id'] or r['status'] not in ('S10','S11','S12') or data.get('version_no')!=r['version_no']:fail('Внесение фактических расходов недоступно',403)
  it=one(c,'SELECT id FROM request_items WHERE id=:it AND request_id=:i',it=data.get('item_id'),i=i)
  if not it:fail('Позиция не найдена',404)
  try:amount=money(num(data.get('actual_cost')))
  except ValueError:fail('Укажите корректную сумму')
  key=data.get('external_key');note=data.get('note')
  if not isinstance(key,str) or not key or len(key)>100 or not isinstance(note,str) or not note.strip() or len(note)>1000:fail('Укажите основание и ключ операции')
  old=one(c,'SELECT item_id,event_type,actual_cost FROM fulfillment_events WHERE external_key=:k',k=key)
  if old:
   if old['item_id']!=it['id'] or old['event_type']!='cost' or D(str(old['actual_cost']))!=amount:fail('Ключ уже использован для другой операции',409)
   return {'ok':True}
  q(c,"INSERT INTO fulfillment_events(item_id,external_key,event_type,occurred_at,actual_cost,source_type,actor_id) VALUES(:i,:k,'cost',:t,:co,:s,:u)",i=it['id'],k=key,t=now(),co=amount,s=r['source_type'],u=u['id'])
  history(c,r,u,'actual_cost',comment=note,changes=dict(item_id=it['id'],actual_cost=amount))
 return {'ok':True}

def admin_audit(c,u,action,data):q(c,'INSERT INTO web_admin_audit(actor_id,action,details) VALUES(:u,:a,:d)',u=u['id'],a=action,d=js(data))
@app.get('/api/admin')
def admin_settings(u=Depends(auth)):
 role(u,'ADM')
 with engine.connect() as c:
  users=rows(c,'SELECT u.id,u.login,u.full_name,u.department_id,d.name department,u.role_code,u.is_active FROM users u LEFT JOIN departments d ON d.id=u.department_id ORDER BY u.id')
  users=[x for x in users if not (x['login'].startswith('head_pc_') or x['login'] in ('head_b','requester_b','requester_c','requester_d','requester_e'))]
  for x in users:x['roles']=[a['role_code'] for a in rows(c,'SELECT role_code FROM user_roles WHERE user_id=:i',i=x['id'])];x['bi_scope']=[a['department_id'] for a in rows(c,'SELECT department_id FROM bi_department_scope WHERE user_id=:i',i=x['id'])]
  return dict(users=users,roles=rows(c,'SELECT * FROM roles'),assignments=rows(c,'SELECT a.*,d.name department,u.full_name FROM web_role_assignments a JOIN departments d ON d.id=a.department_id JOIN users u ON u.id=a.user_id'),owners=rows(c,'SELECT a.*,u.full_name FROM resource_owner_assignments a JOIN users u ON u.id=a.user_id'),audit=rows(c,'SELECT a.id,a.action,a.details,a.created_at,u.full_name FROM web_admin_audit a JOIN users u ON u.id=a.actor_id ORDER BY a.id DESC LIMIT 100'))
@app.post('/api/admin/users')
def admin_create_user(data:dict,u=Depends(auth)):
 role(u,'ADM')
 from .db import hashpw
 login=data.get('login');name=data.get('full_name');password=data.get('password');rc=data.get('role_code');dep=data.get('department_id')
 import re
 if not isinstance(login,str) or not re.fullmatch(r'[A-Za-z0-9_.-]{3,50}',login) or not isinstance(name,str) or not name.strip() or len(name)>150 or not isinstance(password,str) or not 12<=len(password)<=256:fail('Логин 3–50 латинских символов, имя, пароль не менее 12 символов')
 with engine.begin() as c:
  if not one(c,'SELECT code FROM roles WHERE code=:r',r=rc) or rc=='SYS' or not one(c,'SELECT id FROM departments WHERE id=:d',d=dep):fail('Выберите роль и подразделение')
  if one(c,'SELECT id FROM users WHERE login=:l',l=login):fail('Логин уже занят',409)
  uid=q(c,'INSERT INTO users(login,password_hash,full_name,role_code,department_id,is_active) VALUES(:l,:p,:n,:r,:d,1)',l=login,p=hashpw(password),n=name,r=rc,d=dep).lastrowid
  q(c,'INSERT INTO user_roles VALUES(:i,:r)',i=uid,r=rc)
  if rc=='BI':q(c,'INSERT INTO bi_department_scope VALUES(:i,:d)',i=uid,d=dep)
  admin_audit(c,u,'create_user',dict(user_id=uid,login=login,role=rc,department_id=dep))
 return {'id':uid}
@app.put('/api/admin/users/{i}')
def admin_update_user(i:int,data:dict,u=Depends(auth)):
 role(u,'ADM')
 with engine.begin() as c:
  x=one(c,'SELECT id,department_id,role_code,is_active FROM users WHERE id=:i',i=i)
  if not x:fail('Пользователь не найден',404)
  active=data.get('is_active',bool(x['is_active']));rr=data.get('roles');scope=data.get('bi_scope');primary=data.get('role_code',x['role_code'])
  if type(active) is not bool or not isinstance(rr,list) or not rr or any(not isinstance(r,str) for r in rr) or primary not in rr or len(rr)!=len(set(rr)):fail('Выберите роли и основную роль')
  allowed={r['code'] for r in rows(c,'SELECT code FROM roles')}-{'SYS'}
  if not set(rr)<=allowed:fail('Неизвестная роль')
  if i==u['id'] and (not active or 'ADM' not in rr):fail('Нельзя лишить себя прав администратора')
  if not isinstance(scope,list) or any(type(d) is not int for d in scope) or len(scope)!=len(set(scope)):fail('Некорректная область BI')
  if any(not one(c,'SELECT id FROM departments WHERE id=:d',d=d) for d in scope):fail('Неизвестное подразделение')
  old={r['role_code'] for r in rows(c,'SELECT role_code FROM user_roles WHERE user_id=:i',i=i)}
  for r in old-set(rr):
   if one(c,'SELECT user_id FROM request_assignments WHERE user_id=:i AND role_code=:r LIMIT 1',i=i,r=r):fail('Роль связана с историей заявок; сохраните роль или деактивируйте аккаунт',409)
   q(c,'DELETE FROM web_role_assignments WHERE user_id=:i AND role_code=:r',i=i,r=r);q(c,'DELETE FROM user_roles WHERE user_id=:i AND role_code=:r',i=i,r=r)
   if r=='OWN':q(c,'DELETE FROM resource_owner_assignments WHERE user_id=:i',i=i)
  for r in set(rr)-old:q(c,'INSERT INTO user_roles VALUES(:i,:r)',i=i,r=r)
  q(c,'UPDATE users SET is_active=:a,role_code=:r WHERE id=:i',a=active,r=primary,i=i);q(c,'DELETE FROM bi_department_scope WHERE user_id=:i',i=i)
  if 'BI' in rr:
   for d in scope:q(c,'INSERT INTO bi_department_scope VALUES(:i,:d)',i=i,d=d)
  if not active:q(c,'DELETE FROM web_sessions WHERE user_id=:i',i=i)
  else:q(c,'UPDATE web_sessions SET active_role=NULL WHERE user_id=:i AND active_role NOT IN (SELECT role_code FROM user_roles WHERE user_id=:i)',i=i)
  admin_audit(c,u,'update_user',dict(user_id=i,roles=rr,role_code=primary,is_active=active,bi_scope=scope))
 return {'ok':True}
@app.post('/api/admin/assignments')
def admin_assignment(data:dict,u=Depends(auth)):
 role(u,'ADM');r=data.get('role_code');dep=data.get('department_id');uid=data.get('user_id')
 if r=='MGR':fail('На локальном стенде все заявки направляются общему руководителю head')
 if r not in ('OWN','DIR','APR','EXE'):fail('Недопустимая роль назначения')
 with engine.begin() as c:
  x=one(c,'SELECT u.id,u.department_id FROM users u JOIN user_roles a ON a.user_id=u.id WHERE u.is_active=1 AND u.id=:i AND a.role_code=:r',i=uid,r=r)
  if not x or not one(c,'SELECT id FROM departments WHERE id=:d',d=dep) or (r=='MGR' and x['department_id']!=dep):fail('Назначение не соответствует роли или подразделению')
  q(c,'INSERT INTO web_role_assignments VALUES(:r,:d,:i) ON CONFLICT(role_code,department_id) DO UPDATE SET user_id=excluded.user_id',r=r,d=dep,i=uid)
  admin_audit(c,u,'assignment',dict(role_code=r,department_id=dep,user_id=uid))
 return {'ok':True}
@app.post('/api/admin/owners')
def admin_owner(data:dict,u=Depends(auth)):
 role(u,'ADM');uid=data.get('user_id');cat=data.get('category');enabled=data.get('enabled',True)
 if cat not in CATEGORIES or type(enabled) is not bool:fail('Некорректная категория')
 with engine.begin() as c:
  if not one(c,"SELECT user_id FROM user_roles WHERE user_id=:i AND role_code='OWN'",i=uid):fail('Пользователь не является владельцем ресурса')
  q(c,'INSERT OR IGNORE INTO resource_owner_assignments VALUES(:cat,:i)' if enabled else 'DELETE FROM resource_owner_assignments WHERE category=:cat AND user_id=:i',cat=cat,i=uid);admin_audit(c,u,'owner_assignment',data)
 return {'ok':True}
@app.post('/api/admin/tariffs')
def admin_tariff(data:dict,u=Depends(auth)):
 role(u,'ADM');resource=data.get('resource');valid=data.get('valid_from');note=data.get('note');period='month' if resource in KEYS else 'year'
 if resource not in (*KEYS,'waf_service','neuro_license') or not isinstance(note,str) or not note.strip() or len(note)>255:fail('Укажите ресурс и документальное основание')
 try:
  from datetime import date
  date.fromisoformat(valid);price=num(data.get('price'))
  if price>100000000 or price!=price.quantize(D('.0001')):raise ValueError()
 except (ValueError,TypeError,ArithmeticError):fail('Некорректная дата или тариф')
 with engine.begin() as c:
  if one(c,'SELECT id FROM tariffs WHERE resource=:r AND valid_from=:d',r=resource,d=valid):fail('Тариф на эту дату уже существует; используйте новую дату',409)
  i=q(c,'INSERT INTO tariffs(resource,price,period,valid_from,is_confirmed,confirmation_note) VALUES(:r,:p,:period,:d,0,:n)',r=resource,p=price,period=period,d=valid,n=note).lastrowid
  admin_audit(c,u,'tariff_created',dict(tariff_id=i,resource=resource,price=price,valid_from=valid,note=note))
 return {'id':i}
@app.get('/api/resources')
def resources(department_id:int|None=None,u=Depends(auth),pool_id:int|None=None):
 role(u,'OWN','DIR','BI')
 with engine.connect() as c:
  scope=' WHERE 1=1';args=dict(u=u['id'])
  if u['role_code']=='BI': scope+=' AND b.department_id IN (SELECT department_id FROM bi_department_scope WHERE user_id=:u)'
  if department_id is not None: scope+=' AND b.department_id=:d';args['d']=department_id
  dep=rows(c,'SELECT b.*,d.name FROM v_bi_department_balance b JOIN departments d ON d.id=b.department_id'+scope,**args)
  for d in dep:
   for k in ('vcpu','ram','hdd'): d[k+'_own_used']=d[k+'_used']-d['fund_'+k+'_used']
  current=rows(c,'SELECT b.* FROM v_bi_current_resources b'+scope,**args)
  queue_rows=rows(c,'SELECT f.*,r.number,r.source_type,r.author_id FROM v_fifo_queue f JOIN requests r ON r.id=f.request_id ORDER BY f.pool_id,f.pool_order')
  if u['role_code']=='BI':
   allowed={x['department_id'] for x in dep}; queue_rows=[x for x in queue_rows if x['department_id'] in allowed]
  else: queue_rows=[x for x in queue_rows if accessible(c,dict(x,id=x['request_id']),u)]
  if department_id is not None: queue_rows=[x for x in queue_rows if x['department_id']==department_id]
  for x in queue_rows: x.pop('author_id',None)
  return dict(pool=[x for x in rows(c,'SELECT * FROM v_bi_pool_balance') if pool_id is None or x['id']==pool_id],departments=[x for x in dep if pool_id is None or x['pool_id']==pool_id],fund=[x for x in rows(c,'SELECT * FROM v_bi_fund_balance') if pool_id is None or x['pool_id']==pool_id],queue=[x for x in queue_rows if pool_id is None or x['pool_id']==pool_id],current=current,is_demo=True)
@app.get('/api/analytics/deficit')
def deficit(department_id:int,vcpu:float=0,ram_gb:float=0,hdd_gb:float=0,u=Depends(auth),pool_id:int|None=None):
 role(u,'BI','OWN','DIR','INI')
 if u['role_code']=='INI' and department_id!=u['department_id']: fail('Нет доступа',403)
 try:
  need=vector(dict(vcpu=vcpu,ram_gb=ram_gb,hdd_gb=hdd_gb))
  if need[0]!=int(need[0]) or any(v>m or v!=v.quantize(D('.001')) for v,m in zip(need,(D(1000000),D(100000000),D(1000000000)))): raise ValueError()
 except ValueError: fail('Допустимы неотрицательные объёмы и целый vCPU')
 with engine.connect() as c:
  if u['role_code']=='BI' and not one(c,'SELECT department_id FROM bi_department_scope WHERE user_id=:u AND department_id=:d',u=u['id'],d=department_id): fail('Нет доступа',403)
  d=one(c,'SELECT * FROM v_department_available WHERE department_id=:d AND (:p IS NULL OR pool_id=:p) ORDER BY pool_id LIMIT 1',d=department_id,p=pool_id)
  if not d: fail('Нет данных об остатках',404)
  f=one(c,'SELECT * FROM v_help_fund_available WHERE pool_id=:p',p=d['pool_id']);p=one(c,'SELECT * FROM v_pool_available WHERE id=:p',p=d['pool_id'])
  if not f or not p:fail('Нет данных о фонде или физическом пуле',404)
  def vector_free(x): return tuple(D(str(x[k])).quantize(D('.000001')) for k in ('vcpu_free','ram_free','hdd_free')) if x else (D(0),)*3
  own,fund,missing=coverage(need,vector_free(d),vector_free(f),vector_free(p))
  return dict(need=need,own=own,fund=fund,missing=missing,is_demo=True)
@app.get('/api/quality')
def quality(u=Depends(auth)):
 role(u,'OWN','ADM','BI','MGR')
 with engine.connect() as c:
  if u['role_code']=='BI' and one(c,'SELECT COUNT(*) n FROM departments WHERE id NOT IN (SELECT department_id FROM bi_department_scope WHERE user_id=:u)',u=u['id'])['n']: fail('Глобальный журнал качества недоступен при ограниченной области BI',403)
  return [dict(x,can_edit=quality_allowed(u,x)) for x in rows(c,'SELECT i.*, (SELECT note FROM web_quality_reviews w WHERE w.issue_id=i.id ORDER BY w.id DESC LIMIT 1) review_note FROM data_quality_issues i ORDER BY i.id')]
def quality_allowed(u,x):
 # Завершённые проверки не должны снова предлагаться как требующие действия.
 if x.get('resolution') in ('verified','corrected'):
  return False
 ref=x['source_ref'].lower()
 if u['role_code']=='ADM':return True
 if u['role_code']=='MGR':return any(k in ref for k in ('gen-','hw-02','waf /','срок'))
 if u['role_code']=='OWN':return not ref.startswith('gen-')
 return False
@app.post('/api/quality/{i}')
def quality_update(i:int,data:dict,u=Depends(auth)):
 role(u,'ADM','MGR','OWN')
 note=data.get('note');value=data.get('working_value');status=data.get('resolution')
 if not isinstance(note,str) or not note.strip() or len(note)>1000 or status not in ('verified','corrected','review_required') or not isinstance(value,str) or len(value)>255:fail('Укажите результат и основание')
 with engine.begin() as c:
  x=one(c,'SELECT * FROM data_quality_issues WHERE id=:i',i=i)
  if not x:fail('Замечание не найдено',404)
  if not quality_allowed(u,x):fail('Нет полномочий',403)
  if status=='corrected' and not value.strip():fail('Укажите исправленное значение')
  q(c,'UPDATE data_quality_issues SET working_value=COALESCE(:v,working_value),resolution=:s WHERE id=:i',v=value.strip() or None,s=status,i=i)
  q(c,'INSERT INTO web_quality_reviews(issue_id,actor_id,note,old_value,new_value,old_status,new_status) VALUES(:i,:u,:n,:o,:v,:os,:s)',i=i,u=u['id'],n=note,o=x['working_value'],v=value.strip() or x['working_value'],os=x['resolution'],s=status)
 return {'ok':True}
from .reporting import report
def parse_analytics_year(value):
 if value in (None, '', 'all', 'Все годы'):
  return None
 try:
  year=int(value)
 except (TypeError, ValueError):
  fail('Выберите корректный год')
 if not 2000 <= year <= 2100:
  fail('Год должен быть в диапазоне 2000–2100')
 return year

@app.get('/api/analytics/years')
def analytics_years(kind:str='needs',source:str='excel',u=Depends(auth)):
 role(u,'BI')
 if kind not in ('needs','budget','requests'):
  fail('Неизвестный отчёт')
 if source not in ('excel','app','demo','all'):
  fail('Неизвестный источник')
 if kind!='requests' and source=='all':
  fail('Для этого отчёта выберите один источник')
 if kind=='requests':
  view='v_bi_requests'
 else:
  view='v_bi_import_budget' if source=='excel' else 'v_bi_item_budget'
 with engine.connect() as c:
  sql=f'SELECT DISTINCT planning_year FROM {view} WHERE department_id IN (SELECT department_id FROM bi_department_scope WHERE user_id=:u)'
  args={'u':u['id']}
  if kind=='requests' and source!='all':
   sql+=' AND source_type=:source';args['source']=source
  elif kind!='requests' and source!='excel':
   sql+=' AND source_type=:source';args['source']=source
  years=[int(x['planning_year']) for x in rows(c,sql+' ORDER BY planning_year DESC',**args) if x.get('planning_year') is not None]
  return {'years':years}

@app.get('/api/decision-dashboards/{kind}')
def decision_dashboard(kind:str,department_id:str|None=None,category:str|None=None,source:str='app',year:str='all',group:str='department',resource:str='vcpu',u=Depends(auth)):
 role(u,'BI')
 if source not in ('app','excel') or group not in ('department','category','position'):fail('Некорректный фильтр')
 from .decision_dashboards import dashboards
 try:
  with engine.connect() as c:return dashboards(c,u,kind,department_id,category,source,parse_analytics_year(year),group,resource)
 except ValueError as e:fail(str(e))

@app.get('/api/analytics/{kind}')
def analytics(kind:str,department_id:str|None=None,category:str|None=None,source:str='excel',status:str|None=None,u=Depends(auth),year:str='all',batch_id:int|None=None,budget_owner:str|None=None,cost_state:str|None=None,months:int|None=None,date_from:str|None=None,date_to:str|None=None,metric:str|None=None,group:str='category'):
 role(u,'BI')
 selected_year=parse_analytics_year(year)
 with engine.connect() as c: return report(c,kind,u,department_id,category,source,status,selected_year,batch_id,budget_owner,cost_state,months,date_from,date_to,metric,group)
@app.post('/api/tariffs/{i}/confirm')
def confirm_tariff(i:int,data:dict,u=Depends(auth)):
 role(u,'ADM'); note=str(data.get('note','')).strip()
 if not note: fail('Укажите источник подтверждения')
 with engine.begin() as c:
  q(c,'UPDATE tariffs SET is_confirmed=1,confirmation_note=:n WHERE id=:i',n=note[:255],i=i);q(c,'INSERT INTO web_tariff_audit(actor_id,tariff_id,note) VALUES(:u,:i,:n)',u=u['id'],i=i,n=note)
 return {'ok':True}
@app.get('/api/export/analytics/{kind}')
def export_analytics(kind:str,department_id:str|None=None,category:str|None=None,source:str='excel',status:str|None=None,u=Depends(auth),year:str='all',batch_id:int|None=None,budget_owner:str|None=None,cost_state:str|None=None,months:int|None=None,date_from:str|None=None,date_to:str|None=None,metric:str|None=None,group:str='category',pool_id:int|None=None):
 role(u,'BI')
 if kind=='resources':
  a=resources(int(department_id) if department_id else None,u,pool_id);return excel_response(a['departments'],'resources.xlsx',extra_sheets={'Общий пул':a['pool'],'Фонд помощи':a['fund'],'FIFO':a['queue'],'WAF и Нейрошлюз':a['current']})
 a=analytics(kind,department_id,category,source,status,u,year,batch_id,budget_owner,cost_state,months,date_from,date_to,metric,group)
 return excel_response(a['rows'],kind+'.xlsx',extra_sheets={'План-факт':a['plan_fact'],'Этапы':a['stage_history']} if kind=='requests' else {'Показатели':[dict(name=k,value=v) for k,v in a['kpis'].items()]})
@app.get('/api/export/requests')
def export_requests(source:str='all',u=Depends(auth)):
 role(u,'INI','MGR','OWN','DIR','APR','EXE')
 if source not in ('all','demo','app'): fail('Неизвестный источник')
 with engine.connect() as c:
  data=[r for r in rows(c,'SELECT r.*,d.name department,s.title status_title FROM requests r JOIN departments d ON d.id=r.department_id JOIN request_statuses s ON s.code=r.status ORDER BY r.id DESC') if accessible(c,r,u) and (source=='all' or r['source_type']==source)]
  positions=[dict(x,number=r['number'],source_type=r['source_type']) for r in data for x in items(c,r['id'])]
 return excel_response(data,'requests.xlsx',positions)
def excel_response(data,name,positions=None,extra_sheets=None):
 from io import BytesIO
 import openpyxl
 w=openpyxl.Workbook(); sheet=w.active; sheet.title='Nexora'
 if data:
  keys=list(dict.fromkeys(k for row in data for k in row)); sheet.append(keys)
  for row in data:
   sheet.append([("'"+v if isinstance(v,str) and v.startswith(('=','+','-','@')) else v) for v in (row.get(k) for k in keys)])
  sheet.freeze_panes='A2'; sheet.auto_filter.ref=sheet.dimensions
 if positions is not None:
  sheet=w.create_sheet('Позиции')
  if positions:
   keys=list(positions[0]);sheet.append(keys)
   for row in positions: sheet.append(["'"+v if isinstance(v,str) and v.startswith(('=','+','-','@')) else v for v in (row.get(k) for k in keys)])
   sheet.freeze_panes='A2';sheet.auto_filter.ref=sheet.dimensions
 for title,records in (extra_sheets or {}).items():
  sheet=w.create_sheet(title)
  if records:
   keys=list(dict.fromkeys(k for row in records for k in row));sheet.append(keys)
   for row in records: sheet.append(["'"+v if isinstance(v,str) and v.startswith(('=','+','-','@')) else v for v in (row.get(k) for k in keys)])
   sheet.freeze_panes='A2';sheet.auto_filter.ref=sheet.dimensions
 out=BytesIO();w.save(out);out.seek(0)
 return StreamingResponse(out,media_type='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',headers={'Content-Disposition':'attachment; filename='+name})
from .imports import router as import_router
app.include_router(import_router)
app.mount('/static',StaticFiles(directory=ROOT/'frontend'),name='static')
@app.get('/')
def index(): return FileResponse(ROOT/'frontend/index.html')
