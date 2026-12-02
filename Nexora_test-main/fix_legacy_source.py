"""Opt-in correction of old requests mislabeled demo in version 1. Stop the server first."""
import argparse,sqlite3
from contextlib import closing
from datetime import datetime
from pathlib import Path
DB=Path(__file__).resolve().parent/'database'/'nexora.db'
p=argparse.ArgumentParser(description='Исправление метки источника старых заявок. Сначала остановите сервер.')
p.add_argument('--working-ids',type=int,nargs='+',help='Только явно выбранные ID заявок, которые действительно являются рабочими')
p.add_argument('--apply',action='store_true',help='Применить после просмотра')
a=p.parse_args()
if not DB.is_file():raise SystemExit('База не найдена')
with closing(sqlite3.connect(DB)) as c:
 c.row_factory=sqlite3.Row;c.execute('PRAGMA foreign_keys=ON')
 rows=c.execute("SELECT id,number,status,source_type,justification FROM requests WHERE source_type='demo' AND number LIKE 'REQ-%' ORDER BY id").fetchall()
 print('Старые пользовательские заявки с меткой demo (могут быть учебными):')
 for r in rows: print(r['id'],r['number'],r['status'],r['justification'])
 if not a.working_ids or not a.apply: print('Без --working-ids ID ... --apply данные не изменяются.');raise SystemExit(0)
 allowed={r['id'] for r in rows};chosen=set(a.working_ids)
 if not chosen<=allowed:raise SystemExit('Выберите только перечисленные ID. Встроенные DEMO-* не меняются.')
 backup=DB.with_name('nexora.before-source-fix-'+datetime.now().strftime('%Y%m%d-%H%M%S-%f')+'.db')
 with closing(sqlite3.connect(backup)) as b:c.backup(b)
 with c:
  c.execute('BEGIN IMMEDIATE')
  for i in sorted(chosen):
   c.execute("UPDATE requests SET source_type='app' WHERE id=? AND source_type='demo'",(i,))
   c.execute("UPDATE fulfillment_events SET source_type='app' WHERE item_id IN (SELECT id FROM request_items WHERE request_id=?)",(i,))
   c.execute("UPDATE resource_allocations SET source_type='app' WHERE item_id IN (SELECT id FROM request_items WHERE request_id=?)",(i,))
   c.execute("INSERT INTO request_history(request_id,actor_kind,action,from_status,to_status,comment,version_no) SELECT id,'system','source_fix',status,status,'Явно выбранная оператором исправленная классификация demo → app',version_no FROM requests WHERE id=?",(i,))
  assert not c.execute('PRAGMA foreign_key_check').fetchall()
 print('Изменены только указанные записи и связанные метки факта. Резервная копия:',backup)
