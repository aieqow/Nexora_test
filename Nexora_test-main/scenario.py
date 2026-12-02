"""Set independent demo free balances from workbook. Stop server before use."""
import argparse
import openpyxl
from backend.init_db import initialize
from backend.db import ROOT,engine,q,one
p=argparse.ArgumentParser(description=__doc__);p.add_argument('scenario',choices=['F01','F02','F03','F04','F05']);a=p.parse_args();initialize()
w=openpyxl.load_workbook(ROOT/'database/demo_data.xlsx',data_only=True,read_only=True)
r=next(r for r in w['Остатки'].iter_rows(min_row=5,values_only=True) if r[0]==a.scenario)
with engine.begin() as c:
 if one(c,"SELECT id FROM requests WHERE status IN ('S02','S03','S04','S05','S06','S09','S10') LIMIT 1") or one(c,'SELECT id FROM resource_reservations WHERE released_at IS NULL LIMIT 1'):
  raise SystemExit('Есть активные заявки или резервы. Используйте отдельную свежую копию проекта.')
 # Recompute physical pool from all department limits and help fund; retain already allocated amounts.
 q(c,'UPDATE department_limits SET vcpu_limit=(SELECT vcpu FROM department_resources WHERE department_id=4)-fund_vcpu_used+:v,ram_limit=(SELECT ram_gb FROM department_resources WHERE department_id=4)-fund_ram_used+:r,hdd_limit=(SELECT hdd_gb FROM department_resources WHERE department_id=4)-fund_hdd_used+:h WHERE department_id=4',v=r[1],r=r[2],h=r[3])
 q(c,'UPDATE resource_help_fund SET vcpu_limit=vcpu_used+:v,ram_limit=ram_used+:r,hdd_limit=hdd_used+:h',v=r[4],r=r[5],h=r[6])
 q(c,'UPDATE resource_pools SET vcpu_total=(SELECT SUM(vcpu_limit) FROM department_limits)+(SELECT vcpu_limit FROM resource_help_fund),ram_total=(SELECT SUM(ram_limit) FROM department_limits)+(SELECT ram_limit FROM resource_help_fund),hdd_total=(SELECT SUM(hdd_limit) FROM department_limits)+(SELECT hdd_limit FROM resource_help_fund)')
 q(c,"INSERT OR REPLACE INTO web_meta VALUES('scenario',:s)",s=a.scenario)
print('Условные остатки '+a.scenario+' установлены. Запустите python run.py')
