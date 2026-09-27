"""Persist the selected-part catalog facts read through the browser, 2026-09-20.
Availability intentionally excluded from release decision at user's request.
"""
import pathlib,json,csv,collections
p=pathlib.Path(__file__).parent
records='''C19103847|HGC0805R5106K250NSLJ|10uF|0805|25V X5R 10%
C7501158|TCC0603X7R104K250CT|100nF|0603|25V X7R 10%
C2177170|04023A470JAT2A|47pF|0402|25V C0G 5%
C5177178|CS3216X5R226M160NRI|22uF|1206|16V X5R; MPN M tolerance code; linked PDF is another part
C49326378|0603X5R475K350NT|4.7uF|0603|35V X5R 10%; no part-specific DC bias curve obtained
C597116|06033C105KAT2A|1uF|0603|25V X7R 10%
C46527511|RVT1C470M0605ZY|47uF|D6.3x5.4mm|16V 20% electrolytic; 55mA at120Hz
C5448796|TCC0402COG130J500AT|13pF|0402|50V C0G 5%
C5249614|SMF5.0A|5V TVS|SOD-123F|5V standoff; 9.2V clamp at specified pulse
C5149201|SK6812MINI-E|RGB LED|reverse mount SMD|OPSCO; datasheet pinout visually checked
C2843519|PS14|Schottky|SOD-123HE|40V 1A
C55521839|BLM31PG-121T65|120ohm at100MHz|1206|6.5A 9mohm DCR
C48689028|5001-FPC0520-24R1-00|24-contact FPC|0.5mm pitch|bottom contact;0.3mm flex
C42163133|HC-PM254-5.0H-2x5PS-02A|10-contact socket|2x5 2.54mm SMD|5mm insulation height
C42429262|ZNR6045ST6R8M|6.8uH|6x6mm|3.3A rated;4.3A saturation;31mohm DCR
C42388657|ZEMS252012-4R7M|4.7uH|1008|1.8A rated;2.4A saturation;150mohm DCR
C5224263|BSS138K|N-MOS|SOT-23|ElecSuper60V;4.5ohm max at2.5V gate and100mA at25C
C163923|WR06X473JTL|47kohm|0603|100mW 75V 5%
C55098343|HRC0603F1003ENTN|100kohm|0603|100mW 50V 1%
C54920932|HRC0603F5101ENTN|5.1kohm|0603|100mW 50V 1%
C54531295|1RC0603F2212|22.1kohm|0603|100mW 75V 1%
C54920960|HRC0603J103 ENTN|10kohm|0603|100mW 50V 5%
C54921047|HRC0603J471 ENTN|470ohm|0603|100mW 50V 5%
C54921051|HRC0603J472 ENTN|4.7kohm|0603|100mW 50V 5%
C54920561|HRC0402F0000DNTO|0ohm|0402|62.5mW 50V; correct smaller R12 package
C3017773|SCR0603J22R|22ohm|0603|100mW 75V 5%
C54921028|HRC0603J330 ENTN|33ohm|0603|100mW 50V 5%
C49654297|GR0603F12R4T5G00|12.4ohm|0603|100mW 75V 1%; schematic says12.5ohm
C49656152|GR0603F25R5T5G00|25.5ohm|0603|100mW 75V 1%; schematic says25ohm
C47020937|MSK12C02-HB2.5|SPDT slide|6.7x1.5mm SMD|12V100mA; controls MOSFET gate only
C311983|TPS54302DDCR|buck|TSOT-23-6|TI;4.5V minimum operating input
C2687116|USBLC6-2SC6|USB ESD|SOT-23-6|UMW; exact vendor datasheet checked in earlier cached source
C2988369|GT-USB-7010ASV|USB-C16P|right angle SMD|G-Switch USB2.0 connector
C49246866|SN74AHCT1G125DC(LX)|AHCT buffer|SOT-353|lingxingic;4.5-5.5V supply
C965891|XL-3216HIRC-850|850nm IR LED|1206|30mA rating;1.4-1.6V Vf
C546240|74AVC1T1004DPJ|clock fanout|TSSOP10|Nexperia dual supply0.8-3.6V
C5362168|05B20L10P|10-contact FPC|0.5mm pitch|bottom contact;0.3mm flex;400mA
C42420613|TCA9546APWR(UMW)|I2C mux|TSSOP16|UMW;1.65-5.5V; exact datasheet cached
C236702|ME6206A28XG|2.8V LDO|SOT-23|MICRONE;400mV max dropout at200mA at25C
C181740|MT9284BS6|LED boost|SOT-23-6|Aerosemi;250mV FB;28V typical OVP;4.7uF recommended
C362368|TXM12M0004322CBCDO00T|12MHz crystal|3225-4P|9pF load;60ohm ESR;10ppm initial tolerance'''
comps=json.loads((p/'schematic.json').read_text())['components']
rows=[]
for line in records.splitlines():
 part,mpn,value,package,details=line.split('|')
 cs=[c for c in comps if c.get('lcsc','').strip()==part and c['in_bom'] and not c['dnp']]
 rows.append(dict(lcsc=part,mpn=mpn,catalog_value=value,package=package,details=details,references=','.join(sorted(c['reference'] for c in cs)),quantity=len(cs),source='https://www.lcsc.com/product-detail/'+part+'.html'))
assert len(rows)==41 and sum(r['quantity'] for r in rows)==131
with (p/'bom_verified.csv').open('w',newline='',encoding='utf-8-sig') as f:
 w=csv.DictWriter(f,fieldnames=rows[0].keys());w.writeheader();w.writerows(rows)
(p/'bom_verified.json').write_text(json.dumps(rows,indent=2),encoding='utf-8')
print(len(rows),'unique selected IDs;',sum(r['quantity'] for r in rows),'populated BOM-included placements; R11 DNP excluded')
