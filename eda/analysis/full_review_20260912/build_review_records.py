import datetime, json, pathlib

base = pathlib.Path(__file__).parent
s = json.loads((base/'schematic.json').read_text(encoding='utf-8'))
measure = json.loads((base/'final_checks.json').read_text(encoding='utf-8'))
findings = []
def add(category, severity, confidence, summary, refs, description, recommendation, result, datasheet=None):
    ev = {'components': refs, 'computation': {
        'description': 'Read-only PCB/netlist measurements and explicitly bounded engineering calculation; see linked review for manufacturer-source limits.',
        'script': 'eda/analysis/full_review_20260912/final_checks.py', 'result':result}}
    if datasheet: ev['datasheet'] = datasheet
    findings.append(dict(detector='deep_review',category=category,severity=severity,confidence=confidence,
        summary=summary,description=description,recommendation=recommendation,evidence=ev))

add('led_power','error','high','Boost output capacitance and voltage ratings remain unqualified',
    ['C35','C39','C49','C37','C41','C51'],
    '10 uF plus 100 nF is 10.1 uF nominal, not effective capacitance at bias. LN2115 output OVP maximum is 25 V. No final capacitor MPNs are specified.',
    'Qualify effective capacitance and voltage/transient margin, including the parallel 100 nF parts; change footprints if needed.',
    'Nominal output capacitance = 10.1 uF per channel.',
    [{'mpn':'LN2115B025MR-G','page':5,'quote':'输出电容要求大于 10uF'}])
add('led_power','warning','high','Four-series eye strings still have a passive supply path with CE low',
    ['U14','U20','L3','L4','D4','D5','R28','R44'],
    'User states four LEDs in series per eye. VBUS-inductor-diode-string-sense-resistor path bypasses switching control. Actual disabled current depends on the unspecified eye LED I-V curve.',
    'Provide a default-off disconnect if zero-current shutdown is required; measure leakage and discharge after disable. Do not equate CE low with optical off.',
    'Illustrative assumed VBUS 5.25 V, diode 0.2 V, four LED drops 1.2 V each, 25 ohm gives 10 mA; this is not a prediction for actual LEDs.')
add('camera_io','warning','high','Camera SCCB pullups use 3.3 V while module has one 2.8 V supply',
    ['R27','R30','R33','R36','R37','R38','U18'],
    'User knows module pinmap but has no exact internal electrical datasheet. Local downstream pullups determine the idle bus voltage even when mux is deselected.',
    'Use downstream 2.8 V pullups absent evidence of 3.3 V tolerance, and validate both SCCB and camera-output/AG32 input margins.',
    'Raw schematic component pin_nets places all six 4.7k pullups on +3V3; camera rail is +2V8.')
add('signal_integrity','warning','high','In3.Cu signals cross the nearby split In2.Cu power reference',
    ['U5','U6','U18'],
    'In3.Cu is 0.1 mm from split In2.Cu and 0.535 mm from In4.Cu ground. Native filled-copper sampling and return_paths.png show USB, PCLK0 and QIO reference changes. Electrical consequence is a risk, not measured failure.',
    'Route critical traces over continuous nearby ground or redesign the layer assignments for a continuous reference; add nearby ground stitching at transitions. Lock fabricator stackup and USB impedance.',
    'layout_measure.py / layout_measurements.json samples native filled copper; In3-to-In2 0.1 mm, In3-to-In4 0.535 mm. SPI SCK transition nearest GND via 8.342 mm.')
add('serviceability','warning','high','C5 hardware download strap has no routed access',
    ['U5','SW2','TP5'],
    'GPIO28/pad15 and GPIO27/pad18 are NC. Internal pulls permit default SPI boot. Native USB automatic download can work; it does not replace hardware recovery after USB becomes unavailable.',
    'Add a GPIO28 pad or normally released BOOT button and preserve GPIO27 high for joint USB/UART download mode.',
    'U5 pad15/18 NC in exported netlist and PCB; boot/reset supply wiring internally consistent.')
add('power_budget','warning','medium','Dedicated-supply and PC-debug power budgets need separate acceptance',
    ['U1','U19','Q1','R4','R6','L1'],
    'User uses dedicated USB supply normally and PC power for debug/update. Rd resistors do not measure available source current. U1 minimum operating input is 4.5 V; U19 has about 0.5 V nominal headroom.',
    'Define startup and steady-state PC mode, gate loads as needed, assess inrush and cable drop, and validate combined camera current/dropout and dedicated supply rating.',
    'Buck setpoint 3.2928 V; nominal 5 V input gives 0.5 V margin over U1 minimum; three cameras share U19 output.')
add('pclk_tuning','warning','high','DNP PCLK capacitors are located away from the intended receiver end',
    ['C46','C47','C57','U6'],
    'Parts remain DNP, so this is a tuning-provision placement issue rather than a current populated clock load.',
    'Move the footprints to the corresponding AG32 inputs or explicitly revise the tuning intent; retain DNP default.',
    'Signal-pad distances to U6 inputs: C46 28.091 mm, C47 29.425 mm, C57 20.554 mm.')
add('bom_identity','warning','high','Crystal load identity conflicts; component package selections need exact BOM binding',
    ['X1','C18','C32','L1','L2','L3','L4','U4'],
    'X1 value says CL=12pF while imported part identity says 9pF. Existing documents identify inductor candidates, but L1 uses a Bourns-named land pattern for a different manufacturer candidate. Zero dedicated MPN fields is metadata coverage, not proof no parts are selected.',
    'Resolve X1 CL/ESR/drive and capacitor values; bind candidate MPNs to manufacturer land patterns and exact package suffixes.',
    '12pF and 12pF crystal capacitors have 6pF series equivalent before stray capacitance.')
add('assembly','warning','high','Via-in-pad assembly depends on filled and capped manufacturing process',
    ['U1','U10','U14','U20','C35'],
    'All 337 vias use 0.45/0.3 mm. Analyzer identifies 204 via/pad overlaps; native ground vias coincide with several IC ground pads. Unfilled holes under paste can wick solder.',
    'Retain filled/capped via-in-pad process in assembly order and review paste; JLC currently lists this as default for six or more layers. Confirm fiducials/tooling with assembler.',
    '0.075 mm nominal annular ring; native U1/U10/U14/U20 ground via center distance 0 mm. Generic IPC heuristic is not a JLC-specific rejection.')
add('future_memory','info','high','JP3 RWDS bridge is open for the currently unused HyperRAM interface',
    ['JP3','U6'],
    'AG32 guide requires external RWDS connection for HyperRAM; current source does not use HyperRAM.',
    'Document bridge closure before HyperRAM use; do not classify as current pipeline boot failure.',
    'JP3 pads remain separate nets on U6 pins15 and35.')

payload = {'schema_version':'1.0','produced_for_run_id':'full_review_20260912',
    'produced_at':datetime.datetime.now(datetime.timezone.utc).isoformat(),
    'findings':findings,'quarantined':[],
    'scope_note':'Evidence gate checks anchors/citation mechanics, not hardware acceptance. Explicit MPN coverage is missing: final part-level electrical claims remain consistency-only until BOM identities and module data are bound.',
    'source_sha256':measure['source_sha256']}
(base/'deep_review.json').write_text(json.dumps(payload,indent=2,ensure_ascii=False),encoding='utf-8')

rows=['# Component review coverage', '', 'Snapshot: schematic.json; no source design edits. A named part family comparison does not qualify an unspecified procurement variant. Nonpolar passive pinout is not meaningful; value/rating qualification still applies.', '', '| Ref | Value | Footprint | Evidence / remaining gap |', '|---|---|---|---|']
families={'U1':'TI TPS54302 pp3-4, application and layout sections; BOM passive qualification open',
 'U2':'ST USBLC6-2 p1 pin table and pp4-6 ESD layout; PCB ground via 0.029 mm from pad center',
 'U4':'Nexperia 74AHCT1G125 pp2-4 five-pin map; requires SC-70/GW-compatible actual suffix',
 'U5':'Espressif module pin/boot tables; recovery strap open; actual module variant must be bound',
 'U6':'AG32 package guide all100 pins and board.ve mapping; detailed IO thresholds/timing still open',
 'Q1':'AOS AO3401A pin and body-diode topology comparison; switch is not a reverse-current isolator',
 'U10':'LN2115 pp2-5 pin/current/capacitance comparison; output capacitors unqualified',
 'U14':'LN2115 pp2-5; eye off-state requires external LED data/disconnect',
 'U20':'LN2115 pp2-5; eye off-state requires external LED data/disconnect',
 'U15':'Nexperia 74AVC1T1004 pin and dual-supply comparison; camera timing still open',
 'U18':'TI TCA9546A pin and bus translation comparison; downstream rail selection open',
 'U19':'Microne family V18 A28 table and X-package pin map; actual revision/load/temperature open',
 'D1':'Retrieved SMF5V0A family sheet; exact supplier binding and system transient validation open',
 'D2':'Standard KiCad reverse-mount footprint and internal pad consistency; actual LED/package drawing open',
 'X1':'Conflicting 12pF value and 9pF imported identity; exact primary sheet unavailable',
 'L1':'ZNR6045ST6R8M candidate in hardware decisions; Bourns-named PCB footprint needs land-pattern comparison'}
for c in sorted(s['components'],key=lambda c:c['reference']):
    ref=c['reference']; value=c['value']; typ=c.get('type','')
    if ref in families: status=families[ref]
    elif ref in ['U3','U16','U17','U21','U22','FPC1','J1']:
        status='Native pad/net consistency checked; mechanical mating/contact direction and exact manufacturer identity need closure'
    elif ref in ['U7','U8','U9','U11','U12','U13','D3','D4','D5']:
        status='Topology/polarity consistency only; exact emitter/diode ratings and physical marking not qualified'
    elif ref in ['L2','L3','L4']:
        status='ZEMS252012-4R7M candidate already documented; exact land pattern/ratings still require procurement binding'
    elif ref.startswith('C'):
        status='Nonpolar pinout not applicable except polarized bulk; final voltage/effective C/dielectric/tolerance/ESR open'
        if c.get('dnp'): status+='; DNP'
    elif ref.startswith('R'):
        status='Two-terminal pinout not applicable; value/topology assessed, exact tolerance/power/MPN pending'
    else: status='Native connectivity consistency; exact mechanical identity/assembly intent not fully qualified'
    rows.append('| '+' | '.join(str(x).replace('|','/') for x in [ref,value,c.get('footprint',''),status])+' |')
(base/'component_coverage.md').write_text('\n'.join(rows)+'\n',encoding='utf-8')
print(f'Wrote {len(findings)} deep-review findings and {len(s["components"])} component coverage rows.')
