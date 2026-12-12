"""Rebind the SRAM BOX instance from its original named Verilog connections."""

import re
import sys
from itertools import zip_longest
from pathlib import Path

CELL = "TS1N16ADFPCLLLVTA512X45M4SWSHOD"
SRAM_INSTANCE = re.compile(rf"\b{CELL}\s+u_sram\s*\((.*?)\)\s*;", re.S)
CDL_INSTANCE = re.compile(rf"^Xu_sram\s+{CELL}\s+\$PINS[^\n]*(?:\n\+[^\n]*)*", re.M)
VECTOR = re.compile(r"^\s*(?:input|output|inout|wire)\s+\[(\d+):(\d+)\]\s+(\w+)\s*;", re.M)
SUPPLIES = {"VDD", "VSS", "VDDM"}
REVERSED_BUSES = {"A", "BWEB", "D", "Q"}


def vectors(text):
    widths = {}
    for left, right, name in VECTOR.findall(text):
        first, last = int(left), int(right)
        step = 1 if last > first else -1
        widths[name] = range(first, last + step, step)
    return widths


def verilog_bindings(text, model_ports):
    body, = SRAM_INSTANCE.findall(text)
    parts = list(re.finditer(r"\.(\w+)\s*\(([^()]*)\)", body))
    if re.sub(r"[\s,]+", "", re.sub(r"\.\w+\s*\([^()]*\)", "", body)):
        raise ValueError("Unsupported SRAM instance syntax")
    wire_ranges = vectors(text)
    result = {}
    for part in parts:
        port, expression = part.groups()
        tokens = expression.strip().removeprefix("{").removesuffix("}").split(",")
        nets = []
        for token in tokens:
            token = token.strip()
            if not re.fullmatch(r"\w+(?:\[\d+\])?", token):
                raise ValueError(f"Unsupported connection {port}={token}")
            if token in wire_ranges:
                nets.extend(f"{token}[{bit}]" for bit in wire_ranges[token])
            else:
                nets.append(token)
        pins = [f"{port}[{bit}]" for bit in model_ports[port]] if port in model_ports else [port]
        for pin, net in zip_longest(pins, nets):
            if pin is None or net is None or pin in result:
                raise ValueError(f"Width mismatch or duplicate for SRAM port {port}")
            result[pin] = net
    return result


def main():
    lvsvg, logical, model, spice, original, output = map(Path, sys.argv[1:])
    model_text = model.read_text()
    model_body = re.search(rf"^module {CELL}\b(.*?)^endmodule\b", model_text, re.M | re.S)[1]
    model_ports = vectors(model_body.split("//=== Internal Signals", 1)[0])
    expected = verilog_bindings(lvsvg.read_text(), model_ports)
    logical_bindings = verilog_bindings(logical.read_text(), model_ports)
    if logical_bindings != {pin: value for pin, value in expected.items() if pin not in SUPPLIES}:
        raise ValueError("The logical and PG Verilog bindings differ")

    interface = re.search(
        rf"^\.SUBCKT\s+{CELL}\s+([^\n]+(?:\n\+[^\n]*)*)", spice.read_text(), re.M
    )[1]
    formals = re.sub(r"\n\+", " ", interface).split()
    text = original.read_text()
    match, = CDL_INSTANCE.finditer(text)
    instance = match[0]
    actual_pairs = re.findall(r"([^\s=]+)=([^\s]+)", instance)
    old = dict(actual_pairs)
    if len(old) != len(actual_pairs) or old.keys() != expected.keys():
        raise ValueError("The original CDL has missing or duplicate connected pins")
    if len(formals) != len(set(formals)) or set(formals) != old.keys() | {"PUDELAY"}:
        raise ValueError("Unexpected SRAM interface or omitted pin")
    serialized = {pin: n for n, (pin, _) in enumerate(actual_pairs, 1)}
    changes = 0
    for pin, value in old.items():
        if value == expected[pin]:
            continue
        match_pin = re.fullmatch(r"(\w+)\[(\d+)\]", pin)
        if match_pin is None or match_pin[1] not in REVERSED_BUSES:
            raise ValueError(f"Unexpected change to {pin}")
        bus, bit = match_pin[1], int(match_pin[2])
        opposite = model_ports[bus][0] + model_ports[bus][-1] - bit
        if value != expected[f"{bus}[{opposite}]"]:
            raise ValueError(f"{pin} differs by more than bus order")
        changes += 1

    corrected = re.sub(r"([^\s=]+)=([^\s]+)", lambda m: f"{m[1]}={expected[m[1]]}", instance)
    output.write_text(text[:match.start()] + corrected + text[match.end():])
    with output.with_name("sram_pin_order.tsv").open("w") as report:
        print("formal_position\tpin\toriginal_actual_position\toriginal_cdl\tverilog", file=report)
        for position, pin in enumerate(formals, 1):
            print(position, pin, serialized.get(pin, "-"), old.get(pin, "-"),
                  expected.get(pin, "-"), sep="\t", file=report)
    print(f"Verified {len(formals)} formals, {len(old)} connected pins, {changes} corrected bindings.")


if __name__ == "__main__":
    main()
