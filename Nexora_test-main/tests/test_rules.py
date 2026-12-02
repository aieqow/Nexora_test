import unittest
from decimal import Decimal as D
from backend.calculation import pricing,coverage,validate
from pathlib import Path
class Rules(unittest.TestCase):
 def setUp(self): self.t={k:{'price':D(v),'is_confirmed':True} for k,v in [('vcpu','15.342'),('ram_gb','119.131'),('hdd_gb','22.905')]}
 def vm(self,c,r,h,m=12): return pricing(dict(category='virtualization',vcpu=c,ram_gb=r,hdd_gb=h),self.t,m)
 def test_annual(self): self.assertEqual(self.vm(150,16,4,3)['annual'],D('51588.19'))
 def test_month(self): self.assertEqual(self.vm(150,16,4)['monthly'],D('4299.02'))
 def test_period(self): self.assertEqual(self.vm(150,16,4,3)['period'],D('12897.05'))
 def test_small(self): self.assertEqual(self.vm(1,2,10)['annual'],D('5791.85'))
 def test_double(self): self.assertEqual(self.vm(2,4,20)['annual'],D('11583.70'))
 def test_unknown_period(self): self.assertIsNone(self.vm(1,2,10,None)['period'])
 def test_unknown_price(self): self.assertIsNone(pricing({'category':'equipment','qty':3},self.t)['annual'])
 def test_llm(self): self.assertEqual(pricing({'category':'llm','qty':6,'tokens_per_employee_day':2000000},self.t)['tokens'],12000000)
 def test_vipnet(self): self.assertEqual(pricing({'category':'vipnet','reported_cost':264851},self.t)['annual'],D('264851.00'))
 def test_working_tariff(self): self.assertFalse(pricing({'category':'waf','qty':2},{'waf_service':{'price':D(1000),'is_confirmed':False}})['confirmed'])
 def test_fund(self): self.assertEqual(coverage((10,0,0),(6,0,0),(5,0,0),(20,0,0)),((6,0,0),(4,0,0),(0,0,0)))
 def test_physical(self): self.assertEqual(coverage((10,0,0),(6,0,0),(5,0,0),(8,0,0))[2],(2,0,0))
 def test_missing_contact(self): self.assertTrue(validate({'items':[]})[0])
 def test_fractional_cpu(self): self.assertTrue(validate({'contact':'x','justification':'x','items':[{'category':'virtualization','name':'x','reason':'x','vcpu':'1.5','ram_gb':2,'hdd_gb':3,'start_date':'2027-01-01','end_date':'2027-02-01'}]})[0])
 def test_schema(self):
  sql=(Path(__file__).parents[1]/'database/Nexora_mysql_final_v3.sql').read_text();self.assertTrue(all(f"'T{i:02}'" in sql for i in range(1,22)));self.assertTrue(all(f"'S{i:02}'" in sql for i in range(1,13)))
if __name__=='__main__':unittest.main()
