import pathlib, urllib.request, json, time
p=pathlib.Path(__file__).parent/'sources';p.mkdir(exist_ok=True)
# URLs read from the selected parts' rendered LCSC datasheet iframes.
ids={'MT9284':('C181740','e3bbc803c94c4fadaf37df067a47c7fd'),'BSS138K':('C5224263','94619b138ee09f5538f3bde56ee767dd'),'ME6206':('C236702','b2249679a1a7ec2e56953a5e1803dbec'),'TCA9546_UMW':('C42420613','9a46559d911f965876d13e4bf2c7e50f'),'AIDE_4u7':('C49326378','a69b3b772561a9c370fc9515b9f5c34f'),'SAMWHA_22u':('C5177178','be643780d108e64065aadf3e2f5b818d'),'SK6812':('C5149201','0907a34a701b4aef568078003f6e9eae')}
manifest={}
for name,(part,key) in ids.items():
 url=f'https://datasheet.lcsc.com/datasheet/pdf/{key}.pdf?productCode={part}'
 try:
  if not (p/(name+'.pdf')).exists():
   req=urllib.request.Request(url,headers={'User-Agent':'Mozilla/5.0','Referer':'https://www.lcsc.com/'})
   data=urllib.request.urlopen(req,timeout=25).read()
   assert data.startswith(b'%PDF'), 'Not a PDF'
   (p/(name+'.pdf')).write_bytes(data)
  manifest[name]={'url':url,'lcsc':part,'bytes':(p/(name+'.pdf')).stat().st_size}
  print(name,manifest[name]['bytes'],flush=True)
 except Exception as e:manifest[name]={'url':url,'error':str(e)};print(name,str(e),flush=True)
 time.sleep(.5)
(p/'manifest.json').write_text(json.dumps(manifest,indent=2))
