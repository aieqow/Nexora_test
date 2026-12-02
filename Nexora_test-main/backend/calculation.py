from decimal import Decimal, ROUND_HALF_UP, InvalidOperation
from datetime import date
D=Decimal
KEYS=('vcpu','ram_gb','hdd_gb')
CATEGORIES={'equipment':'Оборудование','virtualization':'Виртуализация','software':'ПО','neuro':'Нейрошлюз','waf':'WAF','llm':'Локальные LLM','vipnet':'VipNet'}
def num(x):
 try:
  a=D(str(x)); assert a.is_finite() and 0<=a<=D('1000000000'); return a
 except (InvalidOperation,AssertionError,ValueError,TypeError): raise ValueError('Некорректное число: '+str(x))
def money(x): return x.quantize(D('.01'),rounding=ROUND_HALF_UP)
def fulfillment_cost(data, qty, is_vm=False):
 # Legacy actual_cost is an operation total; new unit_price is per unit.
 if is_vm and any(data.get('price_'+k) not in ('',None) for k in KEYS):
  if data.get('actual_cost') not in ('',None) or data.get('unit_price') not in ('',None): raise ValueError('Укажите только тарифы ресурсов')
  total=D(0)
  for k in KEYS:
   amount=num(data.get(k) or 0); raw=data.get('price_'+k)
   if amount and raw in ('',None): raise ValueError('Укажите цену каждого выдаваемого ресурса')
   if raw not in ('',None):
    price=num(raw)
    if price!=money(price): raise ValueError('Цена: до двух знаков после запятой')
    total+=amount*price
  return money(num(total))
 unit=data.get('unit_price')
 total=data.get('actual_cost')
 if unit not in ('',None):
  if is_vm or qty is None or qty<=0: raise ValueError('Цена единицы требует положительного количества; для ВМ укажите общую сумму')
  if total not in ('',None): raise ValueError('Укажите либо цену единицы, либо общую сумму')
  price=num(unit)
  if price!=money(price): raise ValueError('Цена единицы: не более двух знаков после запятой')
  return money(num(price*qty))
 return money(num(total)) if total not in ('',None) else None

def vector(i): return tuple(num(i.get(k) or 0) for k in KEYS)
def months_from_dates(i):
 try:
  start=date.fromisoformat(i.get('start_date') or '');end=date.fromisoformat(i.get('end_date') or '')
  m=(end.year-start.year)*12+end.month-start.month+1
  return m if start<=end and 1<=m<=12 else None
 except (ValueError,TypeError):return None

def pricing(i,t,months=None):
 cat=i['category']; m=None; a=None; used=[]; tokens=None
 if cat=='virtualization':
  used=[t.get(k) for k in KEYS]
  if all(used) and any(i.get(k) not in (None,'') for k in KEYS): m=sum(x*y['price'] for x,y in zip(vector(i),used)); a=money(m*12)
 elif cat in ('waf','neuro'):
  used=[t.get('waf_service' if cat=='waf' else 'neuro_license')]
  if used[0] and i.get('qty') not in (None,''): a=money(num(i['qty'])*used[0]['price'])
 elif cat in ('equipment','software') and i.get('unit_price') not in (None,''): a=money(num(i['qty'])*num(i['unit_price']))
 elif cat=='vipnet' and i.get('reported_cost') not in (None,''): a=money(num(i['reported_cost']))
 elif cat=='llm' and i.get('qty') not in (None,'') and i.get('tokens_per_employee_day') not in (None,''): tokens=num(i['qty'])*num(i['tokens_per_employee_day'])
 return dict(annual=a,monthly=money(m) if m is not None else None,period=money(m*months) if m is not None and months else None,tokens=tokens,tariffs=[x for x in used if x],confirmed=bool(used) and all(x and x['is_confirmed'] for x in used) and a is not None)
def coverage(need,dept,fund,pool):
 own=tuple(min(n,max(D(0),d),max(D(0),p)) for n,d,p in zip(need,dept,pool)); reserve=tuple(min(n-o,max(D(0),f),max(D(0),p-o)) for n,o,f,p in zip(need,own,fund,pool)); return own,reserve,tuple(n-o-r for n,o,r in zip(need,own,reserve))
def validate(data):
 errors=[]; warnings=[]
 for k in ('contact','justification'):
  if not str(data.get(k) or '').strip(): errors.append('Заполните '+{'contact':'контактное лицо','justification':'обоснование'}[k])
 if not data.get('items'): errors.append('Добавьте позиции')
 for n,i in enumerate(data.get('items',[]),1):
  pre=f'Позиция {n}: '
  try:
   cat=i['category']; assert cat in CATEGORIES
   if not str(i.get('name') or '').strip() or not str(i.get('reason') or '').strip(): errors.append(pre+'укажите название и обоснование')
   if cat=='virtualization':
    v=vector(i)
    if not any(v) or v[0]!=int(v[0]): errors.append(pre+'укажите положительный объём и целый vCPU')
    if date.fromisoformat(i.get('start_date') or '')>date.fromisoformat(i.get('end_date') or ''): errors.append(pre+'неверный период')
    if v[0]>v[2] or v[0]>v[1]*4: warnings.append(pre+'проверьте соотношение CPU/RAM/HDD')
   elif cat!='vipnet':
    v=num(i.get('qty')); 
    if v!=int(v) or (v==0 and cat not in ('waf','neuro')): errors.append(pre+'некорректное количество')
   if cat in ('waf','vipnet') and not str(data.get('budget_number') or '').strip(): errors.append(pre+'укажите номер бюджета')
   if cat=='vipnet' and i.get('reported_cost') in (None,''): errors.append(pre+'укажите сумму закупки')
   if cat in ('equipment','software') and not i.get('quarter'): errors.append(pre+'укажите квартал закупки')
   if cat in ('equipment','software'): warnings.append(pre+'владелец должен проверить допустимость и цену')
   if cat=='llm': num(i.get('tokens_per_employee_day')); warnings.append(pre+'нет подтверждённого тарифа LLM')
   if cat in ('equipment','software') and i.get('unit_price') in ('',None): warnings.append(pre+'цена неизвестна')
  except (ValueError,KeyError,AssertionError,TypeError): errors.append(pre+'проверьте числа, даты и категорию')
 return errors,warnings


def field_errors(data):
 e={}
 def text(d,k,path,label,limit=500):
  v=d.get(k)
  if not isinstance(v,str) or not v.strip(): e[path]=label+': заполните поле'
  elif len(v)>limit: e[path]=label+': слишком длинное значение'
 def number(d,k,path,label,maximum=1000000000,integer=False,positive=False,optional=False):
  if optional and d.get(k) in (None,''): return
  try:
   v=num(d.get(k))
   if v>maximum or (integer and v!=int(v)) or (positive and v<=0): raise ValueError()
  except (ValueError,TypeError): e[path]=label+': допустимо '+('целое ' if integer else '')+('положительное' if positive else 'неотрицательное')+' число до '+str(maximum)
 text(data,'contact','contact','Контакт',200);text(data,'justification','justification','Обоснование')
 number(data,'period_months','period_months','Срок',12,True,True,True)
 ii=data.get('items')
 if not isinstance(ii,list) or not 1<=len(ii)<=30: e['items']='Добавьте от 1 до 30 позиций';return e
 for n,i in enumerate(ii):
  pre=f'items.{n}.'
  if not isinstance(i,dict): e['items']='Некорректная позиция';continue
  cat=i.get('category');text(i,'name',pre+'name','Наименование',200)
  if len(ii)>1 or not str(data.get('justification') or '').strip(): text(i,'reason',pre+'reason','Обоснование позиции')
  if not isinstance(cat,str) or cat not in CATEGORIES: e[pre+'category']='Выберите категорию';continue
  if cat=='virtualization':
   for k,label,limit in [('vcpu','vCPU',1000000),('ram_gb','RAM',100000000),('hdd_gb','HDD',1000000000)]:
    number(i,k,pre+k,label,limit,k=='vcpu',False,True)
    if i.get(k) not in (None,''):
     try:
      v=num(i[k]);
      if v!=v.quantize(D('.001')): e[pre+k]=label+': до 3 знаков после запятой'
     except (ValueError,ArithmeticError): pass
   try:
    if not any(vector(i)): e[pre+'vcpu']='Укажите хотя бы один положительный объём'
   except ValueError: pass
   dates={}
   for k in ('start_date','end_date'):
    try: dates[k]=date.fromisoformat(i.get(k) or '')
    except (ValueError,TypeError): e[pre+k]='Укажите корректную дату'
   if len(dates)==2 and dates['start_date']>dates['end_date']: e[pre+'end_date']='Окончание раньше начала'
   elif len(dates)==2 and months_from_dates(i) is None: e[pre+'end_date']='Период не более 12 календарных месяцев'
  elif cat=='vipnet': number(i,'reported_cost',pre+'reported_cost','Сумма',positive=True)
  else:
   number(i,'qty',pre+'qty','Количество',1000000,True,cat not in ('waf','neuro'))
   if cat in ('equipment','software'):
    number(i,'quarter',pre+'quarter','Квартал',4,True,True);number(i,'unit_price',pre+'unit_price','Цена',optional=True)
   if cat=='llm': number(i,'tokens_per_employee_day',pre+'tokens_per_employee_day','Токены',integer=True,positive=True);text(i,'expected_effect',pre+'expected_effect','Эффект')
  if cat in ('waf','vipnet'): text(data,'budget_number','budget_number','Номер бюджета',100)
 return e
