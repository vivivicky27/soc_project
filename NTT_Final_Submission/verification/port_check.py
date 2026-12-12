"""Diagnostic view only. Keep all shapes and pins. Join only tap alternate PORT sections."""
import re,sys,hashlib
from pathlib import Path
src=Path(sys.argv[1])
text=src.read_text()
alt=text
for cell in ['TAPCELLBWP20P90','BOUNDARY_NTAPBWP20P90','BOUNDARY_PTAPBWP20P90']:
 block=re.search(rf'^MACRO {cell}$.*?^END {cell}$',alt,re.S|re.M)[0]
 view=block
 for pin,well in [('VSS','PW'),('VDD','NW')]:
    data=re.search(rf'^    PIN {pin}$.*?^    END {pin}$',block,re.M|re.S)[0]
    assert data.count('PORT')==2 and 'LAYER M1 ;' in data and 'LAYER VIA0 ;' in data
    replacement,n=re.subn(r'        END\n        PORT\n(?=        LAYER '+well+r' ;)', '', data)
    assert n==1
    view=view.replace(data,replacement)
    print(cell,pin,'M1+VIA0',well,'2 PORT sections -> 1, all coordinates unchanged')
 alt=alt.replace(block,view)
assert re.findall(r'^\s*(?:LAYER|RECT|POLYGON|PIN|VIA)\b.*',text,re.M)==re.findall(r'^\s*(?:LAYER|RECT|POLYGON|PIN|VIA)\b.*',alt,re.M)
assert len(text)-len(alt)==6*len('        END\n        PORT\n')
with open('diagnostic_only.lef','x') as f:f.write(alt)
print('original SHA256',hashlib.sha256(src.read_bytes()).hexdigest())
