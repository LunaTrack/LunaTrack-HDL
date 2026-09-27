"""Focused read-only release comparison; writes evidence under analysis only."""
import pathlib, json, re, hashlib, zipfile, collections, xml.etree.ElementTree as ET
P=pathlib.Path(__file__).parent
EDA=P.parents[1]
results={}
for name,stem,release in [('main','main_pcb',EDA/'gbr'),('fpc','fpc_recv_pcb',EDA/'fpc_recv_pcb/gbr')]:
    work=P/name
    code=(work/'compare_gerber.py').read_text()
    # Reuse the reviewed parser without its output loop.
    scope={'__file__':str(work/'compare_gerber.py')}
    exec(code.split('results=[]')[0],scope)
    saved=[]
    for fresh in sorted((work/'gerbers_saved').glob('*')):
        if fresh.suffix=='.gbrjob': continue
        original=release/fresh.name
        a,ua=scope['parse'](original);b,ub=scope['parse'](fresh)
        macro=lambda q:dict(re.findall(r'%AM([^*]+)\*([\s\S]*?)%',q.read_text()))
        saved.append(dict(file=fresh.name,matches=a==b,aperture_macros_match=macro(original)==macro(fresh),unsupported_old=sorted(set(ua)),unsupported_new=sorted(set(ub))))
    (work/'gerber_saved_comparison.json').write_text(json.dumps(saved,indent=2))
    def drill(q):
        return [s.strip() for s in q.read_text().splitlines() if s.strip() and not s.lstrip().startswith(';')]
    drills=[dict(file=f'{stem}-{kind}.drl',matches=drill(release/f'{stem}-{kind}.drl')==drill(work/'gerbers_current'/f'{stem}-{kind}.drl')) for kind in ['PTH','NPTH']]
    (work/'drill_comparison.json').write_text(json.dumps(drills,indent=2))
    required={r['file'] for r in saved}|{r['file'] for r in drills}
    with zipfile.ZipFile(release/'gbr.zip') as z:
        entries={pathlib.PurePosixPath(n).name:n for n in z.namelist() if not n.endswith('/')}
        archive=dict(missing=sorted(required-set(entries)),payload_checks=[dict(file=n,matches=z.read(entries[n])==(release/n).read_bytes()) for n in sorted(required&set(entries))],additional_entries=sorted(set(entries)-required))
    (work/'zip_comparison.json').write_text(json.dumps(archive,indent=2))
    d=json.loads((work/'drc.json').read_text());g=json.loads((work/'routing_geometry.json').read_text())
    nl=ET.parse(work/'netlist.xml')
    offboard=[c.attrib['ref'] for c in nl.findall('.//components/comp') if c.find("property[@name='exclude_from_board']") is not None]
    c1=nl.find(".//components/comp[@ref='C1']/fields/field[@name='LCSC']")
    plots=json.loads((work/'gerber_semantic_comparison.json').read_text())
    hatch_rects=[]
    for block in re.findall(r'\n\t\(gr_rect\n(.*?)\n\t\)',(work/'inputs'/f'{stem}.kicad_pcb').read_text(),re.S):
        if '(fill hatch)' not in block or '(layer "F.SilkS")' not in block:continue
        a=tuple(map(float,re.search(r'\(start ([\d.-]+) ([\d.-]+)\)',block).groups()))
        b=tuple(map(float,re.search(r'\(end ([\d.-]+) ([\d.-]+)\)',block).groups()))
        width=float(re.search(r'\(width ([\d.-]+)\)',block)[1])
        hatch_rects.append((min(a[0],b[0]),min(a[1],b[1]),max(a[0],b[0]),max(a[1],b[1]),width/2+.002))
    silk=[r for r in plots if r['file'].endswith('F_Silkscreen.gto')][0]
    def in_hatch(obj):
        if obj[0]!='region' or obj[1]!='D':return False
        pts=[(p[1]/1e6,-p[2]/1e6) for p in obj[2]]
        return any(all(x0-m<=x<=x1+m and y0-m<=y<=y1+m for x,y in pts) for x0,y0,x1,y1,m in hatch_rects)
    old_geo=json.loads((P.parent/'routing_fpc_review_20260926'/name/'routing_geometry.json').read_text())
    changed_lengths=[n for n,v in g['net_lengths'].items() if v!=old_geo['net_lengths'].get(n)]
    results[name]=dict(saved_gerbers_all_match=all(r['matches'] and r['aperture_macros_match'] and not r['unsupported_old'] and not r['unsupported_new'] for r in saved),physical_gerbers_all_match=all(r['matches'] and r['aperture_macros_match'] and not r['unsupported_old'] and not r['unsupported_new'] for r in plots if not r['file'].endswith('F_Silkscreen.gto')),front_silk_difference=dict(removed=silk['removed_count'],added=silk['added_count'],all_within_source_hatch_rectangle=all(in_hatch(o) for o in silk['removed']) and silk['removed_count']==len(silk['removed']) and silk['added_count']==0),drills_all_match=all(r['matches'] for r in drills),zip_complete_current=not archive['missing'] and all(r['matches'] for r in archive['payload_checks']),drc=collections.Counter((r['severity']+':'+r['type']) for r in d['violations']),parity=d['schematic_parity'],unconnected=d['unconnected_items'],pad_consistency=g['pad_consistency'],offboard=offboard,c1_lcsc=c1.text if c1 is not None else None,changed_net_length_summaries=changed_lengths)
    if name=='fpc':results[name]['d1_reference']=[{k:r[k] for k in ['layer','gnd_pct','max_segment_gap_mm']} for r in g['coverage'] if r['net']=='/D1']
before=json.loads((P/'source_hashes_before.json').read_text(encoding='utf-8-sig'))
after=[dict(r,Hash=hashlib.sha256(pathlib.Path(r['Path']).read_bytes()).hexdigest().upper()) for r in before]
(P/'source_hashes_after.json').write_text(json.dumps(after,indent=2))
results['sources_unchanged']=all(a['Hash']==b['Hash'] for a,b in zip(before,after))
(P/'closure_summary.json').write_text(json.dumps(results,indent=2))
print(json.dumps(results,indent=2))
