"""A separate serial run isolates the effect of contention from simultaneous requests."""
import contest
from shared import *
if __name__=='__main__':
 spec=json.loads(Path('selection.json').read_text())
 for mode in spec:spec[mode]={s:names for s,names in spec[mode].items() if int(s) in [16,64]}
 contest.CPUS=contest.CPUS[:1]
 contest.bench('solo',spec,list(range(30,330,20)),3)
