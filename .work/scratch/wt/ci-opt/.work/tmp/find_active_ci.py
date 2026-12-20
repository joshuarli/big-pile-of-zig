import json,subprocess,concurrent.futures,datetime,sys
repos=json.loads(subprocess.check_output(['gh','repo','list','joshuarli','--limit','500','--json','nameWithOwner'],text=True))
print('repos',len(repos),file=sys.stderr)

def probe(r):
    name=r['nameWithOwner']
    try:
      out=subprocess.check_output(['gh','run','list','-R',name,'--created','2026-12-18','--json','databaseId,workflowName,createdAt,updatedAt,status,conclusion','-L','20'],text=True,stderr=subprocess.DEVNULL)
      return name,json.loads(out)
    except Exception:
      return name,[]
rows=[]
with concurrent.futures.ThreadPoolExecutor(max_workers=12) as ex:
    for name,runs in ex.map(probe,repos):
      for x in runs:
        rows.append((name,x))
print(json.dumps(rows,indent=2))
