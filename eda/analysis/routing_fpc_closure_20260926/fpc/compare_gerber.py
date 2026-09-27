"""Compare KiCad Gerber geometry independent of plotting order/aperture IDs.
Not a generic Gerber validator. Explicitly records unsupported modal features.
"""
import pathlib, re, collections, json
p=pathlib.Path(__file__).parent; orig=p.parents[2]/'fpc_recv_pcb/gbr'
def parse(path):
 aps={};ap=None;x=y=0;pol='D';mode='G01';reg=None;out=[];unknown=[]
 for line in path.read_text().splitlines():
  line=line.strip()
  m=re.match(r'%ADD(\d+)([^*]+)\*%',line)
  if m:aps[m[1]]=m[2];continue
  if line in ['%LPD*%','%LPC*%']:pol=line[3];continue
  if line.startswith(('%LM','%LR','%LS','%SR')):unknown.append(line)
  if line.startswith('%') or line.startswith('G04') or not line:continue
  if line=='G36*':reg=[];continue
  if line=='G37*':out.append(('region',pol,tuple(reg)));reg=None;continue
  if line in ['G01*','G02*','G03*']:mode=line[:3];continue
  if line in ['G75*','M02*']:continue
  m=re.fullmatch(r'D(\d+)\*',line)
  if m:ap=aps[m[1]];continue
  m=re.fullmatch(r'(?:X(-?\d+))?(?:Y(-?\d+))?(?:I(-?\d+))?(?:J(-?\d+))?D0([123])\*',line)
  if m:
   nx=int(m[1]) if m[1] is not None else x;ny=int(m[2]) if m[2] is not None else y;cmd=m[5]
   if reg is not None:reg.append((mode,nx,ny,m[3],m[4],cmd))
   elif cmd=='3':out.append(('flash',pol,ap,nx,ny))
   elif cmd=='1':
    pts=tuple(sorted(((x,y),(nx,ny)))) if mode=='G01' else ((x,y),(nx,ny))
    out.append(('draw',pol,ap,mode,pts,m[3],m[4]))
   x,y=nx,ny;continue
  # aperture macro definition body unchanged between exports; handled by names
  if line.startswith(('0 ','1,','4,','5,','20,','21,','$')):continue
  unknown.append(line)
 return collections.Counter(out),unknown
results=[]
for f in (p/'gerbers_current').glob('*'):
 if f.suffix in ['.gbrjob','.drl'] or not (orig/f.name).exists():continue
 a,ua=parse(orig/f.name);b,ub=parse(f)
 macros=lambda q:dict(re.findall(r'%AM([^*]+)\*([\s\S]*?)%',q.read_text()))
 results.append({'file':f.name,'matches':a==b,'aperture_macros_match':macros(orig/f.name)==macros(f),'old_objects':sum(a.values()),'new_objects':sum(b.values()),'removed':list((a-b).elements())[:20],'added':list((b-a).elements())[:20],'removed_count':sum((a-b).values()),'added_count':sum((b-a).values()),'unsupported_old':sorted(set(ua)),'unsupported_new':sorted(set(ub))})
(p/'gerber_semantic_comparison.json').write_text(json.dumps(results,indent=2))
for r in results: print(r['file'],r['matches'],'removed',r['removed_count'],'added',r['added_count'],'unknown',len(r['unsupported_old']),len(r['unsupported_new']))
