#!/usr/bin/env python3
import datetime,json,subprocess,sys,statistics

def parse(x):
    return datetime.datetime.fromisoformat(x.replace('Z','+00:00'))

def delta(a,b):
    return (parse(b)-parse(a)).total_seconds()

def fmt(v):
    return None if v is None else round(v,1)

def main():
    run=sys.argv[1]
    data=json.loads(subprocess.check_output([
        'gh','run','view',str(run),'-R','joshuarli/big-pile-of-zig',
        '--json','createdAt,updatedAt,status,conclusion,headSha,jobs'
    ],text=True,stderr=subprocess.DEVNULL))
    created=data['createdAt']
    rows=[]
    for j in data['jobs']:
        if not j['name'].startswith('linux-') or j['name']=='linux-evidence' or j['status']!='completed':
            continue
        steps=j.get('steps') or []
        native=next((s for s in steps if s['name']=='Native Linux qualification'),None)
        lint=next((s for s in steps if s['name']=='Lint'),None)
        row={
            'name':j['name'],
            'queue_s':delta(created,j['startedAt']),
            'job_s':delta(j['startedAt'],j['completedAt']),
            'finish_after_trigger_s':delta(created,j['completedAt']),
            'conclusion':j['conclusion'],
        }
        if native and native.get('startedAt') and native.get('completedAt'):
            row['native_s']=delta(native['startedAt'],native['completedAt'])
            row['pre_native_s']=delta(j['startedAt'],native['startedAt'])
            row['post_native_s']=delta(native['completedAt'],j['completedAt'])
        if lint and lint.get('startedAt') and lint.get('completedAt'):
            row['lint_s']=delta(lint['startedAt'],lint['completedAt'])
        rows.append(row)
    ev=next((j for j in data['jobs'] if j['name']=='linux-evidence'),None)
    if ev and ev['status']=='completed':
        evidence={
            'queue_after_trigger_s':delta(created,ev['startedAt']),
            'job_s':delta(ev['startedAt'],ev['completedAt']),
            'finish_after_trigger_s':delta(created,ev['completedAt']),
            'conclusion':ev['conclusion'],
        }
        wall=delta(created,ev['completedAt'])
    else:
        evidence=None
        wall=delta(created,data['updatedAt'])
    if rows:
        gate=max(rows,key=lambda r:r['finish_after_trigger_s'])
        slowest=max(rows,key=lambda r:r['job_s'])
        queues=[r['queue_s'] for r in rows]
    else:
        gate=slowest=None; queues=[]
    total=sum(delta(j['startedAt'],j['completedAt']) for j in data['jobs'] if j['status']=='completed')
    out={
        'run':int(run),'headSha':data['headSha'],'createdAt':created,'status':data['status'],'conclusion':data['conclusion'],
        'wall_to_evidence_or_update_s':fmt(wall),
        'last_shard':gate,'slowest_shard_job':slowest,
        'queue_s':{'min':fmt(min(queues)) if queues else None,'median':fmt(statistics.median(queues)) if queues else None,'max':fmt(max(queues)) if queues else None},
        'evidence':evidence,
        'linux_and_evidence_job_minutes':round(total/60,2),
        'shards':sorted(rows,key=lambda r:r['finish_after_trigger_s'],reverse=True),
    }
    print(json.dumps(out,indent=2))
main()
