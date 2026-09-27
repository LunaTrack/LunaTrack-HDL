"""Read-only native board/netlist and BOM release consistency checks."""
import pathlib, json, collections, csv, xml.etree.ElementTree as ET, hashlib, zipfile
import pcbnew as k
p=pathlib.Path(__file__).resolve().parent
root=p.parents[2]
b=k.LoadBoard(str(p/'inputs/main_pcb.kicad_pcb'))
s=json.loads((p/'schematic.json').read_text(encoding='utf-8-sig'))
comps={c['reference']:c for c in s['components']}
fps={f.GetReference():f for f in b.GetFootprints()}
xml=ET.parse(p/'netlist.xml')
expected={(n.attrib['ref'],n.attrib['pin']):net.attrib['name'] for net in xml.findall('.//nets/net') for n in net.findall('node')}
mismatches=[];checked=0;absent=[]
for ref,f in fps.items():
 for pad in f.Pads():
  key=(ref,pad.GetNumber())
  if key not in expected: continue
  checked+=1
  actual=pad.GetNetname().replace('{slash}','/')
  if actual!=expected[key]:mismatches.append([ref,pad.GetNumber(),expected[key],actual])
for ref,pin in expected:
 if ref not in fps or not any(pd.GetNumber()==pin for pd in fps[ref].Pads()): absent.append([ref,pin,expected[ref,pin]])
bom=collections.Counter(c['lcsc'].strip() for c in comps.values() if c['in_bom'] and not c['dnp'])
csvbom=collections.Counter()
with (root/'eda/main_pcb.csv').open(encoding='utf-8-sig',newline='') as f:
 for r in csv.DictReader(f):csvbom[r['LCSC'].strip()]+=int(r['Qty'])
erc=json.loads((p/'erc.json').read_text(encoding='utf-8-sig'))
drc=json.loads((p/'drc.json').read_text(encoding='utf-8-sig'))
ec=collections.Counter(x['description'] for sh in erc['sheets'] for x in sh['violations'])
tracks=list(b.GetTracks());vias=[t for t in tracks if isinstance(t,k.PCB_VIA)]
mm=k.ToMM
vip=[]
for f in fps.values():
 if f.GetReference().startswith('TP'):continue
 for pd in f.Pads():
  if pd.GetAttribute()!=k.PAD_ATTRIB_SMD:continue
  for v in vias:
   if pd.GetNetname()!=v.GetNetname():continue
   if pd.HitTest(v.GetPosition()):
    vip.append(dict(ref=f.GetReference(),pad=pd.GetNumber(),net=v.GetNetname(),via_xy=[mm(v.GetPosition().x),mm(v.GetPosition().y)],drill_mm=mm(v.GetDrillValue()),layer=b.GetLayerName(f.GetLayer())))
zfile=root/'eda/gbr/gbr.zip'
if not zfile.exists():zfile=root/'eda/gbr.zip'
zipcheck=[]
if zfile.exists():
 with zipfile.ZipFile(zfile) as z:
  for name in z.namelist():
   local=root/'eda/gbr'/pathlib.Path(name).name
   if not name.endswith('/'):zipcheck.append(dict(name=name,exists=local.exists(),match=local.exists() and z.read(name)==local.read_bytes()))
r={'pad_consistency':{'checked':checked,'mismatches':mismatches,'missing_pads':absent},'bom_count':sum(bom.values()),'unique_lcsc':len(bom),'csv_count':sum(csvbom.values()),'csv_missing':dict(bom-csvbom),'csv_extra':dict(csvbom-bom),'excluded':sorted(c['reference'] for c in comps.values() if not c['in_bom']),'erc_descriptions':dict(ec),'drc_types':dict(collections.Counter(x['type'] for x in drc['violations'])),'drc_ignored_checks':drc.get('ignored_checks'),'erc_ignored_checks':erc.get('ignored_checks'),'via_in_smd_pad_centers':vip,'via_geometry':dict(collections.Counter(f'{mm(v.GetWidth(k.F_Cu)):g}/{mm(v.GetDrillValue()):g}' for v in vias)),'zip_file':str(zfile),'zip_matches_loose':zipcheck}
(p/'current_consistency.json').write_text(json.dumps(r,indent=2),encoding='utf-8')
print(json.dumps({a:v for a,v in r.items() if a not in ['via_in_smd_pad_centers','zip_matches_loose']},indent=2))
print('VIA IN SMD',len(vip),collections.Counter(v['ref'] for v in vip));print('ZIP',len(zipcheck),all(x['match'] for x in zipcheck))
