"""Read-only decision metrics, scoped through existing BI reports."""
from collections import defaultdict
from decimal import Decimal as D
from .reporting import report
from .db import rows,one
from .calculation import CATEGORIES

def num(x): return D(str(x)) if x is not None else None
def sum_known(data,key):
    vals=[num(x.get(key)) for x in data if x.get(key) is not None]
    return sum(vals,D(0)) if vals else None

def ratio(a,b): return round(a*100/b,2) if a is not None and b is not None and b>0 else None

def budget_metrics(data,group):
    grouped=defaultdict(list)
    for x in data: grouped[x['department'] if group=='department' else CATEGORIES[x['category']]].append(x)
    def calc(items):
        active=[x for x in items if x.get('status') not in ('S01','S08')]
        approved=[x for x in active if x.get('approved_cost') is not None]
        paired=[x for x in approved if x.get('actual_cost') is not None]
        p=sum_known(paired,'approved_cost'); f=sum_known(paired,'actual_cost')
        complete=bool(approved) and len(approved)==len(paired)
        plan=sum_known(approved,'approved_cost'); actual=sum_known(approved,'actual_cost')
        estimate=sum_known(active,'estimated_annual_cost'); confirmed=sum_known(active,'confirmed_cost')
        return dict(estimate=estimate,confirmed=confirmed,plan=plan,actual=actual,remaining=plan-actual if complete else None,variance=actual-plan if complete else None,utilization=ratio(actual,plan) if complete else None,unknown_prices=sum(x.get('estimated_annual_cost') is None for x in active),approved_count=len(approved),with_fact=len(paired),unpaired_actual=sum_known([x for x in active if x.get('approved_cost') is None],'actual_cost'),paired_plan=p,paired_actual=f)
    return dict(totals=calc(data),groups=[dict(label=k,**calc(v)) for k,v in sorted(grouped.items())])

def dashboards(c,u,kind,department_id=None,category=None,source='app',year=None,group='department',resource='vcpu'):
    if kind=='budget':
        a=report(c,'budget',u,department_id,category,source,year=year)
        return budget_metrics(a['rows'],group)
    if kind=='execution':
        a=report(c,'requests',u,department_id,category,'app',year=year)
        requests={x['number']:x for x in a['rows'] if x['status'] in ('S09','S10','S11','S12')}
        grouped=defaultdict(list)
        for p in a['plan_fact']:
            if p['number'] not in requests:continue
            # Even within one category, different positions and units are not additive by default.
            label=(requests[p['number']]['department'] if group=='department' else p['name'])+' · '+p['unit']
            # Include item name in department grouping to avoid mixing licenses and hardware.
            if group=='department':label+=' · '+p['name']
            grouped[label].append(p)
        groups=[]
        for label,items in sorted(grouped.items()):
            plan=sum_known(items,'approved');actual=sum_known(items,'fulfilled')
            groups.append(dict(label=label,plan=plan,actual=actual,remaining=plan-actual,percent=ratio(actual,plan)))
        return dict(groups=groups,approved=len(requests),closed=sum(x['status']=='S12' for x in requests.values()),full=sum(x['status'] in ('S11','S12') for x in requests.values()),routes=a)
    if kind=='resources':
        if resource not in ('vcpu','ram_gb','hdd_gb'):raise ValueError('Неизвестный ресурс')
        k={'vcpu':'vcpu','ram_gb':'ram','hdd_gb':'hdd'}[resource]
        a=report(c,'needs',u,department_id,'virtualization',source,year=year,metric=resource)
        deps={x['id']:x['name'] for x in rows(c,'SELECT d.* FROM departments d JOIN bi_department_scope s ON s.department_id=d.id WHERE s.user_id=:u',u=u['id'])}
        if department_id=='__none__':deps={}
        elif department_id:deps={i:n for i,n in deps.items() if i in {int(v) for v in department_id.split(',')}}
        balances=rows(c,'SELECT * FROM v_bi_department_balance')
        pools={x['id']:x for x in rows(c,'SELECT * FROM v_bi_pool_balance')}
        funds={x['pool_id']:x for x in rows(c,'SELECT * FROM v_bi_fund_balance')}
        demand=defaultdict(lambda:D(0)); unknown=0
        for x in a['rows']:
            if source=='app' and x.get('status') not in ('S02','S03','S04','S05','S06','S07'):continue
            if source=='excel' and x.get('status') in ('S08','S09','S10','S11','S12'):continue
            if source=='app' or x.get('request_id'):
                r=one(c,'SELECT need_type FROM requests WHERE id=:i',i=x['request_id'])
                if r and r['need_type']!='new':unknown+=1;continue
            pool=None
            if x.get('item_id'):pool=one(c,'SELECT pool_id FROM request_items WHERE id=:i',i=x['item_id'])
            elif x.get('request_id'):
                linked=rows(c,"SELECT pool_id,vcpu,ram_gb,hdd_gb FROM request_items WHERE request_id=:i AND category='virtualization'",i=x['request_id'])
                if len(linked)!=1 or linked[0][resource] is None:unknown+=1;continue
                pool=linked[0];x=dict(x,**{resource:pool[resource]})
            ids=[b['pool_id'] for b in balances if b['department_id']==x['department_id']]
            pid=pool['pool_id'] if pool else ids[0] if len(ids)==1 else None
            if pid is None or pid not in ids:unknown+=1;continue
            demand[(x['department_id'],pid)]+=num(x[resource])
        groups=[];by_pool=defaultdict(list)
        for b in balances:
            d,p=b['department_id'],b['pool_id']
            if d not in deps:continue
            need=demand[(d,p)];free=max(D(0),num(b[k+'_free']));gap=max(D(0),need-free)
            row=dict(label=deps[d]+' / '+pools[p]['name'] if len(pools)>1 else deps[d],need=need,free=free,deficit=gap,own=min(need,free))
            groups.append(row);by_pool[p].append(row)
        pool_rows=[]
        for p,items in by_pool.items():
            gap=sum(x['deficit'] for x in items);own=sum(x['own'] for x in items);need=sum(x['need'] for x in items)
            physical=max(D(0),num(pools[p][k+'_free']));fund=max(D(0),num(funds[p][k+'_free'])) if p in funds else None
            coverage=min(gap,fund,max(D(0),physical-own)) if fund is not None else None
            uncovered=max(D(0),need-min(own,physical)-coverage) if coverage is not None else None
            pool_rows.append(dict(label=pools[p]['name'],need=need,physical=physical,fund=fund,deficit=gap,coverage=coverage,uncovered=uncovered))
        return dict(groups=groups,pools=pool_rows,unknown=unknown)
    if kind=='quality':
        # Global issue journal is only accessible to BI with full department scope.
        restricted=one(c,'SELECT COUNT(*) n FROM departments WHERE id NOT IN (SELECT department_id FROM bi_department_scope WHERE user_id=:u)',u=u['id'])['n']
        if restricted:return dict(restricted=True,groups=[],issues=[])
        issues=rows(c,'SELECT * FROM data_quality_issues ORDER BY id');groups=[]
        for x in issues:
            if x['source_ref'] not in ('WAF: количество','WAF: тариф','Нейрошлюз: количество','Нейрошлюз: тариф'):continue
            try:a,b=num(x['original_value']),num(x['working_value'])
            except Exception:continue
            if a is None or b is None:continue
            groups.append(dict(label=x['source_ref'],original=a,working=b,difference=a-b,percent=ratio(a-b,b),resolution=x['resolution'],batch_id=x['batch_id']))
        return dict(groups=groups,issues=issues,open=sum(x['resolution'] not in ('corrected','verified') for x in issues),resolved=sum(x['resolution'] in ('corrected','verified') for x in issues))
    raise ValueError('Неизвестная панель')
