import json,subprocess,time,statistics,pathlib
root=pathlib.Path('.lab')
for op,n in [('swap',100),('switch',30),('lifecycle',20),('split',20)]:
 for _ in range(50):
  if (root/'status').read_text().startswith('idle') and not (root/'commands.json').exists() and not (root/'rebuilt').exists():break
  time.sleep(.2)
 else: raise RuntimeError('watcher unavailable')
 job=subprocess.check_output(['sh','lab.sh',op,str(n)],text=True).strip()
 print(op,job,flush=True)
 path=root/(job+'.json')
 for _ in range(500):
  if path.is_file():break
  time.sleep(.2)
 r=json.load(path.open()); steps=r['steps']
 assert r['job']['id']==job and not r.get('error') and r['restored'] and len(steps)==n,(r.get('error'),r['restored'],len(steps))
 durations=sorted(s['durationMS'] for s in steps)
 maxarea=max(max(s['coverage'].values()) for s in steps if 'coverage' in s)
 print('PASS',n,'median',round(statistics.median(durations),1),'p95',round(durations[int(.95*n)-1],1),'max',round(max(durations),1),'maxAreaError',maxarea,'intermediate',sum(s['intermediateSamples'] for s in steps),flush=True)
 assert maxarea==0
 time.sleep(.6)
