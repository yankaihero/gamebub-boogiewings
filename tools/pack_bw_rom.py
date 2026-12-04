import sys, zipfile, pathlib
import xml.etree.ElementTree as ET

mra_path = pathlib.Path("releases/Boogie Wings (Euro v1.5, 92.12.07).mra")
rom_dir  = pathlib.Path("/mnt/c/boogiewings_core_ready/rom")
out_path = rom_dir / "boogwing.rom"

if len(sys.argv) > 1:
    zip_path = pathlib.Path(sys.argv[1])
else:
    zips = sorted(rom_dir.glob("*.zip"))
    if not zips:
        sys.exit(f"ERROR: 未在 {rom_dir} 找到任何 .zip 文件，请先将 boogwing.zip 放进去。")
    zip_path = next((z for z in zips if "boog" in z.name.lower()), zips[0])

print(f"MRA : {mra_path}")
print(f"ZIP : {zip_path}")

tree = ET.parse(mra_path)
rom_node = next((r for r in tree.getroot().findall("rom") if r.attrib.get("index", "0") == "0"), None)
if rom_node is None:
    sys.exit("ERROR: MRA 中未找到 <rom index='0'>")

with zipfile.ZipFile(zip_path, "r") as zf:
    by_name = {pathlib.PurePosixPath(i.filename).name.lower(): i.filename for i in zf.infolist() if not i.is_dir()}
    by_crc  = {f"{i.CRC:08x}": i.filename for i in zf.infolist() if not i.is_dir()}

    def read_part(elem) -> bytes:
        name = elem.attrib.get("name")
        if not name:
            raw = bytes.fromhex("".join((elem.text or "").split()))
        else:
            crc = elem.attrib.get("crc", "").lower().zfill(8) if elem.attrib.get("crc") else ""
            target = by_name.get(name.lower()) or (by_crc.get(crc) if crc else None)
            if not target:
                print(f"\nERROR: 压缩包缺少文件 '{name}' (CRC: {crc or 'N/A'})")
                print("当前压缩包文件列表:", sorted(by_name.keys()))
                sys.exit(1)
            raw = zf.read(target)
        off = int(elem.attrib["offset"], 0) if "offset" in elem.attrib else 0
        ln  = int(elem.attrib["length"], 0) if "length" in elem.attrib else len(raw) - off
        raw = raw[off : off + ln]
        rep = int(elem.attrib.get("repeat", "1"), 0)
        return raw * rep

    out = bytearray()
    for elem in rom_node:
        if elem.tag == "part":
            data = read_part(elem)
            start_off = len(out)
            out.extend(data)
            label = elem.attrib.get("name", "<inline>")
            print(f"  + part       {label:<16} {len(data):>8} bytes  (0x{start_off:07X})")
        elif elem.tag == "interleave":
            stride = int(elem.attrib.get("output", "16")) // 8
            parts = list(elem.findall("part"))
            parsed = []
            max_groups = 0
            for p in parts:
                raw = read_part(p)
                mp = p.attrib["map"].zfill(stride)
                digits = [(j, int(c, 16)) for j, c in enumerate(mp[::-1]) if c != "0"]
                chunk_sz = max(d for _, d in digits)
                groups = len(raw) // chunk_sz
                max_groups = max(max_groups, groups)
                parsed.append((p.attrib.get("name", "<inline>"), mp, raw, digits, chunk_sz, groups))
            buf = bytearray(max_groups * stride)
            for _, _, raw, digits, chunk_sz, groups in parsed:
                for j, d in digits:
                    buf[j : groups * stride : stride] = raw[d - 1 : groups * chunk_sz : chunk_sz]
            start_off = len(out)
            out.extend(buf)
            names = "+".join(f"{x[0]}({x[1]})" for x in parsed)
            print(f"  + interleave {names:<32} {len(buf):>8} bytes  (0x{start_off:07X})")

out_path.write_bytes(out)
expected = 0x1230000
print(f"\n输出文件: {out_path}")
print(f"实际大小: {len(out)} bytes (0x{len(out):X})")
if len(out) == expected:
    print("校验通过 [PASS]：可直接拷贝到掌机 SD 卡加载！")
else:
    print(f"警告 [FAIL]：期望 {expected} bytes (0x{expected:X})，请把上方日志贴给我核对。")
