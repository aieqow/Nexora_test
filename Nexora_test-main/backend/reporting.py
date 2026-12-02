"""Read-only reporting; all metrics computed on the server from the selected source."""
from collections import defaultdict
from datetime import datetime
from .db import rows,one
from .calculation import D,money,CATEGORIES,months_from_dates
from fastapi import HTTPException

def total(a,k):
 v=[D(str(x[k])) for x in a if x.get(k) is not None]
 return sum(v,D(0)) if v else None

def report(c,kind,u,department_id=None,category=None,source='excel',status=None,year=2027,batch_id=None,budget_owner=None,cost_state=None,months=None,date_from=None,date_to=None,metric=None,group='category'):
 def bad(s): raise HTTPException(400,s)
 if kind not in ('needs','budget','requests'): bad('Неизвестный отчёт')
 if source not in ('excel','app','demo','all') or (kind!='requests' and source=='all'): bad('Выберите один источник')
 empty_selection=department_id=='__none__' or category=='__none__'
 if department_id=='__none__':department_id=None
 if category=='__none__':category=None
 categories={v.strip() for v in str(category).split(',') if v.strip()} if category else set()
 if not categories.issubset(CATEGORIES): bad('Неизвестная категория')
 try: departments={int(v) for v in str(department_id).split(',')} if department_id else set()
 except ValueError: bad('Некорректное подразделение')
 if status and status not in {f'S{i:02}' for i in range(1,13)}: bad('Неизвестный статус')
 if status and kind!='requests' and source=='excel': bad('У исходных потребностей из Excel нет статуса заявки; снимите фильтр статуса или выберите рабочие заявки')
 if months is not None and not 1<=months<=12: bad('Период от 1 до 12 месяцев')
 if group not in ('category','department','position'): bad('Неизвестная группировка')
 if budget_owner not in (None,'it','department'): bad('Неизвестный владелец бюджета')
 if cost_state not in (None,'unknown','preliminary','confirmed','approved','actual'): bad('Неизвестная достоверность')
 for d in (date_from,date_to):
  if d:
   try: datetime.strptime(d,'%Y-%m-%d')
   except ValueError: bad('Некорректная дата')
 if date_from and date_to and date_from>date_to: bad('Начало периода позже окончания')
 if kind=='requests' and source=='excel': source='app'
 if kind=='needs':
  metric=metric or 'count'
  compatible={'vcpu':'virtualization','ram_gb':'virtualization','hdd_gb':'virtualization','tokens_day_total':'llm'}
  if metric in compatible and categories and compatible[metric] not in categories:bad('Показатель не относится к выбранной категории')
  if metric in compatible:categories={compatible[metric]}
  if metric=='qty' and (len(categories)!=1 or not categories.issubset({'equipment','software','neuro','waf','llm'})):bad('Выберите категорию с единым видом количества')
 
 scope='department_id IN (SELECT department_id FROM bi_department_scope WHERE user_id=:u)'; args=dict(u=u['id'])
 if empty_selection:scope+=' AND 1=0'
 if year is not None:
  scope+=' AND planning_year=:year';args['year']=year
 if departments:
  scope+=' AND department_id IN ('+','.join(':dep'+str(i) for i in range(len(departments)))+')';args.update({'dep'+str(i):v for i,v in enumerate(sorted(departments))})
 if kind=='requests': view='v_bi_requests'
 elif source=='excel':
  view='v_bi_import_budget'
  if batch_id is not None: scope+=' AND batch_id=:batch';args['batch']=batch_id
 else: view='v_bi_item_budget'
 if source!='excel' and source!='all': scope+=' AND source_type=:source';args['source']=source
 if status and source!='excel': scope+=' AND status=:status';args['status']=status
 if categories and kind!='requests':
  scope+=' AND category IN ('+','.join(':cat'+str(i) for i in range(len(categories)))+')';args.update({'cat'+str(i):v for i,v in enumerate(sorted(categories))})
 data=rows(c,'SELECT * FROM '+view+' WHERE '+scope,**args)
 deps={x['id']:x['name'] for x in rows(c,'SELECT * FROM departments')};current={x['department_id']:x for x in rows(c,'SELECT * FROM v_bi_current_resources')}
 plan=[]; history=[]; result=[]
 for x in data:
  x['department']=deps.get(x['department_id'])
  if kind=='requests':
   r=one(c,'SELECT number,approved_at FROM requests WHERE id=:i',i=x['id']); x.update(r)
   ii=rows(c,'SELECT id,category,name FROM request_items WHERE request_id=:i',i=x['id']); cc=sorted({i['category'] for i in ii});x['categories']=', '.join(CATEGORIES[k] for k in cc)
   if categories and not categories.intersection(cc): continue
   if date_from and (not x['submitted_at'] or str(x['submitted_at'])[:10]<date_from):continue
   if date_to and (not x['submitted_at'] or str(x['submitted_at'])[:10]>date_to):continue
   hh=rows(c,'SELECT created_at,from_status,to_status,transition_code FROM request_history WHERE request_id=:i AND transition_code IS NOT NULL ORDER BY id',i=x['id'])
   for j,h in enumerate(hh):
    end=hh[j+1]['created_at'] if j+1<len(hh) else None
    try: duration=round((datetime.fromisoformat(str(end))-datetime.fromisoformat(str(h['created_at']))).total_seconds()/60,2) if end else None
    except ValueError: duration=None
    history.append(dict(number=x['number'],**h,minutes=duration))
   for i in ii:
    if categories and i['category'] not in categories:continue
    a=one(c,'SELECT * FROM item_approvals WHERE item_id=:i',i=i['id'])
    if not a:continue
    f=one(c,'SELECT SUM(qty) qty,SUM(vcpu) vcpu,SUM(ram_gb) ram_gb,SUM(hdd_gb) hdd_gb FROM fulfillment_events WHERE item_id=:i',i=i['id'])
    for k,label in ([('vcpu','vCPU, шт.'),('ram_gb','RAM, ГБ'),('hdd_gb','HDD, ГБ')] if i['category']=='virtualization' else [('qty','шт.' if i['category']!='vipnet' else 'закупка')]):
     p=a['approved_'+k]; p=1 if p is None and i['category']=='vipnet' else p
     if p is None:continue
     p=D(str(p));done=D(str(f[k] or 0));plan.append(dict(number=x['number'],name=i['name'],unit=label,approved=p,fulfilled=done,remaining=max(D(0),p-done),percent=money(done*100/p) if p else None))
   result.append(x);continue
  if source=='excel':
   # Keep real quantified needs even when price is unknown; skip empty import placeholders.
   if not any(x.get(k) is not None and D(str(x[k]))>0 for k in ('qty','vcpu','ram_gb','hdd_gb','reported_cost','tokens_day_total')):continue
   linked=one(c,'SELECT r.id request_id,r.number,r.status,r.submitted_at FROM web_import_drafts l JOIN requests r ON r.id=l.request_id WHERE l.imported_need_id=:i',i=x['id'])
   if linked:
    x.update(linked)
    b=one(c,'SELECT * FROM v_bi_item_budget WHERE request_id=:i AND category=:cat ORDER BY item_id LIMIT 1',i=linked['request_id'],cat=x['category']) or {}
    for k in ('estimated_annual_cost','confirmed_cost','approved_cost','actual_cost','monthly_cost','project_period_cost'):
     if k in b:x[k]=b[k]
   if status and x.get('status')!=status:continue
  if source!='excel':
   i=one(c,'SELECT qty,vcpu,ram_gb,hdd_gb,reason,tokens_per_employee_day,expected_effect,quantity_basis,unit_price,budget_owner_department_id,start_date,end_date FROM request_items WHERE id=:i',i=x['item_id']);x.update(i or {});x['tokens_day_total']=x['qty']*x['tokens_per_employee_day'] if x.get('qty') is not None and x.get('tokens_per_employee_day') is not None else None
   r=one(c,'SELECT number,submitted_at FROM requests WHERE id=:i',i=x['request_id']) or {};x.update(r)
   x['reported_cost']=None;x['calculated_month']=x.get('monthly_cost')
   if not any(x.get(k) is not None and D(str(x[k]))>0 for k in ('qty','vcpu','ram_gb','hdd_gb','estimated_annual_cost','tokens_day_total')):continue
  x['source_type']=source
  x.pop('employees',None) # no personnel names in BI reports
  x['budget_owner']='it' if x['category']=='neuro' else 'department';x['budget_owner_name']='Дирекция ИТ' if x['budget_owner']=='it' else x['department']
  x['pnl_consumer']=x['department'] if x['category']=='neuro' else None
  x['current_qty']=current.get(x['department_id'],{}).get({'waf':'waf_services','neuro':'neuro_users'}.get(x['category'],'__none'))
  x['warning']='Запрос ниже текущего объёма — проверить обоснование' if x['current_qty'] is not None and x.get('qty') is not None and x['qty']<x['current_qty'] else ('Проверить исходные объёмы' if source=='excel' and x['category']=='virtualization' else None)
  x['unit']={'equipment':'шт.','software':'лицензий','neuro':'лицензий','waf':'сервисов','llm':'сотрудников','vipnet':None,'virtualization':None}[x['category']]
  if x['category']=='virtualization' and (months or (source!='excel' and months_from_dates(x))):
   scenario=months or months_from_dates(x)
   exact=x.get('vm_month_exact')
   if exact is None and all(x.get(k) is not None for k in ('vcpu','ram_gb','hdd_gb')):
    # Imported view annual uses tariff register; derive exact from same register, not rounded annual.
    t={z['resource']:D(str(z['price'])) for z in rows(c,'SELECT resource,price FROM tariffs WHERE valid_from<=:d ORDER BY valid_from',d=f"{x.get('planning_year') or year or datetime.now().year}-01-01")}
    if all(k in t for k in ('vcpu','ram_gb','hdd_gb')):exact=sum(D(str(x[k]))*t[k] for k in ('vcpu','ram_gb','hdd_gb'))
   x['project_period_cost']=money(D(str(exact))*scenario) if exact is not None else None
  if x['category']=='virtualization' and not months and source!='excel' and not months_from_dates(x):x['project_period_cost']=None
  x['cost_state']='actual' if x.get('actual_cost') is not None else 'approved' if x.get('approved_cost') is not None else 'confirmed' if x.get('confirmed_cost') is not None else 'preliminary' if x.get('estimated_annual_cost') is not None else 'unknown'
  if budget_owner and x['budget_owner']!=budget_owner:continue
  if cost_state and x['cost_state']!=cost_state:continue
  if kind=='needs' and metric!='count' and x.get(metric) is None:continue
  result.append(x)
 kpis={'Записей':len(result)};series={};summary={}
 if kind=='requests':
  series={s['code']:0 for s in rows(c,'SELECT code FROM request_statuses ORDER BY code')}
  for x in result:series[x['status']]+=1
  times=[x['last_cycle_minutes'] for x in result if x['status']=='S12' and x['last_cycle_minutes'] is not None]
  kpis['Поданных заявок']=sum(bool(x.get('submitted_at')) and x['status']!='S01' for x in result)
  kpis['Черновиков']=series['S01']
  kpis.update({'На согласовании':sum(series[f'S{i:02}'] for i in range(2,7)),'В исполнении':series['S10'],'Закрыто':series['S12'],'Возвраты':sum(x['returns_count'] for x in result)})
 else:
  kpis['Позиций потребности']=len(result)
  kpis['Поданных заявок']=len({x['request_id'] for x in result if x.get('request_id') and x.get('submitted_at') and x.get('status')!='S01'})
  kpis.update({'Подразделений':len({x['department_id'] for x in result}),'Категорий':len({x['category'] for x in result})})
  if kind=='budget':
   for k,label in [('reported_cost','Исходная сумма, ₽'),('estimated_annual_cost','Известная оценка, ₽'),('confirmed_cost','Проверено, ₽'),('approved_cost','Утверждено, ₽'),('actual_cost','Факт, ₽')]:kpis[label]=total(result,k)
   kpis['Без оценки']=sum(x.get('estimated_annual_cost') is None for x in result)
   metric=metric or 'estimated_annual_cost'
   if metric not in ('estimated_annual_cost','confirmed_cost','approved_cost','actual_cost','reported_cost','project_period_cost','calculated_month'):bad('Неизвестный показатель бюджета')
   vip=[x for x in result if x['category']=='vipnet'];summary['vipnet']=dict(positions=len(vip),departments=len({x['department_id'] for x in vip}),known=total(vip,'estimated_annual_cost'))
   summary['owners']=[dict(owner=k,estimated=total([x for x in result if x['budget_owner']==v],'estimated_annual_cost')) for v,k in [('it','ИТ'),('department','Подразделения')]]
  else:
   metric=metric or 'count'
   if metric not in ('count','vcpu','ram_gb','hdd_gb','tokens_day_total','qty'):bad('Неизвестный показатель потребности')
   if metric=='qty' and len(categories)!=1:bad('Для количества выберите одну категорию')
   if metric!='count':kpis['Объём выбранного ресурса']=total(result,metric)
  for x in result:
   k=x['category'] if group=='category' else x['department'] if group=='department' else CATEGORIES[x['category']]+' · '+str(x.get('name') or 'Без названия');v=1 if metric=='count' else x.get(metric)
   if v is not None:series[k]=series.get(k,0)+v
 return dict(rows=result,kpis=kpis,series=series,summary=summary,source=source,plan_fact=plan,stage_history=history,metric=metric,group=group,filters=dict(department_id=department_id,category=category,status=status,source=source,year=year if year is not None else 'all',batch_id=batch_id,budget_owner=budget_owner,cost_state=cost_state,months=months,date_from=date_from,date_to=date_to),updated_at=datetime.now().isoformat())
