from .calculation import D, money, months_from_dates
from .db import rows, one

def position_warnings(data):
 out=[]
 for n,i in enumerate(data.get('items',[]),1):
  cat=i.get('category'); p=f'Позиция {n}: '
  reason=str(i.get('reason') or data.get('justification') or '').strip()
  if len(reason)<25 or reason.lower().rstrip('.') in ('надо для проекта','нужен новый макбук','второй монитор, для оптимизации работы'):
   out.append(p+'Обоснование требует проверки: укажите задачу, получателей и ожидаемый результат.')
  text=' '.join(str(i.get(k) or '') for k in ('name','reason')).lower()
  if cat in ('equipment','software') and any(w in text for w in ('macbook','макбук','figma','фигма')): out.append(p+'MacBook / Figma: требуется документальное основание допустимости закупки по реестру.')
  if cat=='virtualization':
   if months_from_dates(i) is None:out.append(p+'Стоимость за период неизвестна без корректных дат; годовой бюджет рассчитывается отдельно.')
   try:
    if D(str(i.get('vcpu') or 0))>D(str(i.get('hdd_gb') or 0)):out.append(p+'Проверьте соотношение vCPU/RAM/HDD.')
   except ArithmeticError:pass
  if cat=='neuro':out.append(p+'Сверьте количество пользователей с оплачиваемыми лицензиями. Закупка — бюджет ИТ, PnL — подразделение.')
  if cat=='waf':out.append(p+'Указывается общий план сервисов, включая текущие; сокращение требует обоснования.')
  if cat=='llm':out.append(p+'Тариф и количественная экономия не подтверждены. Токены не являются денежной стоимостью.')
  if cat=='vipnet':out.append(p+'Проверьте состав закупки и основание суммы; номер бюджета обязателен. Количество и цену единицы не выдумывать.')
 return out

def snapshot_report(c):
 rr=rows(c,'SELECT * FROM v_bi_resource_snapshots WHERE batch_id=1 ORDER BY department_id')
 out=[]
 for x in rr:
  vm=D(str(x['calculated_vm_month']));orig=D(str(x['vm_cost_month']))
  out.append(dict(department=x['department_name'],original_vm=money(orig),calculated_vm=money(vm),difference=money(vm-orig),waf_count=x['waf_services'],neuro_count=x['neuro_users']))
 sums=one(c,'SELECT * FROM v_bi_snapshot_totals WHERE batch_id=1')
 return dict(rows=out,totals=dict(original_vm=sums['original_vm_month'],calculated_vm=sums['calculated_vm_month'],waf_count=sums['waf_count'],waf_estimate=sums['waf_count']*1000,neuro_count=sums['neuro_count'],neuro_estimate=sums['neuro_count']*1500),note='Исходный снимок, не фактические расходы. Рабочие тарифы WAF 1000 и Нейрошлюза 1500 не подтверждены; одна лицензия на пользователя — допущение.')
