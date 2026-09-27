"""Native sampled reference-plane coverage with correct KiCad 10 layer IDs.
In-memory zone fill only; never saves the board.
"""
import pathlib, json, collections, math
import pcbnew as k
p=pathlib.Path(__file__).parent;b=k.LoadBoard(str(p/'inputs/main_pcb.kicad_pcb'))
k.ZONE_FILLER(b).Fill(b.Zones())
refs={k.F_Cu:k.In1_Cu,k.B_Cu:k.In4_Cu,k.In3_Cu:k.In2_Cu}
zones={ly:[z.GetFilledPolysList(ly) for z in b.Zones() if not z.GetIsRuleArea() and z.IsOnLayer(ly) and z.GetNetname()=='GND'] for ly in refs.values()}
mm=k.ToMM;data=collections.defaultdict(lambda:dict(length_mm=0.,gnd_mm=0.,wide_mm=0.,max_segment_gap_mm=0.,gaps=[]))
critical=lambda net:any(v in net for v in ['DVP','INTER_SPI','SWCLK','SWDIO','XCLK','OSC_IN','OSC_OUT']) or net in ['/D+','/D-'] or 'USB' in net
for t in b.GetTracks():
 if isinstance(t,k.PCB_VIA) or not critical(t.GetNetname()):continue
 ly=t.GetLayer()
 if ly not in refs:continue
 a=t.GetStart();e=t.GetEnd();dx=e.x-a.x;dy=e.y-a.y;norm=math.hypot(dx,dy);length=mm(t.GetLength());n=max(1,math.ceil(length/.05));step=length/n
 s=data[(t.GetNetname(),b.GetLayerName(ly),b.GetLayerName(refs[ly]))];s['length_mm']+=length;run=0.
 ground=lambda v:any(poly.Contains(v) for poly in zones[refs[ly]])
 for i in range(n):
  point=k.VECTOR2I(round(a.x+dx*(i+.5)/n),round(a.y+dy*(i+.5)/n));ok=ground(point)
  s['gnd_mm']+=step*ok
  wide=ok and all(ground(k.VECTOR2I(round(point.x-dy/norm*k.FromMM(o)),round(point.y+dx/norm*k.FromMM(o)))) for o in [-.3,.3]) if norm else ok
  s['wide_mm']+=step*wide
  run=0 if ok else run+step;s['max_segment_gap_mm']=max(s['max_segment_gap_mm'],run)
  if not ok and (not s['gaps'] or math.dist([mm(point.x),mm(point.y)],s['gaps'][-1])>.5):s['gaps'].append([round(mm(point.x),3),round(mm(point.y),3)])
out=[]
for (net,layer,ref),s in sorted(data.items()):
 s.update(net=net,layer=layer,reference=ref,gnd_pct=round(100*s['gnd_mm']/s['length_mm'],1) if s['length_mm'] else 0,wide_pct=round(100*s['wide_mm']/s['length_mm'],1) if s['length_mm'] else 0)
 for key in ['length_mm','gnd_mm','wide_mm','max_segment_gap_mm']:s[key]=round(s[key],3)
 out.append(s)
(p/'layer_reference_check.json').write_text(json.dumps(out,indent=2))
for prefix in ['DVP0.','DVP1.','DVP2.','INTER_SPI.','/D','/SW','XCLK','OSC']:
 rows=[s for s in out if s['net'].startswith(prefix) and 'SCCB' not in s['net']]
 print(prefix, json.dumps([{key:v for key,v in s.items() if key not in ['gaps','gnd_mm','wide_mm']} for s in rows]))
