"""Check every explicit well connection. Present only the existing Calibre BOX interface pins."""
import sys, re
from pathlib import Path
from collections import Counter
pdk = Path("/ip/tsmc/tsmc16adfp")
lef = (pdk/"stdcell/LEF/lef/N16ADFP_StdCell.lef").read_text()
lef += "\n" + (pdk/"sram/LEF/N16ADFP_SRAM_100a.lef").read_text()
src,dst=map(Path,sys.argv[1:])
masters=set(re.findall(r'^LVS BOX "([^"]+)"',Path("lvs_box.svrf").read_text(),re.M))
well={m for m,data in re.findall(r'^MACRO (\S+)\n(.*?)^END \1$',lef,re.M|re.S) if m in masters and 'PIN VPP' in data and 'PIN VBB' in data}
used=Counter()
data=re.sub(r'\n\+[ \t]*',' ',src.read_text())
with open('well_bindings.tsv','w') as out:
 print('instance','master','VDD','VSS','VPP','VBB',sep='\t',file=out)
 def project(match):
    line=match[0];name=match[1];m=match[2]
    assert m in masters
    pins=re.findall(r'([^\s=]+)=([^\s]+)',line)
    d=dict(pins)
    assert len(pins)==len(d) and d['VDD']=='VDD' and d['VSS']=='VSS',(name,d)
    assert name not in used
    used[name]=1
    if m not in well:
        assert 'VPP' not in d and 'VBB' not in d
        return line
    assert d['VPP']==d['VDD'] and d['VBB']==d['VSS'],(name,d)
    print(name,m,d['VDD'],d['VSS'],d['VPP'],d['VBB'],sep='\t',file=out)
    line=re.sub(r'[ \t]+(?:VPP=VDD|VBB=VSS)\b','',line)
    return re.sub(r'\n\+[ \t]*(?=\n|$)','',line)
 view=re.sub(r'^X(\S+)\s+(\S+)\s+\$PINS[^\n]*(?:\n\+[^\n]*)*',project,data,flags=re.M)
 assert len(used)==19344, 'Unexpected top-level instance count'
 dst.write_text(view)
print('Checked VDD/VSS for',len(used),'instances. Explicit well pairs:',sum(1 for _ in open('well_bindings.tsv'))-1)
