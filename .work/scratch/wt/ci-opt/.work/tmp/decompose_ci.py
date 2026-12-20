import datetime,json,subprocess,sys
from pathlib import Path

def parse(x):
    return datetime.datetime.fromisoformat(x.replace('Z','+00:00'))

def sec(a,b):
    return (parse(b)-parse(a)).total_seconds()

def api(path):
    return json.loads(subprocess.check_output(['gh','api',path],text=True))

def decompose(run, critical_name, evidence=False):
    data=json.loads(subprocess.check_output(['gh','run','view',str(run),'-R','joshuarli/big-pile-of-zig','--json','createdAt,jobs'],text=True,stderr=subprocess.DEVNULL))
    jobs=data['jobs']
    critical=next(j for j in jobs if j['name']==critical_name)
    steps=critical['steps']
    native=next((s for s in steps if s['name']=='Native Linux qualification'),None)
    if native:
        setup=sec(critical['startedAt'],native['startedAt'])
        execution=sec(native['startedAt'],native['completedAt'])
        after=sec(native['completedAt'],critical['completedAt'])
    else:
        setup=execution=after=None
    queue=sec(data['createdAt'],critical['startedAt'])
    critical_end=critical['completedAt']
    if evidence:
        ev=next(j for j in jobs if j['name']=='linux-evidence')
        downstream=sec(critical_end,ev['completedAt'])
        final=ev['completedAt']
        evsetup=sec(ev['startedAt'],ev['completedAt'])
    else:
        downstream=after
        final=critical_end
        evsetup=None
    wall=sec(data['createdAt'],final)
    total=sum(sec(j['startedAt'],j['completedAt']) for j in jobs if j['status']=='completed')
    print(json.dumps({
        'run':run,'created':data['createdAt'],'critical_job':critical_name,
        'queue_to_critical_start_s':queue,'critical_setup_s':setup,'critical_native_execution_s':execution,
        'critical_post_native_s':after,'downstream_to_final_gate_s':downstream,'evidence_job_duration_s':evsetup,
        'wall_s':wall,'linux_and_evidence_job_minutes':total/60,'final':final,
    },indent=2))

decompose(int(sys.argv[1]),sys.argv[2],len(sys.argv)>3)
