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
if not cells or len(includes) != 1:
    raise ValueError('Expected the BOX cell list and one library include')

match = re.search(rf'^\.SUBCKT {top_name}\b.*?^\.ENDS[^\n]*', cdl, re.I | re.M | re.S)
if not match:
    raise ValueError('Missing top subcircuit')
top = match.group()
if re.search(r'\b(?:VPP|VBB)\s*=', top, re.I):
    raise ValueError('VPP/VBB are connected in the top netlist')
if re.search(r'^X(?![^\n]*\$PINS)', top, re.M):
    raise ValueError('Only named instance pin bindings are supported')
used_cells = set(re.findall(r'^X\S+\s+(\S+)\s+\$PINS', top, re.M))
if used_cells != set(cells):
    raise ValueError(f'BOX cell list differs from instantiated types: {used_cells ^ set(cells)}')

library = Path(includes[0]).read_text()
definitions = dict(re.findall(r'^\.SUBCKT\s+(\S+)\s+([^\r\n]+)', library, re.I | re.M))
views = []
for cell in cells:
    ports = [p for p in definitions[cell].split() if p.upper() not in {'VPP', 'VBB'}]
    if not {'VDD', 'VSS'}.issubset(ports):
        raise ValueError(f'Missing supply pins for {cell}')
    views.append(f'.SUBCKT {cell} {" ".join(ports)}\n.ENDS')

output_path.write_text(
    '$ Standard-cell BOX port views. Unbound VPP/VBB excluded from this interface-only run.\n'
    '*.BUSDELIMITER [\n\n' + '\n\n'.join(views) + '\n\n' + top + '\n'
)
