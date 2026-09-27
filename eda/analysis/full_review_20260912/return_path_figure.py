import pcbnew as k, pathlib, html
b=k.LoadBoard('eda/main_pcb.kicad_pcb'); out=pathlib.Path(__file__).parent
colors={'GND':'#314251','VBUS_RAW':'#78695d','VBUS':'#7c5d58','+3V3':'#516f56','+2V8':'#66547b','VDD_AG32':'#4c647c','/LED_E0_VDD':'#77634a','/LED_E1_VDD':'#77634a'}
s=['<svg xmlns="http://www.w3.org/2000/svg" width="1600" height="1100" viewBox="20 109 87 60"><rect x="20" y="109" width="87" height="60" fill="#101820"/><g font-family="Arial" fill="white"><text x="23" y="112" font-size="1.6">Actual L4 signal routes over L3 power copper</text><text x="23" y="114" font-size="0.85">Saved KiCad geometry · 0.10 mm between these layers · top view</text></g>']
def path(c):
 pts=[c.CPoint(i) for i in range(c.PointCount())]
 return 'M'+' L'.join(f'{k.ToMM(p.x):.4f},{k.ToMM(p.y):.4f}' for p in pts)+' Z'
for z in b.Zones():
 if not z.IsOnLayer(k.In2_Cu) or z.GetIsRuleArea():continue
 ps=z.GetFilledPolysList(k.In2_Cu); d=''
 for i in range(ps.OutlineCount()):
  d+=path(ps.COutline(i))
  for j in range(ps.HoleCount(i)):d+=path(ps.CHole(i,j))
 s.append(f'<path d="{d}" fill="{colors.get(z.GetNetname(),"#4c4345")}" fill-rule="evenodd"/>')
routes={'INTER_SPI.SCK':'#ffcc52','DVP0.PCLK':'#6eedff','/D+':'#ff76d1','/D-':'#ff76d1'}
for t in b.GetTracks():
 if t.GetNetname() not in routes:continue
 c=routes[t.GetNetname()]
 if isinstance(t,k.PCB_VIA):
  p=t.GetPosition();s.append(f'<circle cx="{k.ToMM(p.x)}" cy="{k.ToMM(p.y)}" r="0.34" fill="{c}" stroke="#101820" stroke-width="0.08"/>')
 elif t.GetLayer()==k.In3_Cu:
  a,e=t.GetStart(),t.GetEnd();s.append(f'<path d="M{k.ToMM(a.x)},{k.ToMM(a.y)} L{k.ToMM(e.x)},{k.ToMM(e.y)}" fill="none" stroke="{c}" stroke-width="0.24"/>')
s.append('<g font-family="Arial" font-size="1" fill="white">')
for x,y,label in [(60,140,'VDD_AG32'),(48,155,'3V3'),(80,143,'2V8'),(39,146,'VBUS'),(25,157,'VBUS_RAW'),(24,139,'GND')]:s.append(f'<text x="{x}" y="{y}">{label}</text>')
for x,y,c,label in [(23,164,'#ffcc52','QIO clock'),(45,164,'#6eedff','Camera 0 PCLK'),(72,164,'#ff76d1','USB D+/D-')]:s.append(f'<path d="M{x},{y}h3" stroke="{c}" stroke-width="0.35"/><text x="{x+4}" y="{y+0.3}">{html.escape(label)}</text>')
s.append('<text x="23" y="167" font-size="0.85">Power boundaries are real copper gaps; the distant L5 ground plane remains present.</text></g></svg>')
(out/'return_paths.svg').write_text(''.join(s),encoding='utf-8')
