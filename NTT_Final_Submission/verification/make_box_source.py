"""Create a standalone CDL view for comparing the exported BOX interfaces."""
import re
import sys
from pathlib import Path

cdl_path, deck_path, output_path = map(Path, sys.argv[1:4])
top_name = re.escape(sys.argv[4])
cdl = cdl_path.read_text()
deck = deck_path.read_text()
cells = sorted(set(re.findall(r'^LVS BOX "([^"]+)"', deck, re.M)))
includes = re.findall(r'^\.INCLUDE "([^"]+)"', cdl, re.I | re.M)
if not cells or not includes:
    raise ValueError('Expected the BOX cell list and PDK library includes')

match = re.search(rf'^\.SUBCKT {top_name}\b.*?^\.ENDS[^\n]*', cdl, re.I | re.M | re.S)
if not match:
    raise ValueError('Missing top subcircuit')
top = match.group()
continuation = re.compile(r'\r?\n[ \t]*\+[ \t]*')
joined_top = continuation.sub(' ', top)
if re.search(r'\b(?:VPP|VBB)\s*=', joined_top, re.I):
    raise ValueError('VPP/VBB are connected in the top netlist')
if re.search(r'^X(?![^\n]*\$PINS)', joined_top, re.M):
    raise ValueError('Only named instance pin bindings are supported')
used_cells = set(re.findall(r'^X\S+\s+(\S+)\s+\$PINS', joined_top, re.M))
if used_cells != set(cells):
    raise ValueError(f'BOX cell list differs from instantiated types: {used_cells ^ set(cells)}')

definitions = {}
for include in includes:
    library = Path(include).read_text()
    library = continuation.sub(' ', library)
    for cell, pins in re.findall(r'^\.SUBCKT[ \t]+(\S+)[ \t]+([^\r\n]+)', library, re.I | re.M):
        if cell in used_cells:
            if cell in definitions:
                raise ValueError(f'Duplicate PDK definition for {cell}')
            definitions[cell] = pins.split()

views = []
for cell in cells:
    ports = [p for p in definitions[cell] if p.upper() not in {'VPP', 'VBB'}]
    required_supplies = {'VDD', 'VSS'}
    if cell == 'TS1N16ADFPCLLLVTA512X45M4SWSHOD':
        required_supplies.add('VDDM')
    if not required_supplies.issubset(ports):
        raise ValueError(f'Missing supply pins for {cell}')
    lines = [' '.join(ports[start:start + 12]) for start in range(0, len(ports), 12)]
    views.append(f'.SUBCKT {cell} ' + '\n+ '.join(lines) + '\n.ENDS')

output_path.write_text(
    '$ PDK BOX port views. Unbound VPP/VBB excluded from this interface-only run.\n'
    '*.BUSDELIMITER [\n\n' + '\n\n'.join(views) + '\n\n' + top + '\n'
)
