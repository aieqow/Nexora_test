from fastapi import APIRouter,Depends,UploadFile,File,HTTPException
from fastapi.responses import StreamingResponse
from .db import engine,q,rows,one
from io import BytesIO
import hashlib,openpyxl
from .main import auth,role,save,fail,history,get
router=APIRouter()
@router.get('/api/imports')
def listing(u=Depends(auth)):
 role(u,'ADM','BI');
 with engine.connect() as c:
  if u['role_code']=='BI': return rows(c,'SELECT b.* FROM import_batches b WHERE EXISTS (SELECT 1 FROM imported_needs n JOIN bi_department_scope s ON s.department_id=n.department_id WHERE n.batch_id=b.id AND s.user_id=:u) ORDER BY b.id DESC',u=u['id'])
  return rows(c,'SELECT * FROM import_batches ORDER BY id DESC')
@router.get('/api/imports/{i}')
def details(i:int,u=Depends(auth)):
 role(u,'ADM','BI');
 with engine.connect() as c:
  scope=' AND n.department_id IN (SELECT department_id FROM bi_department_scope WHERE user_id=:u)' if u['role_code']=='BI' else ''
  result=rows(c,'SELECT n.*,d.name department FROM imported_needs n JOIN departments d ON d.id=n.department_id WHERE batch_id=:i'+scope,i=i,u=u['id'])
  if u['role_code']=='BI':
   for x in result:x.pop('employees',None)
  return result
@router.get('/api/imports/{i}/export')
def export(i:int,u=Depends(auth)):
 data=details(i,u); w=openpyxl.Workbook();s=w.active;s.title='Потребности'
 if data:
  s.append(list(data[0]));
  for x in data:s.append([("'"+v if isinstance(v,str) and v.startswith(('=','+','-','@')) else v) for v in x.values()])
 out=BytesIO();w.save(out);out.seek(0);return StreamingResponse(out,media_type='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',headers={'Content-Disposition':'attachment; filename=needs.xlsx'})
@router.post('/api/imports')
def upload(file:UploadFile=File(...),u=Depends(auth)):
 role(u,'ADM'); raw=file.file.read(5_000_001)
 if len(raw)>5_000_000: raise HTTPException(400,'Файл больше 5 МБ')
 try:
  w=openpyxl.load_workbook(BytesIO(raw),data_only=True,read_only=True);s=w['1.Сбор потребностей'];vip=w['2.VipNet'];
 except Exception: raise HTTPException(400,'Ожидается опросный лист БФТ в формате XLSX')
 with engine.begin() as c:
  sha=hashlib.sha256(raw).hexdigest(); existing=one(c,'SELECT id FROM import_batches WHERE file_sha256=:s',s=sha)
  if existing:return {'id':existing['id'],'message':'Файл уже загружен'}
  deps={x['name']:x['id'] for x in rows(c,'SELECT * FROM departments')}; dep=deps.get(s['B1'].value);year=s['B3'].value
  if not dep or year!=2027: raise HTTPException(400,'Неизвестное подразделение или год')
  batch=q(c,'INSERT INTO import_batches(file_name,file_sha256) VALUES(:n,:s)',n=(file.filename or 'file.xlsx')[:255],s=sha).lastrowid;q(c,'INSERT INTO web_import_files VALUES(:i,:b)',i=batch,b=raw)
  def add(cat,name,ref,**fields):
   values=dict(batch_id=batch,department_id=dep,planning_year=year,category=cat,name=name,source_sheet=s.title,source_cell=ref);values.update(fields);q(c,'INSERT INTO imported_needs('+','.join(values)+') VALUES('+','.join(':'+k for k in values)+')',**values)
  def issue(ref,orig,work,why): q(c,"INSERT INTO data_quality_issues(batch_id,source_ref,original_value,working_value,explanation,resolution) VALUES(:i,:r,:o,:w,:e,'review_required')",i=batch,r=ref,o=str(orig)[:255],w=str(work)[:255],e=why)
  if not s['B2'].value: issue('B2',None,None,'Контактное лицо отсутствует')
  for lo,hi,cat in [(9,14,'equipment'),(18,21,'software')]:
   for n in range(lo,hi+1):
    name,qty,emp,quarter,reason=[s.cell(n,j).value for j in range(1,6)]
    if name and isinstance(qty,(float,int)) and qty>0:
     add(cat,str(name),f'A{n}:E{n}',qty=qty,employees=emp,quarter=quarter if quarter in (1,2,3,4) else None,reason=reason);issue(f'A{n}:E{n}',name,None,'Проверить цену, допустимость и обоснование')
  for n in range(9,15):
   v,r,h,reason=[s.cell(n,j).value for j in range(7,11)]
   if any(isinstance(x,(int,float)) and x for x in (v,r,h)): add('virtualization','Виртуальные мощности',f'G{n}:J{n}',vcpu=v,ram_gb=r,hdd_gb=h,reason=reason);issue(f'G{n}:J{n}',f'{v}/{r}/{h}',None,'Проверить параметры и даты')
  for cat,cell,name,ref in [('neuro','G18','Нейрошлюз','G18:J18'),('waf','A24','WAF','A24:D24'),('llm','G24','Локальные LLM','G24:J24')]:
   qty=s[cell].value
   if isinstance(qty,(int,float)):
    fields={'qty':qty};
    if cat=='llm': fields.update(tokens_per_employee_day=s['H24'].value,reason=s['J24'].value,expected_effect=s['I24'].value)
    if cat=='neuro': fields.update(reason=s['J18'].value,unit_price=s['H18'].value)
    if cat=='waf': fields.update(reason=s['D24'].value,unit_price=s['B24'].value,budget_number=s['B26'].value)
    add(cat,name,ref,**fields);issue(ref,qty,None,'Проверить общий объём, тариф или экономический эффект')
  for n in range(3,13):
   name,amount,budget=[vip.cell(n,j).value for j in range(1,4)]
   if name in deps and isinstance(amount,(int,float)): add('vipnet','VipNet',f'A{n}:C{n}',department_id=deps[name],source_sheet=vip.title,reported_cost=amount,budget_number=budget);issue(f'VipNet A{n}:C{n}',budget,None,'Проверить номер бюджета и состав закупки')
  return {'id':batch,'message':'Потребности импортированы; текущие остатки не изменены'}

@router.get('/api/imported-needs/review')
def review_imports(u=Depends(auth)):
 role(u,'OWN','MGR')
 with engine.connect() as c:
  return rows(c,"""SELECT n.*,d.name department,b.file_name,x.request_id,r.number request_number,r.status request_status FROM imported_needs n LEFT JOIN web_import_drafts x ON x.imported_need_id=n.id LEFT JOIN requests r ON r.id=x.request_id JOIN departments d ON d.id=n.department_id JOIN import_batches b ON b.id=n.batch_id WHERE (:mgr=1 OR EXISTS (SELECT 1 FROM resource_owner_assignments a WHERE a.category=n.category AND a.user_id=:u)) ORDER BY n.batch_id DESC,n.id""",u=u['id'],mgr=int(u['role_code']=='MGR'))
@router.get('/api/imported-needs/mine')
def own_imports(u=Depends(auth)):
 role(u,'INI')
 with engine.connect() as c:
  return rows(c,'''SELECT n.*,b.file_name,CASE WHEN x.request_id IS NOT NULL THEN 1 ELSE 0 END transferred,
 CASE WHEN r.author_id=:u THEN r.id END own_request_id
 FROM imported_needs n JOIN import_batches b ON b.id=n.batch_id
 LEFT JOIN web_import_drafts x ON x.imported_need_id=n.id LEFT JOIN requests r ON r.id=x.request_id
 WHERE n.department_id=:d ORDER BY n.batch_id DESC,n.id''',d=u['department_id'],u=u['id'])
@router.post('/api/imported-needs/{i}/draft')
def create_import_draft(i:int,data:dict,u=Depends(auth)):
 role(u,'INI')
 source=data.get('source_type','app')
 if source not in ('app','demo'): fail('Некорректный тип заявки')
 with engine.begin() as c:
  n=one(c,'SELECT * FROM imported_needs WHERE id=:i',i=i)
  if not n: fail('Потребность не найдена',404)
  if n['department_id']!=u['department_id']: fail('Нет доступа к потребности другого подразделения',403)
  x=one(c,'SELECT x.request_id,r.author_id FROM web_import_drafts x JOIN requests r ON r.id=x.request_id WHERE x.imported_need_id=:i',i=i)
  if x:
   if x['author_id']==u['id']: return {'id':x['request_id'],'message':'Черновик уже создан'}
   fail('Позиция уже перенесена другим инициатором подразделения',409)
  if int(n['planning_year']) != 2027:
   fail('Историческая потребность доступна в аналитике. Создать рабочую заявку можно только для планового 2027 года.',400)
  item={k:n[k] for k in ('category','name','qty','vcpu','ram_gb','hdd_gb','quarter','employees','reason','unit_price','reported_cost','tokens_per_employee_day','expected_effect')}
  # The source row remains immutable. No invented contact, budget, dates or justification.
  for k in ('name','employees','reason','expected_effect'):
   if item.get(k) is not None: item[k]=str(item[k])
  # Raw reported prices for WAF/neuro remain in imported_needs; the request uses the tariff register.
  r=save(c,dict(contact='',justification=item.get('reason') or '',planning_year=n['planning_year'],budget_number=str(n['budget_number']) if n['budget_number'] is not None else '',items=[item]),u,source=source)
  q(c,'INSERT INTO web_import_drafts(imported_need_id,request_id) VALUES(:i,:r)',i=i,r=r)
  history(c,get(c,r,u),u,'import_to_draft',comment='Из опросного листа; исходная строка сохранена',changes=dict(imported_need_id=i,batch_id=n['batch_id'],source_sheet=n['source_sheet'],source_cell=n['source_cell']))
  return {'id':r,'message':'Черновик создан. Проверьте данные, заполните обязательные поля и подайте заявку.'}

@router.post('/api/imported-needs/{i}/register')
def register_need(i:int,data:dict,u=Depends(auth)):
 from .main import submit_request,lock
 role(u,'MGR')
 if u['login']!='head': fail('Доступно общему руководителю',403)
 with engine.begin() as c:
  lock(c)
  n=one(c,'SELECT * FROM imported_needs WHERE id=:i',i=i)
  if not n: fail('Потребность не найдена',404)
  existing=one(c,'SELECT request_id FROM web_import_drafts WHERE imported_need_id=:i',i=i)
  if existing: return {'id':existing['request_id'],'message':'Заявка уже зарегистрирована'}
  author=one(c,"SELECT * FROM users WHERE login='requester' AND is_active=1 AND role_code='INI'")
  if not author: fail('Нет активного инициатора')
  item={k:n[k] for k in ('category','name','qty','vcpu','ram_gb','hdd_gb','quarter','employees','reason','unit_price','reported_cost','tokens_per_employee_day','expected_effect')}
  for k in ('qty','vcpu','ram_gb','hdd_gb','quarter','tokens_per_employee_day','expected_effect','start_date','end_date'):
   if k in data: item[k]=data[k] or None
  for k in ('name','employees','reason','expected_effect'):
   if item.get(k) is not None:item[k]=str(item[k])
  item['reason']=str(data.get('justification') or '')
  payload=dict(department_id=n['department_id'],planning_year=n['planning_year'],contact=str(data.get('contact') or ''),justification=item['reason'],budget_number=str(data.get('budget_number') or ''),items=[item],submit=True)
  r=save(c,payload,author,source='app',audit_actor=u)
  q(c,'INSERT INTO web_import_drafts(imported_need_id,request_id) VALUES(:i,:r)',i=i,r=r)
  req=get(c,r,author)
  history(c,req,u,'import_to_draft',comment='Зарегистрировано руководителем из Excel',changes=dict(imported_need_id=i,batch_id=n['batch_id'],source_sheet=n['source_sheet'],source_cell=n['source_cell']))
  submit_request(c,req,author,'T01',registrar=u)
  return {'id':r,'message':'Заявка зарегистрирована и ожидает согласования'}
