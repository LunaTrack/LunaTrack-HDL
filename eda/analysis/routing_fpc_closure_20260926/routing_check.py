"""Read-only native geometry review. Fill in memory; never save a board."""
import pathlib, json, math, collections, xml.etree.ElementTree as ET
import pcbnew as k
ROOT=pathlib.Path(__file__).parent
mm=k.ToMM
def xy(p): return [round(mm(p.x),5),round(mm(p.y),5)]
def sig(t):
 if isinstance(t,k.PCB_VIA):return ('via',t.GetNetname(),tuple(xy(t.GetPosition())),mm(t.GetWidth(k.F_Cu)),mm(t.GetDrillValue()),t.TopLayer(),t.BottomLayer())
 return ('track',t.GetNetname(),t.GetLayerName(),mm(t.GetWidth()),tuple(sorted([tuple(xy(t.GetStart())),tuple(xy(t.GetEnd()))])))
def summary(b):
 out=collections.defaultdict(lambda:dict(length_mm=0.,vias=0,layers=collections.defaultdict(float),widths=set()))
 for t in b.GetTracks():
  r=out[t.GetNetname()]
  if isinstance(t,k.PCB_VIA):r['vias']+=1
  else:r['length_mm']+=mm(t.GetLength());r['layers'][t.GetLayerName()]+=mm(t.GetLength());r['widths'].add(mm(t.GetWidth()))
 return {n:dict(length_mm=round(r['length_mm'],3),vias=r['vias'],layers={l:round(v,3) for l,v in r['layers'].items()},widths=sorted(r['widths'])) for n,r in out.items()}
def native_check(name,stem,refs):
 path=ROOT/name;b=k.LoadBoard(str(path/'inputs'/f'{stem}.kicad_pcb'))
 saved_fill={str(z.m_Uuid):{b.GetLayerName(l):str(z.GetFilledPolysList(l).Format()) if hasattr(z.GetFilledPolysList(l),'Format') else z.GetFilledPolysList(l).TotalVertices() for l in refs.values() if z.IsOnLayer(l)} for z in b.Zones() if not z.GetIsRuleArea()}
 k.ZONE_FILLER(b).Fill(b.Zones())
 tracks=list(b.GetTracks());vias=[t for t in tracks if isinstance(t,k.PCB_VIA)];gvs=[v for v in vias if v.GetNetname()=='GND']
 zones={ly:[z.GetFilledPolysList(ly) for z in b.Zones() if not z.GetIsRuleArea() and z.IsOnLayer(ly) and z.GetNetname()=='GND'] for ly in refs.values()}
 def gnd(p,ly):return any(poly.Contains(p) for poly in zones[ly])
 stats=collections.defaultdict(lambda:dict(length_mm=0.,gnd_mm=0.,corridor_mm=0.,max_segment_gap_mm=0.,gaps=[]))
 segments=[]
 def critical(n):return name=='fpc' and n not in ['GND','+2V8','/LED_VDD','/LED_VSS','/RST','/PWDN'] and not n.startswith('unconnected') or name=='main' and (any(x in n for x in ['DVP','INTER_SPI','SWCLK','SWDIO','XCLK','OSC_IN','OSC_OUT']) or n in ['/D+','/D-'])
 for t in tracks:
  if isinstance(t,k.PCB_VIA) or not critical(t.GetNetname()) or t.GetLayer() not in refs:continue
  ly=t.GetLayer();ref=refs[ly];a,e=t.GetStart(),t.GetEnd();dx=e.x-a.x;dy=e.y-a.y;norm=math.hypot(dx,dy);length=mm(t.GetLength());N=max(1,math.ceil(length/.05));step=length/N
  s=stats[(t.GetNetname(),b.GetLayerName(ly),b.GetLayerName(ref))];s['length_mm']+=length;run=0.;missing=[]
  for i in range(N):
   p=k.VECTOR2I(round(a.x+dx*(i+.5)/N),round(a.y+dy*(i+.5)/N));ok=gnd(p,ref)
   s['gnd_mm']+=step*ok
   wide=ok and (not norm or all(gnd(k.VECTOR2I(round(p.x-dy/norm*k.FromMM(o)),round(p.y+dx/norm*k.FromMM(o))),ref) for o in [-.3,.3]))
   s['corridor_mm']+=step*wide;run=0 if ok else run+step;s['max_segment_gap_mm']=max(s['max_segment_gap_mm'],run)
   if not ok:missing.append(xy(p))
   if not ok and (not s['gaps'] or math.dist(xy(p),s['gaps'][-1])>.5):s['gaps'].append(xy(p))
  if missing:segments.append(dict(net=t.GetNetname(),layer=b.GetLayerName(ly),reference=b.GetLayerName(ref),start=xy(a),end=xy(e),length_mm=length,missing_mm=round(len(missing)*step,4),samples=missing))
 coverage=[]
 for (net,ly,ref),s in sorted(stats.items()):
  s.update(net=net,layer=ly,reference=ref,gnd_pct=round(100*s['gnd_mm']/s['length_mm'],2),corridor_pct=round(100*s['corridor_mm']/s['length_mm'],2))
  for key in ['length_mm','gnd_mm','corridor_mm','max_segment_gap_mm']:s[key]=round(s[key],4)
  coverage.append(s)
 transitions=[]
 for v in vias:
  if not critical(v.GetNetname()):continue
  touching=[t.GetLayer() for t in tracks if not isinstance(t,k.PCB_VIA) and t.GetNetname()==v.GetNetname() and (t.GetStart()==v.GetPosition() or t.GetEnd()==v.GetPosition())]
  rs=sorted({refs[l] for l in touching if l in refs})
  near=min(gvs,key=lambda g:math.dist(xy(v.GetPosition()),xy(g.GetPosition())),default=None)
  transitions.append(dict(net=v.GetNetname(),xy=xy(v.GetPosition()),layers=sorted({b.GetLayerName(l) for l in touching}),references=[b.GetLayerName(l) for l in rs],gnd_distance_mm=round(math.dist(xy(v.GetPosition()),xy(near.GetPosition())),4) if near else None,gnd_xy=xy(near.GetPosition()) if near else None))
 nl=ET.parse(path/'netlist.xml')
 offboard={c.attrib['ref'] for c in nl.findall('.//components/comp') if c.find("property[@name='exclude_from_board']") is not None}
 expected={(n.attrib['ref'],n.attrib['pin']):net.attrib['name'] for net in nl.findall('.//nets/net') for n in net.findall('node') if n.attrib['ref'] not in offboard}
 fps={f.GetReference():f for f in b.GetFootprints()};mismatches=[];checked=0;missing=[];connectors={};pads={}
 for ref,f in fps.items():
  pads[ref]={}
  for pd in f.Pads():
   pads[ref][pd.GetNumber()]=dict(net=pd.GetNetname().replace('{slash}','/'),xy=xy(pd.GetPosition()),layers=[b.GetLayerName(l) for l in refs if pd.IsOnLayer(l)])
   key=ref,pd.GetNumber()
   if key in expected:
    checked+=1
    if pd.GetNetname().replace('{slash}','/')!=expected[key]:mismatches.append([ref,pd.GetNumber(),expected[key],pd.GetNetname()])
  if 'FPC' in str(f.GetFPID()) or ref.startswith('FPC'):connectors[ref]=dict(value=f.GetValue(),footprint=str(f.GetFPID()),xy=xy(f.GetPosition()),orientation=f.GetOrientationDegrees(),layer=f.GetLayerName(),pads=pads[ref])
 for key in expected:
  if key[0] not in pads or key[1] not in pads[key[0]]:missing.append([*key,expected[key]])
 vip=[]
 for f in fps.values():
  if f.GetReference().startswith('TP'):continue
  for pd in f.Pads():
   if pd.GetAttribute()!=k.PAD_ATTRIB_SMD:continue
   for v in vias:
    if v.GetNetname()==pd.GetNetname() and pd.HitTest(v.GetPosition()):vip.append(dict(ref=f.GetReference(),pad=pd.GetNumber(),xy=xy(v.GetPosition()),drill_mm=mm(v.GetDrillValue())))
 result=dict(coverage=coverage,uncovered_segments=segments,transitions=transitions,net_lengths=summary(b),connectors=connectors,pads=pads,pad_consistency=dict(checked=checked,mismatches=mismatches,missing=missing),gnd_vias=len(gvs),vias=len(vias),via_in_smd=vip,zones=[dict(net=z.GetNetname(),layers=[b.GetLayerName(l) for l in refs.values() if z.IsOnLayer(l)],area=sum(z.GetFilledPolysList(l).Area()/(k.FromMM(1)**2) for l in refs.values() if z.IsOnLayer(l))) for z in b.Zones() if not z.GetIsRuleArea()])
 if name=='main':
  old=k.LoadBoard(str(ROOT.parent/'final_review_20260920/inputs/main_pcb.kicad_pcb'));oldsummary=summary(old);oc=collections.Counter(sig(t) for t in old.GetTracks());nc=collections.Counter(sig(t) for t in tracks)
  result['delta']=dict(removed=dict(collections.Counter(x[1] for x,c in (oc-nc).items() for _ in range(c))),added=dict(collections.Counter(x[1] for x,c in (nc-oc).items() for _ in range(c))),lengths={n:dict(before=oldsummary.get(n),after=result['net_lengths'].get(n)) for n in sorted(set(x[1] for x in (oc-nc))|set(x[1] for x in (nc-oc)))})
  oldpads={f.GetReference():{p.GetNumber():p.GetNetname().replace('{slash}','/') for p in f.Pads()} for f in old.GetFootprints()}
  result['delta']['pad_net_changes']=[dict(ref=r,pad=n,before=oldpads.get(r,{}).get(n),after=p['net']) for r,ps in pads.items() for n,p in ps.items() if oldpads.get(r,{}).get(n)!=p['net']]
 def outline(c):return 'M'+' L'.join(f'{mm(c.CPoint(i).x)},{mm(c.CPoint(i).y)}' for i in range(c.PointCount()))+' Z'
 bb=b.GetBoardEdgesBoundingBox();x,y=mm(bb.GetX())-1,mm(bb.GetY())-1;w,h=mm(bb.GetWidth())+2,mm(bb.GetHeight())+2
 for ly,ref in refs.items():
  svg=[f'<svg xmlns="http://www.w3.org/2000/svg" width="1800" height="{round(1800*h/w)}" viewBox="{x} {y} {w} {h}"><rect x="{x}" y="{y}" width="{w}" height="{h}" fill="#101827"/>']
  for z in b.Zones():
   if z.GetIsRuleArea() or not z.IsOnLayer(ref):continue
   ps=z.GetFilledPolysList(ref);d=''
   for i in range(ps.OutlineCount()):
    d+=outline(ps.COutline(i))
    for j in range(ps.HoleCount(i)):d+=outline(ps.CHole(i,j))
   svg.append(f'<path d="{d}" fill="'+('#245440' if z.GetNetname()=='GND' else '#5b4355')+'" fill-rule="evenodd"/>')
  for t in tracks:
   if isinstance(t,k.PCB_VIA) or t.GetLayer()!=ly:continue
   n=t.GetNetname();col= '#9aabb7' if not critical(n) else '#ffcd61' if 'PCLK' in n or 'XCLK' in n or 'SCK' in n else '#7ce7ee' if 'DVP2' in n or name=='fpc' else '#bc94ee'
   a,e=xy(t.GetStart()),xy(t.GetEnd());svg.append(f'<path d="M{a[0]},{a[1]} L{e[0]},{e[1]}" stroke="{col}" stroke-width="{mm(t.GetWidth())}" fill="none"/>')
  for r,ps in pads.items():
   for n,p in ps.items():
    if b.GetLayerName(ly) not in p['layers']:continue
    px,py=p['xy'];svg.append(f'<circle cx="{px}" cy="{py}" r="0.18" fill="#a1aebb"/>')
  for v in vias:
   px,py=xy(v.GetPosition());svg.append(f'<circle cx="{px}" cy="{py}" r="0.16" fill="'+('#ffffff' if v.GetNetname()=='GND' else '#e486ce')+'"/>')
  for s in segments:
   if s['layer']!=b.GetLayerName(ly):continue
   for px,py in s['samples'][::4]:svg.append(f'<circle cx="{px}" cy="{py}" r="0.10" fill="#ff514d"/>')
  for r,f in connectors.items():
   px,py=f['xy'];svg.append(f'<text x="{px}" y="{py}" fill="white" font-family="Arial" font-size="0.65">{r}</text>')
  svg.append(f'<text x="{x+1}" y="{y+1}" fill="white" font-family="Arial" font-size="0.65">{name} {b.GetLayerName(ly)} over {b.GetLayerName(ref)} | green GND | red no center reference</text></svg>')
  (path/f'reference_{b.GetLayerName(ly).replace(".","_")}.svg').write_text(''.join(svg),encoding='utf-8')
 (path/'routing_geometry.json').write_text(json.dumps(result,indent=2),encoding='utf-8')
 print(name,json.dumps(dict(gnd_vias=len(gvs),pad_consistency=result['pad_consistency'],via_in_smd=len(vip),delta=result.get('delta',{}).get('added',{}),connectors={r:dict(value=f['value'],layer=f['layer'],orientation=f['orientation']) for r,f in connectors.items()})))
native_check('main','main_pcb',{k.F_Cu:k.In1_Cu,k.In3_Cu:k.In2_Cu,k.B_Cu:k.In4_Cu})
native_check('fpc','fpc_recv_pcb',{k.F_Cu:k.In1_Cu,k.B_Cu:k.In2_Cu})
