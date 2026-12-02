import json, hashlib, secrets, os
from decimal import Decimal
from pathlib import Path
from sqlalchemy import create_engine, text, event
from sqlalchemy.engine import URL
ROOT=Path(__file__).resolve().parents[1]
DB=Path(os.environ.get('NEXORA_DB_PATH',str(ROOT/'database'/'nexora.db'))).resolve()
engine=create_engine(URL.create('sqlite',database=str(DB)),connect_args={'timeout':30,'check_same_thread':False})
@event.listens_for(engine,'connect')
def configure(dbapi,record):
 dbapi.isolation_level=None
 dbapi.execute('PRAGMA foreign_keys=ON')
 dbapi.execute('PRAGMA busy_timeout=30000')
@event.listens_for(engine,'begin')
def begin(c): c.exec_driver_sql('BEGIN IMMEDIATE')
def q(c,sql,**kw): return c.execute(text(sql),{k:float(v) if isinstance(v,Decimal) else v for k,v in kw.items()})
def rows(c,sql,**kw): return [{k:Decimal(str(v)) if isinstance(v,float) else v for k,v in r.items()} for r in q(c,sql,**kw).mappings()]
def one(c,sql,**kw): return next(iter(rows(c,sql,**kw)),None)
def js(x): return json.dumps(x,ensure_ascii=False,default=str)
def hashpw(p):
 s=secrets.token_bytes(16); return 'pbkdf2_sha256$600000$'+s.hex()+'$'+hashlib.pbkdf2_hmac('sha256',p.encode(),s,600000).hex()
def verify(p,h):
 try:
  a,n,s,d=h.split('$'); return a=='pbkdf2_sha256' and secrets.compare_digest(hashlib.pbkdf2_hmac('sha256',p.encode(),bytes.fromhex(s),int(n)).hex(),d)
 except (ValueError,TypeError): return False
