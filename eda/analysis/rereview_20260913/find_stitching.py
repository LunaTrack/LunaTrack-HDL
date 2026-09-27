"""Try a small number of return vias in a disposable copy, never the design source."""
import pcbnew as k, pathlib, math, json, shutil
base=pathlib.Path(__file__).parent; src=base/'inputs'; out=base/'stitching_trial';out.mkdir(exist_ok=True)
b=k.LoadBoard(str(src/'main_pcb.kicad_pcb'));k.ZONE_FILLER(b).Fill(b.Zones())
items=list(b.GetTracks())+[p for f in b.GetFootprints() for p in f.Pads()]
shapes=[i.GetEffectiveShape(i.GetLayer()) for i in items if i.GetNetname()!='GND']
holes=[i.GetPosition() for i in b.GetTracks() if isinstance(i,k.PCB_VIA)]
zones=[z for z in b.Zones() if z.GetNetname()=='GND' and z.IsOnLayer(k.In2_Cu)]
targets=[('QIO SCK resistor-side transition',79.3777,154.0764),('USB module-side transition',65.8,155.023),('USB connector-side transition',35.052,154.432),('PCLK0 AG32-side transition',52.9336,143.4),('PCLK0 camera-side transition',29.0,136.4)]
results=[]
for name,x,y in targets:
 candidates=sorted([(dx*.25,dy*.25) for dx in range(-12,13) for dy in range(-12,13) if .65<=math.hypot(dx*.25,dy*.25)<=3],key=lambda a:math.hypot(*a))
 selected=None
 for dx,dy in candidates:
  p=k.VECTOR2I(k.FromMM(x+dx),k.FromMM(y+dy))
  if not any(z.GetFilledPolysList(k.In2_Cu).Contains(p) for z in zones):continue
  if any((p-h).EuclideanNorm()<k.FromMM(.85) for h in holes):continue
  shape=k.SHAPE_CIRCLE(p,k.FromMM(.225))
  if any(s.Collide(shape,k.FromMM(.28)) for s in shapes):continue
  via=k.PCB_VIA(b);via.SetPosition(p);via.SetWidth(k.FromMM(.45));via.SetDrill(k.FromMM(.3));via.SetViaType(next(t for t in b.GetTracks() if isinstance(t,k.PCB_VIA)).GetViaType());via.SetLayerPair(k.F_Cu,k.B_Cu);via.SetNetCode(next(t for t in b.GetTracks() if t.GetNetname()=='GND').GetNetCode());b.Add(via);holes.append(p)
  selected={'xy':[round(x+dx,4),round(y+dy,4)],'distance_mm':round(math.hypot(dx,dy),3)};break
 results.append({'target':name,'original_xy':[x,y],'candidate':selected})
k.ZONE_FILLER(b).Fill(b.Zones());k.SaveBoard(str(out/'main_pcb.kicad_pcb'),b)
for ext in ['kicad_sch','kicad_pro','kicad_dru']:shutil.copyfile(src/f'main_pcb.{ext}',out/f'main_pcb.{ext}')
(base/'stitching_candidates.json').write_text(json.dumps(results,indent=2),encoding='utf-8');print(json.dumps(results,indent=2))
