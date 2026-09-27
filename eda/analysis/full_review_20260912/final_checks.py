"""Read-only native KiCad measurements for the September PCB review."""
import collections, hashlib, json, math, pathlib, xml.etree.ElementTree as ET
import pcbnew as k

root = pathlib.Path(__file__).resolve().parents[3]
out = pathlib.Path(__file__).parent
board = k.LoadBoard(str(root / 'eda/main_pcb.kicad_pcb'))
fps = {f.GetReference(): f for f in board.GetFootprints()}
tracks = list(board.GetTracks())
vias = [t for t in tracks if isinstance(t, k.PCB_VIA)]
gnd = [v for v in vias if v.GetNetname() == 'GND']
mm = k.ToMM
def xy(pt): return [round(mm(pt.x), 4), round(mm(pt.y), 4)]
def pad(ref, num): return next(p for p in fps[ref].Pads() if p.GetNumber() == str(num))
def distance(a, b): return round(mm((a - b).EuclideanNorm()), 3)

result = {'source_sha256': {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
    for p in [root/'eda/main_pcb.kicad_sch', root/'eda/main_pcb.kicad_pcb', root/'eda/main_pcb.kicad_pro']}}
xml = ET.parse(out/'netlist.xml')
expected = {(n.attrib['ref'], n.attrib['pin']): net.attrib['name']
    for net in xml.findall('.//nets/net') for n in net.findall('node')}
mismatches = []
checked = 0
escaped_name_matches = 0
for ref, fp in fps.items():
    for p in fp.Pads():
        key = (ref, p.GetNumber())
        if key not in expected: continue
        checked += 1
        if expected[key] != p.GetNetname() and expected[key] == p.GetNetname().replace('{slash}', '/'):
            escaped_name_matches += 1
        elif expected[key] != p.GetNetname():
            mismatches.append({'ref': ref, 'pad': p.GetNumber(), 'netlist': expected[key], 'pcb': p.GetNetname()})
result['pad_net_consistency'] = {'pads_checked': checked, 'mismatches': mismatches,
    'slash_escaped_name_matches': escaped_name_matches,
    'note': 'Checks netlist versus native PCB assignments; does not prove physical part pin identity.'}
result['native_counts'] = {'footprints': len(fps), 'vias': len(vias), 'gnd_vias': len(gnd)}
schematic = json.loads((out/'schematic.json').read_text(encoding='utf-8'))
selected = ['C35','C39','C49','C37','C41','C51','R27','R30','R33','R36','R37','R38',
    'R4','R6','X1','C18','C32','L1','L2','L3','L4','U4','JP3','R28','R44']
result['selected_schematic_properties'] = [
    {key:c.get(key) for key in ['reference','value','footprint','pin_nets','dnp']}
    for c in schematic['components'] if c['reference'] in selected]
result['native_recovery_and_jumper_pads'] = [
    {'ref':ref,'pad':p.GetNumber(),'net':p.GetNetname(),'xy':xy(p.GetPosition())}
    for ref in ['U5','JP3'] for p in fps[ref].Pads()
    if ref == 'JP3' or p.GetNumber() in ['15','18','27']]
result['analyzed_stackup'] = json.loads((out/'pcb_current.json').read_text(encoding='utf-8'))['setup']
result['critical_pad_ground_via_distance'] = []
for ref, number in [('U1',1),('U2',2),('U10',2),('U14',2),('U20',2)]:
    p = pad(ref,number)
    nearest = min(gnd, key=lambda v: (p.GetPosition()-v.GetPosition()).EuclideanNorm())
    result['critical_pad_ground_via_distance'].append({'ref':ref,'pad':str(number),'xy':xy(p.GetPosition()),
        'gnd_via_xy':xy(nearest.GetPosition()), 'distance_mm':distance(p.GetPosition(),nearest.GetPosition())})
result['pclk_cap_receiver_distance'] = [
    {'capacitor':c,'ag32_pin':p,'signal_pad_distance_mm': distance(pad(c,2).GetPosition(),pad('U6',p).GetPosition())}
    for c,p in [('C46',77),('C47',66),('C57',1)]]
result['usb_copper_segments'] = []
for name, rp, modulepin in [('D+', 'R13',14), ('D-', 'R12',13)]:
    names = {pad('U5',modulepin).GetNetname()} | {p.GetNetname() for p in fps[rp].Pads()}
    names.add(pad('U2',3 if name=='D+' else 1).GetNetname())
    ts = [t for t in tracks if t.GetNetname() in names and not isinstance(t,k.PCB_VIA)]
    result['usb_copper_segments'].append({'signal':name,'nets':sorted(names),
        'sum_track_length_mm':round(sum(mm(t.GetLength()) for t in ts),3),
        'via_count':sum(v.GetNetname() in names for v in vias),
        'note':'Sum includes connector branches and any stubs, excludes package internals; not an electrical delay model.'})
result['basic_calculations'] = {'buck_nominal_v':0.596*(1+100/22.1),
    'face_current_ma':1000*0.25/12.5, 'eye_current_ma':1000*0.25/25,
    'sense_power_face_mw':1000*0.25**2/12.5, 'sense_power_eye_mw':1000*0.25**2/25,
    'boost_nominal_output_cap_uf':10+0.1, 'crystal_series_load_pf':12*12/(12+12),
    'via_annular_ring_mm':(0.45-0.3)/2,
    'eye_off_example_ma':1000*max(0,5.25-0.2-4*1.2)/25,
    'eye_off_example_note':'Illustrative assumed voltages, not an LED model or a prediction for unspecified eye emitters.'}
(out/'final_checks.json').write_text(json.dumps(result,indent=2),encoding='utf-8')
print(json.dumps(result,indent=2))
