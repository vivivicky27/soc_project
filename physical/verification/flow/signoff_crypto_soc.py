"""Export and verify the crypto_soc_top physical layout on a course ECS host."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import gzip
import hashlib
import os
from pathlib import Path
import re
import subprocess


FLOW = Path(__file__).resolve().parent
TECH = Path('/ip/tsmc/tsmc16adfp/tech')
TOP = 'crypto_soc_top'
DRC = TECH / 'DRC/N16ADFP_DRC_Calibre'
LVS = TECH / 'LVS/N16ADFP_LVS_Calibre/MAIN_DECK/CCI_FLOW/N16ADFP_LVS_Calibre'


def prepare_def(route_dir, work):
    source = (route_dir / 'routed.def').read_text()
    if not re.search(rf'^DESIGN {TOP} ;$', source, re.M):
        raise ValueError('Unexpected routed DEF top')
    units, = re.findall(r'^UNITS DISTANCE MICRONS (\d+) ;$', source, re.M)
    if int(units) != 2000:
        raise ValueError('Expected 2000 DEF units per micron')
    die = re.compile(r'^DIEAREA \( 0 0 \) \( (\d+) (\d+) \) ;$', re.M)
    match = die.search(source)
    if match is None:
        raise ValueError('Expected a rectangular die at the origin')
    width, height = map(int, match.groups())
    height = ((height + 191) // 192) * 192
    source = die.sub(f'DIEAREA ( 0 0 ) ( {width} {height} ) ;', source)
    rows = list(map(int, re.findall(r'^ROW \S+ \S+ (\d+) \d+ ', source, re.M)))
    left_edge = min(rows)
    endcaps = re.compile(
        r'^(- ENDCAP_\d+ BOUNDARY_)(LEFT|RIGHT|NCORNER|PCORNER)'
        r'(BWP20P90 \+ SOURCE DIST \+ FIXED \( (\d+) \d+ \) )(\w+)$', re.M,
    )

    def correct_endcap(match):
        prefix, master, placement, x, orient = match.groups()
        if master in {'LEFT', 'RIGHT'}:
            master = {'LEFT': 'RIGHT', 'RIGHT': 'LEFT'}[master]
        elif int(x) == left_edge:
            if orient not in {'N', 'FS'}:
                raise ValueError('Unexpected left corner orientation')
            orient = {'N': 'FN', 'FS': 'S'}[orient]
        return prefix + master + placement + orient

    source, count = endcaps.subn(correct_endcap, source)
    if count <= 4:
        raise ValueError('Missing fixed side and corner endcaps')
    (work / 'edges.def').write_text(source)
    (work / 'die_bbox.txt').write_text(f'0 0 {width // 2} {height // 2}\n')


def write_deck(directory, source, gds, report, *, module=False, fill=False):
    directory.mkdir()
    deck = source.read_bytes()
    deck = re.sub(
        rb'^(LAYOUT (?:PRIMARY|PATH|SYSTEM)|DRC (?:RESULTS DATABASE|SUMMARY REPORT)|VARIABLE VDD_TEXT)\b',
        rb'//\1', deck, flags=re.M,
    )
    deck = re.sub(rb'^//#DEFINE UseprBoundary\b', b'#DEFINE UseprBoundary', deck, flags=re.M)
    deck = re.sub(rb'^#DEFINE DUMMY_PRE_CHECK\b', b'//#DEFINE DUMMY_PRE_CHECK', deck, flags=re.M)
    if fill:
        deck = re.sub(rb'^([ \t]*)#DEFINE WITH_SEALRING\b', rb'\1//#DEFINE WITH_SEALRING', deck, flags=re.M)
    if module:
        deck = re.sub(rb'^#DEFINE FULL_CHIP\b', b'//#DEFINE FULL_CHIP', deck, flags=re.M)
    (directory / 'deck.svrf').write_bytes(deck)
    variables = '' if fill else 'VARIABLE VDD_TEXT "?VDD?"\n'
    report_file = f'{report}.sum' if fill else f'{report}.rep'
    (directory / 'run.svrf').write_text(
        f'LAYOUT SYSTEM GDSII\nLAYOUT PATH "{gds}"\nLAYOUT PRIMARY "{TOP}"\n'
        f'DRC RESULTS DATABASE "{report}.db"\nDRC SUMMARY REPORT "{report_file}"\n'
        f'{variables}INCLUDE "deck.svrf"\n'
    )


def run(command, directory, log, env):
    with (directory / log).open('w') as output:
        subprocess.run(command, cwd=directory, env=env, stdout=output, stderr=subprocess.STDOUT, check=True)


def check_drc(directory, deck, env, *, report=True):
    run(['calibre', '-drc', '-hier', '-64', '-turbo', '2', '-hyper', deck], directory, 'calibre.log', env)
    if not report:
        return True
    text = (directory / 'DRC.rep').read_text()
    rules = re.search(r'^TOTAL DRC RuleChecks Executed:\s+(\d+)', text, re.M)
    result = re.search(r'^TOTAL DRC Results Generated:\s+(\d+)', text, re.M)
    if rules is None or int(rules[1]) == 0 or result is None:
        raise ValueError(f'Missing Calibre checks or result count in {directory}/DRC.rep')
    print(f'{directory.name} DRC: {result[1]} findings from {rules[1]} rules', flush=True)
    return result[1] == '0'


def check_innovus(work):
    checks = {'innovus_drc.rpt': 'No DRC violations were found',
              'tieoffs.rpt': 'Verification Complete : 0 Viols.  0 Wrngs.'}
    for report in ('signals_routed', 'pg_routed', 'pg_wells', 'sram_signals'):
        checks[f'{report}.rpt'] = 'Found no problems or warnings.'
    failed = [name for name, message in checks.items() if message not in (work / name).read_text()]
    if '**ERROR' in (work / 'tieoffs.rpt').read_text():
        failed.append('tieoffs.rpt configuration')
    placement = (work / 'placement.rpt').read_text()
    placement_findings = re.search(r'^[A-Za-z][^:\n]*:[ \t]*[1-9]\d*[ \t]*$', placement, re.M)
    if placement_findings or not re.search(r'Unplaced\s*=\s*0\b', placement):
        failed.append('placement.rpt')
    full_hold = (work / 'hold_full_clock.rpt').read_text()
    latencies = re.findall(r'^\s+Src Latency:\+\s+(-?\d+\.\d+)\s+(-?\d+\.\d+)', full_hold, re.M)
    if not latencies or any(abs(float(value)) > 0.001 for pair in latencies for value in pair):
        failed.append('hold_full_clock.rpt source latency')
    for mode, suffix in (('setup', ''), ('hold', '_hold')):
        summary = work / mode / f'{TOP}_postRoute{suffix}.summary.gz'
        with gzip.open(summary, 'rt') as report:
            text = report.read()
        if not re.search(r'Violating Paths:\s*\|\s*0\s*\|', text):
            failed.append(str(summary.relative_to(work)))
        if mode == 'setup':
            for rule in ('max_cap', 'max_tran'):
                if not re.search(rf'\|\s*{rule}\s*\|\s*0 \(0\)\s*\|', text):
                    failed.append(rule)
    if failed:
        print(f'Innovus filled-layout checks with findings: {", ".join(failed)}', flush=True)
    return not failed


def verify_filled_layout(work, env):
    dummy = TECH / 'DUMMY/N16ADFP_Dummy_Calibre'
    with ThreadPoolExecutor(max_workers=2) as workers:
        jobs = []
        for stage in ('BEOL', 'FEOL'):
            directory = work / f'dummy_{stage}'
            name = f'Dummy_{stage}_CalibreYE_16nm_ADFP_FFP.10a.encrypt'
            write_deck(directory, dummy / stage / name, work / 'filled_cells.gds', stage, fill=True)
            jobs.append(workers.submit(check_drc, directory, 'run.svrf', env, report=False))
        for job in jobs:
            job.result()
    run(['calibredrv', '-64', str(FLOW / 'merge_crypto_soc_fill.tcl')], work, 'merge.log', env)
    artifacts = ('filled_cells.v', 'filled_cells_pg.v', 'filled_cells.def', 'chip.gds', 'module.gds')
    (work / 'artifacts.sha256').write_text(''.join(
        f'{hashlib.sha256((work / name).read_bytes()).hexdigest()}  {name}\n' for name in artifacts
    ))

    success = check_innovus(work)
    logic = DRC / 'LOGIC_TopMr_DRC/N16ADFP_DRC_Calibre_11M.11_1a.encrypt'
    with ThreadPoolExecutor(max_workers=2) as workers:
        jobs = []
        for scope in ('module', 'chip'):
            directory = work / scope
            write_deck(directory, logic, work / f'{scope}.gds', 'DRC', module=scope == 'module')
            jobs.append(workers.submit(check_drc, directory, 'run.svrf', env))
        for job in jobs:
            success = job.result() and success

    antenna = work / 'antenna'
    antenna.mkdir()
    deck = (DRC / 'ANTENNA_DRC/N16ADFP_DRC_Calibre_11M_ANT.11_1a.encrypt').read_bytes()
    deck = deck.replace(b'"GDSFILENAME"', b'"../chip.gds"').replace(b'"TOPCELLNAME"', f'"{TOP}"'.encode())
    (antenna / 'antenna.svrf').write_bytes(deck)
    success = check_drc(antenna, 'antenna.svrf', env) and success

    for scope in ('module', 'chip'):
        directory = work / f'box_{scope}'
        directory.mkdir()
        run(['bash', str(FLOW / 'box_verify.sh'), str(LVS), str(FLOW / 'make_box_source.py'),
             str(work / f'{scope}.gds'), str(work / 'filled_cells_pg.v'), TOP], directory, 'wrapper.log', env)
        text = (directory / 'lvs.rep').read_text()
        correct = re.search(rf'^\s+CORRECT\s+{TOP}\s+{TOP}\s*$', text, re.M) is not None
        text = (directory / 'calibre_erc.sum').read_text()
        rules = re.search(r'^TOTAL ERC RuleChecks Executed:\s+(\d+)', text, re.M)
        erc = re.search(r'^TOTAL ERC RuleCheck Results Generated:\s+(\d+)', text, re.M)
        if rules is None or int(rules[1]) == 0 or erc is None:
            raise ValueError(f'Missing Calibre ERC checks or result count in {directory}/calibre_erc.sum')
        comparison = 'CORRECT' if correct else 'comparison failed'
        print(f'{scope} BOX LVS: {comparison}, ERC: {erc[1]} findings from {rules[1]} rules', flush=True)
        success = correct and erc[1] == '0' and success
    return 0 if success else 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('route_dir', type=Path, nargs='?')
    parser.add_argument('signoff_dir', type=Path, nargs='?')
    parser.add_argument('--filled', type=Path, help='verify an existing filled Innovus export and its reports')
    args = parser.parse_args()
    env = os.environ.copy()
    env.pop('MGC_FDI_OA_VERSION', None)
    if args.filled is not None:
        if args.route_dir is not None or args.signoff_dir is not None:
            parser.error('--filled cannot be combined with the export directories')
        return verify_filled_layout(args.filled.resolve(), env)
    if args.route_dir is None or args.signoff_dir is None:
        parser.error('supply route_dir and signoff_dir, or use --filled')
    route_dir = args.route_dir.resolve()
    work = args.signoff_dir.resolve()
    work.mkdir(parents=True, exist_ok=True)
    if any(work.iterdir()):
        raise ValueError(f'Use an empty signoff directory: {work}')
    env['SOC_ROUTE_DIR'] = str(route_dir)
    prepare_def(route_dir, work)
    run(['innovus', '-stylus', '-no_gui', '-batch', '-files', str(FLOW / 'export_crypto_soc.tcl'),
         '-log', 'export'], work, 'export.console.log', env)
    return verify_filled_layout(work, env)


if __name__ == '__main__':
    raise SystemExit(main())
