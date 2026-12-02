"""Load named draft fixtures from the supplied demo workbook, without advancing statuses."""
from backend.init_db import initialize
from backend.db import ROOT,engine,q,one
from backend.main import save
import openpyxl

def seed():
 initialize()
 w=openpyxl.load_workbook(ROOT/'database/demo_data.xlsx',data_only=True,read_only=True)
 users={'INI-A':'requester','INI-B':'requester_b','INI-C':'requester_c','INI-D':'requester_d','INI-E':'requester_e'}
 cats={'Оборудование':'equipment','ПО':'software','ВМ':'virtualization'}
 with engine.begin() as c:
  if one(c,"SELECT k FROM web_meta WHERE k='demo_drafts'"):
   w.close();return
  for row in w['Заявки'].iter_rows(min_row=5,values_only=True):
   code,author,cat,name,qty,cpu,ram,hdd,price,*_=row
   if not code:continue
   u=one(c,'SELECT * FROM users WHERE login=:l',l=users[author])
   if code=='D07': ii=[dict(category='equipment',name='MacBook',qty=3,quarter=1,reason='Спорная позиция'),dict(category='software',name='Figma Editor',qty=2,quarter=1,reason='Спорная позиция')]
   else: ii=[dict(category=cats[cat],name=name,qty=qty,vcpu=cpu,ram_gb=ram,hdd_gb=hdd,unit_price=price,quarter=1,reason='Тестирование потребности проекта',start_date='2027-01-01',end_date='2027-12-31')]
   i=save(c,dict(contact=u['full_name'],justification='Демонстрационный сценарий '+code,planning_year=2027,period_months=12,items=ii),u,source='demo')
   q(c,'UPDATE requests SET number=:n WHERE id=:i',n='DEMO-'+code,i=i)
  q(c,"INSERT INTO web_meta VALUES('demo_drafts','1')")
 w.close()
if __name__=='__main__': seed();print('Демонстрационные черновики готовы')
