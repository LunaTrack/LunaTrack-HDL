import concurrent.futures, json, pathlib, re, urllib.request
from pypdf import PdfReader
base=pathlib.Path(__file__).parent
out=base/'sources'; out.mkdir(exist_ok=True)
s=json.loads((base/'schematic.json').read_text())
urls={c['value']:c['datasheet'].replace('http:','https:') for c in s['components'] if c.get('datasheet','').startswith('http')}
urls.update({'ESP32-C5-WROOM-1U':'https://www.espressif.com/sites/default/files/documentation/esp32-c5-wroom-1_wroom-1u_datasheet_en.pdf','74AHCT1G125':'https://assets.nexperia.com/documents/data-sheet/74AHC_AHCT1G125.pdf','74AVC1T1004DPJ':'https://assets.nexperia.com/documents/data-sheet/74AVC1T1004.pdf'})
def fetch(item):
 name,url=item; stem=re.sub(r'[^A-Za-z0-9._-]','_',name); pdf=out/(stem+'.pdf')
 try:
  req=urllib.request.Request(url,headers={'User-Agent':'Mozilla/5.0'})
  data=urllib.request.urlopen(req,timeout=35).read()
  if not data.startswith(b'%PDF'): return dict(part=name,url=url,status='not_pdf')
  pdf.write_bytes(data); reader=PdfReader(pdf)
  (out/(stem+'.txt')).write_text('\n'.join(f'\nPAGE {i+1}\n'+p.extract_text() for i,p in enumerate(reader.pages)),encoding='utf-8')
  return dict(part=name,url=url,status='ok',pages=len(reader.pages))
 except Exception as e: return dict(part=name,url=url,status=str(e))
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex: results=list(ex.map(fetch,urls.items()))
(out/'manifest.json').write_text(json.dumps(results,indent=2),encoding='utf-8')
print(json.dumps(results,indent=2))
