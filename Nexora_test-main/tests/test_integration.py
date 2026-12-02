"""API and SQLite integration tests. Every test uses a disposable database.
Run from project root: python -m unittest discover -s tests -v
Requires requirements-dev.txt.
"""
import os, tempfile, shutil, unittest, subprocess, sys, json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from io import BytesIO
from decimal import Decimal
from uuid import uuid4
import openpyxl
from fastapi.testclient import TestClient

ROOT=Path(__file__).resolve().parents[1]
class Integration(unittest.TestCase):
 @classmethod
 def setUpClass(cls):
  cls.tmp=tempfile.TemporaryDirectory();cls.path=Path(cls.tmp.name)/'test.db';cls.template=Path(cls.tmp.name)/'template.db'
  cls.previous=os.environ.get('NEXORA_DB_PATH');os.environ['NEXORA_DB_PATH']=str(cls.path)
  from backend.db import engine,DB,q,one,rows
  from backend.main import app
  from seed_demo import seed
  assert DB==cls.path.resolve(), 'Tests must never use the project database'
  cls.engine=engine;cls.q=staticmethod(q);cls.one=staticmethod(one);cls.rows=staticmethod(rows);cls.app=app
  seed();cls.clients={}
  for login in ('requester','head','owner','director','approver','executor','admin','bi','requester_b','head_b','requester_c'):
   c=TestClient(app,headers={'X-Nexora':'1'});r=c.post('/api/login',json={'login':login,'password':'NexoraDemo2027!'});assert r.status_code==200,(login,r.text);cls.clients[login]=c
  engine.dispose();shutil.copy2(cls.path,cls.template)
 @classmethod
 def tearDownClass(cls):
  for c in cls.clients.values():c.close()
  cls.engine.dispose();cls.tmp.cleanup()
  if cls.previous is None:os.environ.pop('NEXORA_DB_PATH',None)
  else:os.environ['NEXORA_DB_PATH']=cls.previous
 def setUp(self):
  self.engine.dispose();shutil.copy2(self.template,self.path)
 def req(self,who,method,url,data=None,status=200):
  r=self.clients[who].request(method,'/api/'+url,json=data)
  self.assertEqual(r.status_code,status,(who,method,url,r.text[:1200]))
  return r.json() if 'json' in r.headers.get('content-type','') else r.content
 def vm(self,v=2,ram=4,hdd=10):return dict(category='virtualization',name='ВМ',reason='Тестовая потребность',vcpu=v,ram_gb=ram,hdd_gb=hdd,start_date='2027-01-01',end_date='2027-06-30')
 def eq(self,price=100):return dict(category='equipment',name='Монитор',reason='Тестовая потребность',qty=2,quarter=1,unit_price=price)
 def payload(self,*items,source='app'):return dict(contact='Тест',justification='Тестовый проект',items=list(items),planning_year=2027,period_months=6,source_type=source,submit=True)
 def create(self,*items,who='requester',source='app'):
  return self.req(who,'POST','requests',self.payload(*items,source=source))['id']
 def detail(self,i,who='requester'):return self.req(who,'GET',f'requests/{i}')
 def status(self,i,who='requester'):return self.detail(i,who)['request']['status']
 def act(self,i,who,code,to=None,http=200,author='requester',comment='Тестовое основание',confirmed=True):
  detail=self.detail(i,author);v=detail['request']['version_no'];data=dict(code=code,version_no=v,comment=comment,confirmed=confirmed)
  if code in ('T03','T04'):data['reviews']=[dict(item_id=x['id'],decision='confirmed',note=comment) for x in detail['items']]
  r=self.req(who,'POST',f'requests/{i}/action',data,http)
  if to:self.assertEqual(self.status(i,author),to,(code,r))
  return r
 def to_owner(self,i,author='requester',head='head'):
  self.act(i,author,'T01','S02',author=author);self.act(i,head,'T02','S03',author=author)
 def to_apr(self,i):self.to_owner(i);self.act(i,'owner','T04','S06')
 def fact(self,i,x,**kw):
  who=kw.pop('who','executor');status=kw.pop('status',200);author=kw.pop('author','requester');key=kw.pop('key',uuid4().hex)
  return self.req(who,'POST',f'requests/{i}/fact',dict(item_id=x,version_no=self.detail(i,author)['request']['version_no'],external_key=key,**kw),status)
 def test_v3_analytics_contract(self):
  a=self.req('bi','GET','analytics/needs?source=excel');self.assertEqual(a['kpis']['Записей'],17);self.assertEqual(a['kpis']['Категорий'],7)
  v=self.req('bi','GET','analytics/needs?source=excel&category=virtualization&metric=vcpu');self.assertEqual(v['kpis']['Объём выбранного ресурса'],150)
  l=self.req('bi','GET','analytics/needs?source=excel&category=llm&metric=tokens_day_total');self.assertEqual(l['kpis']['Объём выбранного ресурса'],12000000)
  b=self.req('bi','GET','analytics/budget?source=excel&months=3');self.assertAlmostEqual(b['kpis']['Известная оценка, ₽'],2732098.19);self.assertEqual(b['kpis']['Без оценки'],4);self.assertIsNone(b['kpis']['Утверждено, ₽'])
  vm=next(x for x in b['rows'] if x['category']=='virtualization');self.assertAlmostEqual(vm['project_period_cost'],12897.05);self.assertAlmostEqual(vm['estimated_annual_cost'],51588.19)
  it=self.req('bi','GET','analytics/budget?source=excel&budget_owner=it');self.assertEqual(it['kpis']['Известная оценка, ₽'],30000)
  r=self.req('bi','GET','analytics/requests?source=demo');self.assertEqual(len(r['series']),12);self.assertEqual(r['series']['S01'],11)
  f=self.req('bi','GET','analytics/deficit?department_id=4&vcpu=150');self.assertEqual(f['own'][0],20);self.assertEqual(f['fund'][0],130);self.assertEqual(f['missing'][0],0)
  self.req('bi','GET','analytics/needs?source=excel&status=S01',status=400)
  self.req('requester','GET','analytics/budget',status=403)

 def test_analytics_years_are_dynamic_and_all_years_filter_works(self):
  # Historical budget rows are visible in analytics without fabricating years.
  initial=self.req('bi','GET','analytics/years?kind=needs&source=excel')
  self.assertEqual(initial['years'],[2027])
  with self.engine.begin() as con:
   row=self.one(con,"SELECT id FROM imported_needs WHERE category='equipment' ORDER BY id LIMIT 1")
   self.q(con,'UPDATE imported_needs SET planning_year=2026 WHERE id=:i',i=row['id'])
  years=self.req('bi','GET','analytics/years?kind=needs&source=excel')
  self.assertEqual(years['years'],[2027,2026])
  historical=self.req('bi','GET','analytics/needs?source=excel&year=2026')
  self.assertEqual(historical['kpis']['Записей'],1)
  all_years=self.req('bi','GET','analytics/needs?source=excel&year=all')
  self.assertEqual(all_years['kpis']['Записей'],17)
  self.assertEqual(all_years['filters']['year'],'all')
  exported=openpyxl.load_workbook(BytesIO(self.req('bi','GET','export/analytics/needs?source=excel&year=all')))
  self.assertEqual(exported.active.max_row,18)
  # The same year filter works for operational requests as well.
  rid=self.create(self.eq())
  with self.engine.begin() as con:self.q(con,'UPDATE requests SET planning_year=2026 WHERE id=:i',i=rid)
  request_years=self.req('bi','GET','analytics/years?kind=requests&source=app')
  self.assertIn(2026,request_years['years'])
  old_requests=self.req('bi','GET','analytics/requests?source=app&year=2026')
  self.assertEqual([x['id'] for x in old_requests['rows']],[rid])
  all_requests=self.req('bi','GET','analytics/requests?source=app&year=all')
  self.assertIn(rid,[x['id'] for x in all_requests['rows']])

 def test_v3_independent_fifo(self):
  a=self.create(self.vm(2));b=self.create(self.vm(3));self.act(a,'requester','T01','S02');self.act(b,'requester','T01','S02');self.act(b,'head','T02','S03');self.act(b,'owner','T03','S06')
 def test_executor_rejects_excess_quantity(self):
  a=self.create(dict(self.eq(),qty=15));self.to_apr(a);self.act(a,'approver','T08','S09');self.act(a,'executor','T09','S10');x=self.detail(a)['items'][0]['id']
  self.fact(a,x,qty=23,status=400);self.assertEqual(self.status(a),'S10');self.assertEqual(self.detail(a)['plan_fact'][0]['fulfilled'],0)
  self.fact(a,x,qty=5);self.fact(a,x,qty=11,status=400);self.assertEqual(self.detail(a)['plan_fact'][0]['fulfilled'],5)
  self.fact(a,x,qty=10);self.assertEqual(self.status(a),'S11');self.assertEqual(self.detail(a)['plan_fact'][0]['fulfilled'],15);self.act(a,'executor','T11','S12')
 def test_all_21_transitions_and_12_statuses(self):
  # Main non-VM route, partial execution, terminal status.
  a=self.create(self.eq());self.to_apr(a);self.act(a,'approver','T08','S09');self.act(a,'executor','T09','S10');x=self.detail(a)['items'][0]['id'];self.fact(a,x,qty=1,actual_cost=100);self.assertEqual(self.status(a),'S10');self.act(a,'executor','T11','S10',http=403);self.fact(a,x,qty=1,actual_cost=100);self.assertEqual(self.status(a),'S11');self.act(a,'executor','T11','S12')
  # T13, T12 and T14; previous version must survive.
  b=self.create(self.eq());self.act(b,'requester','T01','S02');v1=self.detail(b)['versions'][0]['snapshot'];self.act(b,'head','T13','S07');data=self.payload(dict(self.eq(),qty=3));data['version_no']=1;self.req('requester','PUT',f'requests/{b}',data);self.act(b,'requester','T12','S02');self.assertEqual(len(self.detail(b)['versions']),2);self.assertEqual(self.detail(b)['versions'][1]['snapshot'],v1);self.act(b,'head','T14','S08')
  # Owner alternative decisions.
  c=self.create(self.eq(None));self.to_owner(c);self.act(c,'owner','T15','S07');self.act(c,'requester','T12','S02');self.act(c,'head','T02','S03');self.act(c,'owner','T16','S08')
  # T03/T06 from own balance; final return T20.
  d=self.create(self.vm());self.to_owner(d);self.act(d,'owner','T03','S06');self.act(d,'approver','T20','S07')
  # T05/T07 using help fund, then APR refusal T21.
  e=self.create(self.vm(25));self.to_owner(e);self.act(e,'owner','T03','S05');self.act(e,'director','T07','S06');self.act(e,'approver','T21','S08')
  # T18/T19 director alternatives.
  for t,target in [('T18','S07'),('T19','S08')]:
   f=self.create(self.vm(25));self.to_owner(f);self.act(f,'owner','T03','S05');self.act(f,'director',t,target)
  # T17 insufficient physical and reserve capacity.
  g=self.create(self.vm(10000));self.to_owner(g);self.act(g,'owner','T03','S07')
  with self.engine.connect() as con:
   hist=self.rows(con,'SELECT DISTINCT transition_code code FROM request_history WHERE transition_code IS NOT NULL');self.assertEqual({x['code'] for x in hist},{f'T{i:02}' for i in range(1,22)})
   statuses=self.rows(con,'SELECT DISTINCT from_status s FROM request_history UNION SELECT DISTINCT to_status FROM request_history');self.assertTrue({f'S{i:02}' for i in range(1,13)}<={x['s'] for x in statuses})
 def test_fifo_multiple_positions_and_fund(self):
  # Same department; own free 20 vCPU. A=16, B=12; B reaches owner earlier, must wait.
  a=self.create(self.vm(8),self.vm(8));b=self.create(self.vm(6),self.vm(6))
  self.act(a,'requester','T01','S02');self.act(b,'requester','T01','S02');self.act(b,'head','T02','S03');self.act(b,'owner','T03','S04');self.assertTrue(self.detail(b)['availability']['waiting']);self.act(a,'head','T02','S03');self.act(a,'owner','T03','S06');self.assertEqual(self.detail(a)['availability']['need'][0],16);self.act(a,'approver','T08','S09');self.assertEqual(self.status(b),'S05');z=self.detail(b)['availability'];self.assertEqual(z['need'][0],12);self.assertEqual(z['own'][0],4);self.assertEqual(z['fund'][0],8)
  self.act(b,'director','T07','S06');self.act(b,'approver','T08','S09')
  with self.engine.connect() as con:
   z=self.one(con,'SELECT SUM(vcpu) v FROM resource_reservations WHERE request_id IN (:a,:b)',a=a,b=b);self.assertEqual(z['v'],28)
   z=self.one(con,"SELECT SUM(vcpu) v FROM resource_reservations WHERE request_id=:i AND funding_source='help_fund'",i=b);self.assertEqual(z['v'],8)
 def test_final_recheck_returns_on_changed_balance(self):
  a=self.create(self.vm(25));self.to_owner(a);self.act(a,'owner','T03','S05');self.act(a,'director','T07','S06')
  # Simulate externally reduced own limit after permission (test fixture, not user operation).
  with self.engine.begin() as con:self.q(con,'UPDATE department_limits SET vcpu_limit=vcpu_limit-5 WHERE department_id=4')
  self.act(a,'approver','T08','S07')
  with self.engine.connect() as con:
   self.assertEqual(self.one(con,'SELECT COUNT(*) n FROM resource_reservations WHERE request_id=:i',i=a)['n'],0)
   self.assertEqual(self.one(con,"SELECT actor_kind FROM request_history WHERE request_id=:i AND transition_code='T20'",i=a)['actor_kind'],'system')
 def test_concurrent_approval_and_fact_no_double_allocation(self):
  a=self.create(self.vm(4));self.to_owner(a);self.act(a,'owner','T03','S06')
  def approve(_):
   # Separate HTTP clients sharing authorized cookie, same request, concurrent commands.
   c=TestClient(self.app,headers={'X-Nexora':'1'},cookies=dict(self.clients['approver'].cookies));r=c.post(f'/api/requests/{a}/action',json={'code':'T08','version_no':1});c.close();return r.status_code
  with ThreadPoolExecutor(max_workers=2) as pool:codes=list(pool.map(approve,range(2)))
  self.assertEqual(sorted(codes),[200,403]);self.act(a,'executor','T09','S10');x=self.detail(a)['items'][0]['id'];before=None
  with self.engine.connect() as con:before=self.one(con,'SELECT vcpu_used FROM resource_pools WHERE id=1')['vcpu_used']
  self.fact(a,x,key='idempotent',vcpu=2,ram_gb=2,hdd_gb=5);self.fact(a,x,key='idempotent',vcpu=2,ram_gb=2,hdd_gb=5)
  self.assertEqual(self.status(a),'S10');self.fact(a,x,vcpu=3,ram_gb=2,hdd_gb=5,status=400);self.fact(a,x,vcpu=2,ram_gb=2,hdd_gb=5);self.assertEqual(self.status(a),'S11')
  with self.engine.connect() as con:
   self.assertEqual(self.one(con,'SELECT COUNT(*) n FROM fulfillment_events WHERE item_id=:x',x=x)['n'],2)
   self.assertAlmostEqual(float(self.one(con,'SELECT vcpu_used FROM resource_pools WHERE id=1')['vcpu_used']-before),4)
   self.assertEqual(self.one(con,'SELECT COUNT(*) n FROM resource_reservations WHERE request_id=:i AND released_at IS NULL',i=a)['n'],0)
 def test_unconfirmed_unknown_and_wrong_role(self):
  a=self.create(self.eq(None));self.to_owner(a);self.act(a,'owner','T04','S03',http=400);self.act(a,'approver','T08','S03',http=403)
  self.req('requester_b','GET',f'requests/{a}',status=403);self.req('head_b','GET',f'requests/{a}',status=403);self.req('bi','GET',f'requests/{a}',status=403);self.req('admin','POST','requests',self.payload(self.eq()),403);self.req('admin','GET','export/requests',status=403)
  w=dict(category='waf',name='WAF',reason='Сокращение после завершения проекта',qty=2);data=self.payload(w);data['budget_number']='DEMO-2027-4';b=self.req('requester','POST','requests',data)['id'];self.to_owner(b);self.act(b,'owner','T04','S03',http=400);self.act(b,'owner','T15','S07');self.act(b,'requester','T12','S02');self.assertEqual(self.detail(b)['request']['budget_confirmed'],0)
  self.req('requester','GET','analytics/requests',status=403)
 def test_validation(self):
  data=self.payload(self.vm(v=1.5,ram=70000000000000000));data['contact']=' ';data['items'][0]['end_date']='2026-01-01';v=self.req('requester','POST','estimate',data);self.assertTrue({'contact','items.0.vcpu','items.0.ram_gb','items.0.end_date'}<=set(v['field_errors']));self.req('requester','POST','requests',data,400)
  data=self.payload(self.eq());data['items'][0]['qty']=-2;self.req('requester','POST','requests',data,400)
  data=self.payload(self.eq());data['items'][0]['quarter']=5;self.req('requester','POST','requests',data,400)
  data=self.payload(self.eq());data['period_months']=0;self.req('requester','POST','requests',data,400)
  data=self.payload(dict(category='vipnet',name='VipNet',reason='Тест',reported_cost=10));data['budget_number']='not-in-reference';v=self.req('requester','POST','estimate',data);self.assertIn('budget_number',v['field_errors']);self.req('requester','POST','requests',data,400)
  # Incomplete draft can be saved but cannot be submitted.
  a=self.req('requester','POST','requests',dict(contact='',justification='',items=[],submit=False))['id'];self.act(a,'requester','T01','S01',http=400)
 def test_filters_export_and_source(self):
  a=self.create(self.eq());b=self.create(self.vm(),source='demo');self.act(a,'requester','T01','S02');self.req('requester','GET','requests?source=app');r=self.req('bi','GET','analytics/requests?source=app&status=S02&department_id=4&category=equipment');self.assertEqual([x['id'] for x in r['rows']],[a]);r=self.req('bi','GET','analytics/requests?source=app&category=virtualization');self.assertFalse(r['rows']);r=self.req('bi','GET','analytics/needs?source=app&status=S01');self.assertFalse(r['rows']);r=self.req('bi','GET','analytics/needs?source=app&status=S02');self.assertEqual(r['rows'][0]['qty'],2)
  r=self.req('bi','GET','analytics/budget?source=excel&category=vipnet');self.assertEqual(r['summary']['vipnet']['departments'],10);self.assertEqual(r['summary']['vipnet']['known'],2648510);self.assertEqual(len(r['rows']),10)
  r=self.req('bi','GET','analytics/budget?source=excel&category=vipnet&department_id=4');self.assertEqual(r['summary']['vipnet']['known'],264851)
  w=openpyxl.load_workbook(BytesIO(self.req('bi','GET','export/analytics/budget?source=excel&category=vipnet&department_id=4')));self.assertEqual(w.active.max_row,2)
  w=openpyxl.load_workbook(BytesIO(self.req('requester','GET','export/requests?source=app')));self.assertEqual(w.active.max_row,2);self.assertEqual(w['Позиции'].max_row,2)
  self.assertEqual(self.detail(a)['request']['source_type'],'app');self.assertEqual(self.detail(b)['request']['source_type'],'demo')
  r=self.req('bi','GET','resources?department_id=4');self.assertEqual(len(r['departments']),1);self.assertEqual(r['departments'][0]['department_id'],4);self.assertEqual(self.req('bi','GET','analytics/deficit?department_id=4&vcpu=25')['fund'][0],5)
 def test_import_to_draft_and_scope(self):
  records=self.req('requester','GET','imported-needs/mine');self.assertTrue(records);self.assertEqual({x['department_id'] for x in records},{4});n=next(x for x in records if x['category']=='virtualization');i=n['id']
  self.req('admin','POST',f'imported-needs/{i}/draft',{},403);self.req('requester_b','POST',f'imported-needs/{i}/draft',{},403)
  a=self.req('requester','POST',f'imported-needs/{i}/draft',{})['id'];d=self.detail(a);self.assertEqual(d['request']['status'],'S01');self.assertEqual(d['items'][0]['vcpu'],n['vcpu']);self.assertEqual(d['request']['contact'],'');self.assertEqual(self.req('requester','POST',f'imported-needs/{i}/draft',{})['id'],a);self.req('requester_c','POST',f'imported-needs/{i}/draft',{},409);self.act(a,'requester','T01','S01',http=400)
  self.assertEqual(len(self.req('admin','GET','imports/1')),17)
  with self.engine.begin() as con:self.q(con,"DELETE FROM bi_department_scope WHERE user_id=(SELECT id FROM users WHERE login='bi') AND department_id<>4")
  self.assertEqual({x['department_id'] for x in self.req('bi','GET','imports/1')},{4});self.assertEqual(self.req('bi','GET','analytics/budget?source=excel&department_id=5')['rows'],[]);self.req('bi','GET','quality',status=403)
  w=openpyxl.load_workbook(BytesIO(self.req('bi','GET','export/analytics/resources?department_id=4')));self.assertEqual(w.active.max_row,2);self.assertIn('Фонд помощи',w.sheetnames)
 def test_selected_department_routes_to_common_manager(self):
  for dep in range(1,11):
   p=self.payload(self.eq(price=None));p['department_id']=dep
   i=self.req('requester','POST','requests',p)['id']
   res=self.req('requester','POST',f'requests/{i}/action',dict(code='T01',version_no=0))
   self.assertEqual(res['status'],'S02');self.assertEqual(res['manager']['login'],'head')
   self.assertIn(i,[x['id'] for x in self.req('head','GET','requests')])
   self.assertEqual(self.detail(i)['request']['department_id'],dep)
   self.act(i,'head','T02','S03')
   self.assertIn(i,[x['id'] for x in self.req('owner','GET','requests')])
 def test_pending_manager_migration(self):
  i=self.create(self.eq());self.act(i,'requester','T01','S02')
  with self.engine.begin() as c:
   self.q(c,"UPDATE request_assignments SET user_id=(SELECT id FROM users WHERE login='head_b') WHERE request_id=:i AND role_code='MGR'",i=i)
  from backend.init_db import initialize
  initialize();initialize()
  self.assertIn('T02',self.detail(i,'head')['actions'])
  self.assertEqual(sum(x['action']=='reassign_manager' for x in self.detail(i)['history']),1)
  self.act(i,'head','T02','S03')
 def test_owner_can_review_import_without_creating_requests(self):
  before=self.req('requester','GET','requests?source=app')
  records=self.req('owner','GET','imported-needs/review');self.assertEqual(len(records),17)
  self.assertEqual(len(self.req('owner','GET','quality'))>0,True)
  self.req('requester','GET','imported-needs/review',status=403)
  self.assertEqual(before,self.req('requester','GET','requests?source=app'))
 def test_completed_quality_review_is_not_actionable_again(self):
  records=self.req('owner','GET','quality')
  issue=next(x for x in records if x['can_edit'])
  result=self.req('owner','POST',f"quality/{issue['id']}",dict(working_value='',resolution='verified',note='Проверено по исходному опросному листу'))
  self.assertTrue(result['ok'])
  refreshed=self.req('owner','GET','quality')
  updated=next(x for x in refreshed if x['id']==issue['id'])
  self.assertEqual(updated['resolution'],'verified')
  self.assertFalse(updated['can_edit'])
  self.req('owner','POST',f"quality/{issue['id']}",dict(working_value='',resolution='verified',note='Повторная проверка'),status=403)

 def test_persistence_restart_and_integrity(self):
  a=self.create(self.eq());self.act(a,'requester','T01','S02');before=self.detail(a);self.engine.dispose()
  # A separate Python process executes the same startup initialization as run.py.
  result=subprocess.run([sys.executable,'-c','from seed_demo import seed; seed(); from backend.db import engine,one; c=engine.connect(); print(one(c,"SELECT status,version_no FROM requests WHERE id=:i",i='+str(a)+')); c.close(); engine.dispose()'],cwd=ROOT,env=dict(os.environ),capture_output=True,text=True,timeout=30)
  self.assertEqual(result.returncode,0,result.stderr);self.assertIn('S02',result.stdout);self.assertEqual(self.detail(a)['request'],before['request'])
  with self.engine.connect() as con:
   self.assertFalse(self.rows(con,'PRAGMA foreign_key_check'));self.assertEqual(self.one(con,'PRAGMA integrity_check')['integrity_check'],'ok')

if __name__=='__main__':unittest.main()
