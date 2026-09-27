import pcbnew as k, json, math, pathlib, collections
base=pathlib.Path(__file__).parent
b=k.LoadBoard(str(base.parent.parent/'main_pcb.kicad_pcb'))
mm=k.ToMM
def xy(p):return [round(mm(p.x),4),round(mm(p.y),4)]
tracks=list(b.GetTracks()); vs=[t for t in tracks if isinstance(t,k.PCB_VIA)]
gv=[v for v in vs if v.GetNetname()=='GND']
fp={f.GetReference():f for f in b.GetFootprints()}
report={'signal_vias':[],'reference_changes':[], 'pads':{}, 'net_lengths':[]}
for v in vs:
 n=v.GetNetname()
 if any(s in n for s in ('PCLK','INTER_SPI','/D+','/D-','XCLK','SWCLK')):
  pt=v.GetPosition(); nearest=min(gv,key=lambda g:(pt-g.GetPosition()).EuclideanNorm())
  report['signal_vias'].append(dict(net=n,xy=xy(pt),nearest_gnd_xy=xy(nearest.GetPosition()),distance_mm=round(mm((pt-nearest.GetPosition()).EuclideanNorm()),3)))
for name in ['U1','U2','U3','U5','U6','U15','U19','JP3','C46','C47','C57','L1','L2','L3','L4']:
 report['pads'][name]=[dict(number=p.GetNumber(),net=p.GetNetname(),xy=xy(p.GetPosition()),size=xy(p.GetSize()),drill=xy(p.GetDrillSize())) for p in fp[name].Pads()]
zones=[z for z in b.Zones() if z.IsOnLayer(k.In2_Cu) and not z.GetIsRuleArea()]
for t in tracks:
 if isinstance(t,k.PCB_VIA) or t.GetLayer()!=k.In3_Cu:continue
 start,end=t.GetStart(),t.GetEnd();length=mm(t.GetLength());samples=max(2,math.ceil(length/0.15)); seq=[]; points=[]
 for i in range(samples+1):
  p=k.VECTOR2I(round(start.x+(end.x-start.x)*i/samples),round(start.y+(end.y-start.y)*i/samples))
  ns=tuple(sorted(set(z.GetNetname() for z in zones if z.GetFilledPolysList(k.In2_Cu).Contains(p))))
  if not seq or seq[-1]!=ns:seq.append(ns);points.append(xy(p))
 if len(seq)>1:
  report['reference_changes'].append(dict(net=t.GetNetname(),start=xy(start),end=xy(end),length_mm=round(length,3),sequence=seq,change_points=points))
for name in ['DVP0.PCLK','DVP1.PCLK','DVP2.PCLK','INTER_SPI.SCK','INTER_SPI.IO0','INTER_SPI.IO1','INTER_SPI.IO2','INTER_SPI.IO3','INTER_SPI.CSN','/D+','/D-']:
 ts=[t for t in tracks if t.GetNetname()==name and not isinstance(t,k.PCB_VIA)]
 report['net_lengths'].append(dict(net=name,length_mm=round(sum(mm(t.GetLength()) for t in ts),3),layers=dict(collections.Counter(t.GetLayerName() for t in ts)),widths_mm=sorted(set(mm(t.GetWidth()) for t in ts))))
(base/'layout_measurements.json').write_text(json.dumps(report,indent=2),encoding='utf-8')
print(json.dumps({k:v for k,v in report.items() if k!='pads'},indent=1))
