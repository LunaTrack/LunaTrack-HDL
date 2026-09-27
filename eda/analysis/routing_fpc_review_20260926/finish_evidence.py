import pathlib,json,hashlib,re,collections
P=pathlib.Path(__file__).parent
svg=(P/'fpc/reference_B_Cu.svg').read_text(encoding='utf-8')
svg=re.sub(r'height="\d+" viewBox="[^"]+"','height="1000" viewBox="42 61 22 13"',svg,count=1)
svg=svg.replace('</svg>','<path d="M53.56735,72.44 L58.055,72.44" stroke="#ff6e60" stroke-width="0.25"/><path d="M55.8,72.44 L55.8,71.7 L58.3,70.5" fill="none" stroke="white" stroke-width="0.06"/><rect x="54.25" y="68.4" width="9" height="1.8" rx="0.15" fill="#101827"/><text x="54.5" y="69.1" font-family="Arial" font-size="0.48" fill="white">D1: 4.49 mm outside In2 GND</text><text x="54.5" y="69.8" font-family="Arial" font-size="0.42" fill="white">Move this edge segment inward</text></svg>')
(P/'fpc/D1_reference_gap.svg').write_text(svg,encoding='utf-8')
rows=json.loads((P/'cable_mapping.json').read_text());(P/'CABLE_PINMAP.md').write_text('# Main board to receiver cable map\n\nFor conventional B-type FFC (opposite-face end contacts), the selected bottom-contact main connectors and top-contact receiver connectors are consistent with the required reversed numbering. The manufacturer drawings and actual mounted pad geometry were inspected. Check physical continuity before applying power; cable listing terminology alone is not a continuity measurement.\n\n| Main connector | Main pin | Net | Receiver connector | Receiver pin | Net |\n|---|---:|---|---|---:|---|\n'+''.join(f"| {r['main']} | {r['main_pin']} | {r['main_net']} | {r['receiver']} | {r['receiver_pin']} | {r['receiver_net']} |\n" for r in rows),encoding='utf-8')
files=json.loads((P/'source_hashes_before.json').read_text(encoding='utf-8-sig'))
after=[dict(Algorithm='SHA256',Hash=hashlib.sha256(pathlib.Path(r['Path']).read_bytes()).hexdigest().upper(),Path=r['Path']) for r in files]
(P/'source_hashes_after.json').write_text(json.dumps(after,indent=2),encoding='utf-8')
print('SOURCE HASHES UNCHANGED',all(a['Hash']==b['Hash'] for a,b in zip(files,after)))
