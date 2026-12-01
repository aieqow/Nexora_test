import sqlite3, os, hashlib
from contextlib import closing
from .db import ROOT,DB,hashpw

def extensions(c):
 c.execute("CREATE TABLE IF NOT EXISTS web_quality_reviews(id INTEGER PRIMARY KEY, issue_id INTEGER NOT NULL REFERENCES data_quality_issues(id), actor_id INTEGER NOT NULL REFERENCES users(id), note TEXT NOT NULL, old_value TEXT, new_value TEXT, old_status TEXT, new_status TEXT, created_at DATETIME DEFAULT CURRENT_TIMESTAMP)")
 c.execute('''CREATE TABLE IF NOT EXISTS web_import_drafts(
 imported_need_id INTEGER PRIMARY KEY REFERENCES imported_needs(id),
 request_id INTEGER NOT NULL UNIQUE REFERENCES requests(id),
 created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP)''')
 if not c.execute("SELECT 1 FROM web_meta WHERE k='migration_v3'").fetchone():
  c.executescript('BEGIN IMMEDIATE;\n'+(ROOT/'database/migration_v3.sql').read_text(encoding='utf-8'))
  if 'active_role' not in [r[1] for r in c.execute('PRAGMA table_info(web_sessions)')]: c.execute('ALTER TABLE web_sessions ADD COLUMN active_role TEXT')
  # Existing versions retain their JSON; normalize tariff evidence when the snapshot has the required IDs.
  import json
  for req,ver,snapshot in c.execute('SELECT request_id,version_no,snapshot FROM request_versions').fetchall():
   obj=json.loads(snapshot); idx={x['id']:n for n,x in enumerate(obj.get('items',[]),1)}
   for t in obj.get('tariffs',[]):
    if t.get('item_id') in idx: c.execute('INSERT OR IGNORE INTO web_version_tariffs VALUES(?,?,?,?,?,?,?)',(req,ver,idx[t['item_id']],t['tariff_id'],t['price'],t['period'],t['is_confirmed']))
  c.execute("INSERT INTO web_meta VALUES('migration_v3','1')")
  c.commit()

def route_pending_to_head(c):
 # Local stand: one common manager; preserve historical decisions and request departments.
 row=c.execute("SELECT u.id FROM users u JOIN user_roles r ON r.user_id=u.id WHERE u.login='head' AND u.is_active=1 AND r.role_code='MGR'").fetchone()
 if not row:return
 uid=row[0]
 for req,ver in c.execute("SELECT id,version_no FROM requests WHERE status='S02' AND version_no>0 AND author_id<>?",(uid,)).fetchall():
  old=[x[0] for x in c.execute("SELECT user_id FROM request_assignments WHERE request_id=? AND version_no=? AND role_code='MGR'",(req,ver))]
  if old==[uid]:continue
  c.execute("DELETE FROM request_assignments WHERE request_id=? AND version_no=? AND role_code='MGR'",(req,ver))
  c.execute("INSERT INTO request_assignments(request_id,version_no,role_code,user_id) VALUES(?,?,'MGR',?)",(req,ver,uid))
  import json
  c.execute("INSERT INTO request_history(request_id,actor_kind,action,from_status,to_status,comment,changes,version_no) VALUES(?,'system','reassign_manager','S02','S02',?,?,?)",(req,'Передано общему руководителю',json.dumps({'old_user_ids':old,'new_user_id':uid}),ver))

def initialize():
 DB.parent.mkdir(parents=True,exist_ok=True)
 if DB.exists():
  with closing(sqlite3.connect(DB)) as c, c:
   c.execute('PRAGMA foreign_keys=ON')
   if c.execute("SELECT 1 FROM sqlite_master WHERE name='web_meta'").fetchone():
    extensions(c);route_pending_to_head(c);return
  raise RuntimeError('Existing database is incomplete; back it up before replacing')
 tmp=DB.with_suffix('.tmp');tmp.unlink(missing_ok=True)
 try:
  with closing(sqlite3.connect(tmp)) as c, c:
   c.executescript((ROOT/'database/schema_sqlite.sql').read_text(encoding='utf-8'))
   c.executescript('''CREATE TABLE web_sessions(token TEXT PRIMARY KEY,user_id INTEGER NOT NULL REFERENCES users(id),expires_at DATETIME NOT NULL);
CREATE TABLE web_meta(k TEXT PRIMARY KEY,v TEXT NOT NULL);
CREATE TABLE web_import_files(batch_id INTEGER PRIMARY KEY REFERENCES import_batches(id),content BLOB NOT NULL);
CREATE TABLE web_tariff_audit(id INTEGER PRIMARY KEY,actor_id INTEGER NOT NULL,tariff_id INTEGER NOT NULL,note TEXT NOT NULL,created_at DATETIME DEFAULT CURRENT_TIMESTAMP);
CREATE TABLE web_budget_numbers(number TEXT PRIMARY KEY,department_id INTEGER NOT NULL REFERENCES departments(id));
INSERT INTO web_budget_numbers SELECT 'DEMO-2027-'||id,id FROM departments;
CREATE TRIGGER requests_updated AFTER UPDATE ON requests BEGIN UPDATE requests SET updated_at=CURRENT_TIMESTAMP WHERE id=NEW.id; END;
''')
   for uid, in c.execute('SELECT id FROM users').fetchall():c.execute('UPDATE users SET password_hash=? WHERE id=?',(hashpw('NexoraDemo2027!'),uid))
   for login,name,role,dep in [('requester_b','Инициатор ПЦ-B','INI',6),('head_b','Руководитель ПЦ-B','MGR',6),('requester_c','Инициатор C','INI',4),('requester_d','Инициатор D','INI',4),('requester_e','Инициатор E','INI',6)]:
    uid=c.execute('INSERT INTO users(login,password_hash,full_name,role_code,department_id,is_active) VALUES(?,?,?,?,?,1)',(login,hashpw('NexoraDemo2027!'),name,role,dep)).lastrowid;c.execute('INSERT INTO user_roles VALUES(?,?)',(uid,role))
   for ref,orig,ex in [('GEN-01 Контактное лицо',None,'Заполнить контакт'),('HW-02 Мониторы','второй монитор','Уточнить необходимость и цену'),('VM-04 Сроки',None,'Указать даты проекта'),('VPN-01 Бюджет',None,'Номера бюджетов не предоставлены; проверить состав закупки'),('LLM-01','6 × 2 млн','Нет тарифа и числовой оценки эффекта'),('NG-02 Лицензии','314 пользователей','Проверить соответствие пользователя лицензии')]:
    c.execute("INSERT INTO data_quality_issues(batch_id,source_ref,original_value,explanation,resolution) VALUES(1,?,?,?,'review_required')",(ref,orig,ex))
   extensions(c)
   route_pending_to_head(c)
   c.execute("INSERT INTO web_meta VALUES('initialized','1')")
   assert not c.execute('PRAGMA foreign_key_check').fetchall()
  os.replace(tmp,DB)
 except BaseException:
  tmp.unlink(missing_ok=True);raise
if __name__=='__main__':initialize()
