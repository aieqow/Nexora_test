"""Populate a separate demonstration database with real workflow transitions."""
from fastapi.testclient import TestClient
from backend.main import app
from seed_demo import seed
from backend.db import engine,one,q
from uuid import uuid4

def prepare():
 seed()
 with engine.connect() as c:
  if one(c,"SELECT k FROM web_meta WHERE k='showcase_v4'"):return
 clients={}
 for name in ('requester','head','owner','director','approver','executor'):
  client=TestClient(app,headers={'X-Nexora':'1'});assert client.post('/api/login',json={'login':name,'password':'NexoraDemo2027!'}).status_code==200;clients[name]=client
 def call(w,method,path,data=None):
  r=clients[w].request(method,'/api/'+path,json=data);assert r.status_code==200,(w,path,r.text);return r.json()
 def create(name,vm=False):
  item=dict(category='virtualization',name=name,vcpu=30,ram_gb=16,hdd_gb=40,start_date='2027-01-01',end_date='2027-06-30',reason='Учебный проект') if vm else dict(category='equipment',name=name,qty=3,unit_price=10000,quarter=1,reason='Учебный проект')
  return call('requester','POST','requests',dict(contact='Учебный пользователь',justification='Учебный сценарий: '+name,planning_year=2027,items=[item],source_type='demo',submit=True))['id']
 def act(i,w,code):
  d=call('requester','GET',f'requests/{i}');return call(w,'POST',f'requests/{i}/action',dict(code=code,version_no=d['request']['version_no'],comment='Учебная проверка',confirmed=True,reviews=[dict(item_id=x['id'],decision='confirmed',note='Учебная проверка') for x in d['items']]))
 def advance(i,n):
  for w,code in [('requester','T01'),('head','T02'),('owner','T04'),('approver','T08'),('executor','T09')][:n]:act(i,w,code)
 for name,n in [('Мониторы — руководителю',1),('Мониторы — владельцу',2),('Мониторы — утверждение',3),('Мониторы — к исполнению',4),('Мониторы — частичный факт',5),('Мониторы — закрытая',5)]:
  i=create(name);advance(i,n)
  if n==5:
   x=call('requester','GET',f'requests/{i}')['items'][0]['id'];closed='закрытая' in name;call('executor','POST',f'requests/{i}/fact',dict(item_id=x,version_no=1,external_key=uuid4().hex,qty=3 if closed else 1,actual_cost=30000 if closed else 10000))
   if closed:act(i,'executor','T11')
 i=create('ВМ — запрос фонда',True)
 for w,code in [('requester','T01'),('head','T02'),('owner','T03')]:act(i,w,code)
 with engine.begin() as c:q(c,"INSERT INTO web_meta VALUES('showcase_v4','1')");q(c,'DELETE FROM web_sessions')
if __name__=='__main__':prepare()
