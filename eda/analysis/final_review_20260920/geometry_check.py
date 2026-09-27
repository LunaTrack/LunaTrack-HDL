import pcbnew as k, pathlib, json, math, collections
base=pathlib.Path(r'D:\\_esp32\\facial_v2_hdl\\eda\\analysis\\final_review_20260920')
b=k.LoadBoard(r'D:\\_esp32\\facial_v2_hdl\\eda\\analysis\\final_review_20260920\\inputs\\main_pcb.kicad_pcb')
k.ZONE_FILLER(b).Fill(b.Zones())
mm=k.ToMM
tracks=list(b.GetTracks()); vias=[x for x in tracks if isinstance(x,k.PCB_VIA)]
gvs=[x for x in vias if x.GetNetname()=='GND']
zones=[z for z in b.Zones() if z.IsOnLayer(k.In2_Cu) and not z.GetIsRuleArea()]
def xy(p):return [round(mm(p.x),4),round(mm(p.y),4)]
def ground(p):return any(z.GetNetname()=='GND' and z.GetFilledPolysList(k.In2_Cu).Contains(p) for z in zones)
def domains(p):return sorted(set(z.GetNetname() for z in zones if z.GetFilledPolysList(k.In2_Cu).Contains(p)))
stats=collections.defaultdict(lambda:dict(length=0,ground=0,wide_ground=0,gaps=[]))
for t in tracks:
 if isinstance(t,k.PCB_VIA) or t.GetLayer()!=k.In3_Cu:continue
 a,e=t.GetStart(),t.GetEnd(); length=mm(t.GetLength()); n=max(1,math.ceil(length/0.10)); step=length/n
 nx=-(e.y-a.y); ny=e.x-a.x; norm=math.hypot(nx,ny)
 s=stats[t.GetNetname()];s['length']+=length
 for i in range(n):
  p=k.VECTOR2I(round(a.x+(e.x-a.x)*(i+0.5)/n),round(a.y+(e.y-a.y)*(i+0.5)/n))
  ok=ground(p)
  s['ground']+=step*ok
  wide=ok and all(ground(k.VECTOR2I(round(p.x+nx/norm*k.FromMM(off)),round(p.y+ny/norm*k.FromMM(off)))) for off in [-0.3,0.3]) if norm else ok
  s['wide_ground']+=step*wide
  if not ok and (not s['gaps'] or math.dist(xy(p),s['gaps'][-1]['xy'])>0.7):s['gaps'].append({'xy':xy(p),'domains':domains(p)})
summary=[]
for net,s in stats.items():
 for gap in s['gaps']:
  near=min(vias,key=lambda v:math.dist(gap['xy'],xy(v.GetPosition())))
  gap['nearest_via']={'net':near.GetNetname(),'xy':xy(near.GetPosition()),'distance_mm':round(math.dist(gap['xy'],xy(near.GetPosition())),3)}
 summary.append(dict(net=net,length_mm=round(s['length'],3),gnd_pct=round(100*s['ground']/s['length'],1),wide_gnd_pct=round(100*s['wide_ground']/s['length'],1),non_gnd_mm=round(s['length']-s['ground'],3),gap_samples=s['gaps']))
trans=[]
for v in vias:
 if not any(s in v.GetNetname() for s in ['DVP','SPI','/D+','/D-','SWCL','SWDI','UART','SCCB']):continue
 near=min(gvs,key=lambda g:(g.GetPosition()-v.GetPosition()).EuclideanNorm())
 touching=[]
 for z in zones:
  if z.GetNetname()!='GND':continue
  ps=z.GetFilledPolysList(k.In2_Cu)
  for i in range(ps.OutlineCount()):
   # Individual outlines avoid counting nearby vias on another disconnected patch.
   poly=k.SHAPE_POLY_SET();poly.AddOutline(ps.COutline(i))
   for j in range(ps.HoleCount(i)):poly.AddHole(ps.CHole(i,j))
   if poly.Contains(v.GetPosition()):touching.append(sum(poly.Contains(g.GetPosition()) for g in gvs))
 trans.append(dict(net=v.GetNetname(),xy=xy(v.GetPosition()),nearest_gnd_xy=xy(near.GetPosition()),distance_mm=round(mm((near.GetPosition()-v.GetPosition()).EuclideanNorm()),3),layers=sorted(set(t.GetLayerName() for t in tracks if not isinstance(t,k.PCB_VIA) and t.GetNetname()==v.GetNetname() and (t.GetStart()==v.GetPosition() or t.GetEnd()==v.GetPosition()))),gnd_vias_in_underlying_polygons=touching))
powers=[]
powernets=['VBUS','VBUS_RAW','+3V3','+2V8','VDD_AG32']
for t in tracks:
 if isinstance(t,k.PCB_VIA) or t.GetNetname() not in powernets:continue
 l=mm(t.GetLength());w=mm(t.GetWidth())
 # Track-only DC resistance; excludes parallel zones and vias. Actual copper thickness unknown.
 powers.append(dict(net=t.GetNetname(),layer=t.GetLayerName(),start=xy(t.GetStart()),end=xy(t.GetEnd()),length_mm=round(l,3),width_mm=round(w,4),R_mohm_35um=round(0.01724*l/w/0.035,2),R_mohm_15um=round(0.01724*l/w/0.015,2)))
r={'gnd_vias':len(gvs),'coverage':summary,'transitions':trans,'power_segments':sorted(powers,key=lambda x:x['R_mohm_35um'],reverse=True)}
svg=['<svg xmlns="http://www.w3.org/2000/svg" width="1680" height="1050" viewBox="20 110 88 55"><rect x="20" y="110" width="88" height="55" fill="#111827"/>']
def outline(c):return 'M'+' L'.join(f'{mm(c.CPoint(i).x)},{mm(c.CPoint(i).y)}' for i in range(c.PointCount()))+' Z'
for z in zones:
 ps=z.GetFilledPolysList(k.In2_Cu);d=''
 for i in range(ps.OutlineCount()):
  d+=outline(ps.COutline(i))
  for j in range(ps.HoleCount(i)):d+=outline(ps.CHole(i,j))
 svg.append(f'<path d="{d}" fill="'+('#265d48' if z.GetNetname()=='GND' else '#66616a')+'" fill-rule="evenodd"/>')
for t in tracks:
 if isinstance(t,k.PCB_VIA) or t.GetLayer()!=k.In3_Cu:continue
 net=t.GetNetname()
 color='#73dfec' if net.startswith('DVP0.') and 'SCCB' not in net else '#f4c65b' if 'INTER_SPI' in net else '#ff82c1' if net in ['/D+','/D-'] else '#bb9afa' if 'SWCL' in net or 'SWDI' in net else None
 if not color:continue
 a,e=xy(t.GetStart()),xy(t.GetEnd())
 svg.append(f'<path d="M{a[0]},{a[1]} L{e[0]},{e[1]}" fill="none" stroke="{color}" stroke-width="0.16"/>')
for v in gvs:
 p=xy(v.GetPosition());svg.append(f'<circle cx="{p[0]}" cy="{p[1]}" r="0.22" fill="white"/>')
svg.append('<g fill="white" font-family="Arial"><text x="23" y="112" font-size="1.2">Revised In3.Cu signals over In2.Cu copper</text><text x="23" y="114" font-size="0.8">Green: GND | grey: power | white dots: existing GND vias | cyan: DVP0 | yellow: QIO | pink: USB | purple: SWD</text></g></svg>')
(base/'reference_overlay.svg').write_text(''.join(svg),encoding='utf-8')
(base/'geometry.json').write_text(json.dumps(r,indent=2),encoding='utf-8')
print(json.dumps({'gnd_vias':len(gvs),'coverage':[{k:v for k,v in x.items() if k!='gap_samples'} for x in summary],'worst_power_segments':r['power_segments'][:15]},indent=1))
