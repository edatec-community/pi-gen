#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""Compile a panel-mipi-dbi text command sequence into Linux DRM firmware (.bin).

Format matches Linux kernel drivers/gpu/drm/tiny/panel-mipi-dbi.c (version 1):
  - 15-byte magic: b"MIPI DBI" + 7 zero bytes
  - 1-byte version: 0x01
  - Repeated command records:
      * command <cmd> [p1 p2 ...]: <cmd> <num_params> <p1> <p2> ...
      * delay <ms>:
          0 <ms <= 255:    0x00 0x01 <ms>
          255 < ms <= 65535: 0x00 0x02 <ms_hi> <ms_lo>
"""

import sys
from pathlib import Path

MAGIC = b"MIPI DBI\x00\x00\x00\x00\x00\x00\x00"
FORMAT_VERSION = 1
MIPI_DCS_NOP = 0x00


def parse_byte(token: str, lineno: int) -> int:
    val = int(token, 0)
    if not (0 <= val <= 0xFF):
        raise ValueError(f"Line {lineno}: byte out of range (0..255): {token}")
    return val


def compile_panel_txt(src: Path) -> bytes:
    out = bytearray(MAGIC)
    out.append(FORMAT_VERSION)

    for lineno, raw_line in enumerate(src.read_text(encoding="utf-8").splitlines(), start=1):
        line = raw_line.split("#", 1)[0].strip()
        if not line:
            continue

        parts = line.split()
        keyword = parts[0].lower()

        if keyword == "command":
            if len(parts) < 2:
                raise ValueError(f"Line {lineno}: 'command' requires at least a command byte")
            cmd = parse_byte(parts[1], lineno)
            params = [parse_byte(tok, lineno) for tok in parts[2:]]
            if len(params) > 0xFF:
                raise ValueError(f"Line {lineno}: too many parameters ({len(params)} > 255)")
            out.append(cmd)
            out.append(len(params))
            out.extend(params)
        elif keyword == "delay":
            if len(parts) != 2:
                raise ValueError(f"Line {lineno}: 'delay' requires exactly one millisecond value")
            ms = int(parts[1], 0)
            if ms < 0 or ms > 0xFFFF:
                raise ValueError(f"Line {lineno}: delay out of range (0..65535): {parts[1]}")
            if ms <= 0xFF:
                out.extend((MIPI_DCS_NOP, 1, ms))
            else:
                out.extend((MIPI_DCS_NOP, 2, (ms >> 8) & 0xFF, ms & 0xFF))
        else:
            raise ValueError(f"Line {lineno}: unknown directive '{parts[0]}'")

    return bytes(out)


def main() -> int:
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <output.bin> <input.txt>", file=sys.stderr)
        return 1

    dst = Path(sys.argv[1])
    src = Path(sys.argv[2])
    blob = compile_panel_txt(src)
    dst.write_bytes(blob)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
