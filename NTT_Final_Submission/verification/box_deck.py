"""Reconstruct the course BOX deck from the installed PDK and the final master list."""
import hashlib
from pathlib import Path
import re

folder = Path('/ip/tsmc/tsmc16adfp/tech/LVS/N16ADFP_LVS_Calibre/MAIN_DECK/CCI_FLOW')
deck = (folder / 'N16ADFP_LVS_Calibre').read_text()
cells = Path(__file__).with_name('box_cells.txt').read_text().splitlines()
assert len(set(cells)) == len(cells) == 136
deck = re.sub(r'^LVS BOX .*\n', '', deck, flags=re.M)
deck = re.sub(r'"(?:ntt_butterfly|lvs_top)"', '"ntt_accelerator"', deck)
deck = deck.replace('"lvs_top.gds"', '"routed.gds"').replace('"lvs_top.cdl"', '"source.cdl"')
deck = deck.replace('INCLUDE ./DFM/lod_measure.encrypt', f'INCLUDE "{folder}/DFM/lod_measure.encrypt"')
anchor = 'tvf::VERBATIM {\n'
deck = deck.replace(anchor, anchor + ''.join(f'LVS BOX "{cell}"\n' for cell in cells), 1)
if hashlib.sha256(deck.encode()).hexdigest() != 'a84955ac59b28119fa12adf142437d34c43db76fcfa39cb68c2a0935005280a4':
    raise ValueError('The generated BOX deck does not match the verified course deck')
Path('lvs_box.svrf').write_text(deck)
