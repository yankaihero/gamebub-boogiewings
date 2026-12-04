@echo off
chcp 65001 >nul
set "MRA_DIR=%~dp0"
set "MRA_BAT=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$s = [IO.File]::ReadAllText($env:MRA_BAT, [Text.Encoding]::UTF8); $i = $s.LastIndexOf(\"/*CS_START*/\"); Add-Type -TypeDefinition $s.Substring($i) -ReferencedAssemblies System.Xml,System.IO.Compression,System.IO.Compression.FileSystem; [MraBuilder]::Run($env:MRA_DIR)"
pause
exit /b
/*CS_START*/
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Text.RegularExpressions;
using System.Xml;

public class MraBuilder {
 class LaneInfo { public char Ch; public int Lane; }
 class InterleavePart { public byte[] Data; public int[] Lanes; }

 static uint[] CrcTable = InitCrc();
 static uint[] InitCrc() {
     uint[] t = new uint[256];
     for (uint i = 0; i < 256; i++) {
         uint c = i;
         for (int k = 0; k < 8; k++) c = ((c & 1) != 0) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
         t[i] = c;
     }
     return t;
 }
 static string CalcCrc(byte[] data) {
     uint c = 0xFFFFFFFFu;
     for (int i = 0; i < data.Length; i++) c = CrcTable[(c ^ data[i]) & 0xFF] ^ (c >> 8);
     return (c ^ 0xFFFFFFFFu).ToString("x8");
 }
 static int ParseNum(string s) {
     if (string.IsNullOrWhiteSpace(s)) return 0;
     s = s.Trim();
     if (s.StartsWith("0x", StringComparison.OrdinalIgnoreCase)) return Convert.ToInt32(s.Substring(2), 16);
     return int.Parse(s);
 }
 static byte[] GetPart(XmlElement el, Dictionary<string, byte[]> byName, Dictionary<string, byte[]> byCrc, out string err) {
     err = null;
     string name = el.GetAttribute("name");
     string crc = el.GetAttribute("crc");
     byte[] data = null;
     if (!string.IsNullOrEmpty(crc) && byCrc.TryGetValue(crc.Trim().ToLowerInvariant(), out data)) {
     } else if (!string.IsNullOrEmpty(name) && byName.TryGetValue(Path.GetFileName(name.Trim()).ToLowerInvariant(), out data)) {
     } else if (string.IsNullOrEmpty(name) && string.IsNullOrEmpty(crc)) {
         string hex = Regex.Replace(el.InnerText ?? "", "[^0-9a-fA-F]", "");
         if (hex.Length > 0) {
             data = new byte[hex.Length / 2];
             for (int i = 0; i < data.Length; i++) data[i] = Convert.ToByte(hex.Substring(i * 2, 2), 16);
         }
     }
     if (data == null) {
         err = "Missing ROM part: name=" + name + " crc=" + crc;
         return null;
     }
     int off = ParseNum(el.GetAttribute("offset"));
     string lenAttr = el.GetAttribute("length");
     int len = !string.IsNullOrEmpty(lenAttr) ? ParseNum(lenAttr) : (data.Length - off);
     if (off > 0 || len < data.Length) {
         byte[] slice = new byte[len];
         Buffer.BlockCopy(data, off, slice, 0, Math.Min(len, data.Length - off));
         data = slice;
     }
     string repAttr = el.GetAttribute("repeat");
     int rep = !string.IsNullOrEmpty(repAttr) ? ParseNum(repAttr) : 1;
     if (rep > 1) {
         int total = data.Length * rep;
         byte[] full = new byte[total];
         Buffer.BlockCopy(data, 0, full, 0, data.Length);
         int filled = data.Length;
         while (filled < total) {
             int chunk = Math.Min(filled, total - filled);
             Buffer.BlockCopy(full, 0, full, filled, chunk);
             filled += chunk;
         }
         data = full;
     }
     return data;
 }
 public static void Run(string dir) {
     string outDir = Path.Combine(dir, "output");
     Directory.CreateDirectory(outDir);
     string[] mras = Directory.GetFiles(dir, "*.mra");
     Array.Sort(mras, StringComparer.OrdinalIgnoreCase);
     if (mras.Length == 0) {
         Console.ForegroundColor = ConsoleColor.Red;
         Console.WriteLine("[ERROR] No .mra files found in " + dir);
         Console.ResetColor();
         return;
     }
     int ok = 0;
     foreach (string mraPath in mras) {
         string mraName = Path.GetFileName(mraPath);
         Console.ForegroundColor = ConsoleColor.Cyan;
         Console.WriteLine("\n[Building] " + mraName + " ...");
         Console.ResetColor();
         XmlDocument doc = new XmlDocument();
         doc.Load(mraPath);
         XmlElement romNode = null;
         foreach (XmlNode n in doc.DocumentElement.ChildNodes) {
             XmlElement el = n as XmlElement;
             if (el != null && el.Name == "rom") {
                 string idx = el.GetAttribute("index");
                 if (string.IsNullOrEmpty(idx) || idx == "0") { romNode = el; break; }
             }
         }
         if (romNode == null) { Console.WriteLine("  [SKIP] No rom index=0"); continue; }

         var byName = new Dictionary<string, byte[]>();
         var byCrc = new Dictionary<string, byte[]>();
         var zipPaths = new List<string>();
         string zipAttr = romNode.GetAttribute("zip");
         if (!string.IsNullOrEmpty(zipAttr)) {
             foreach (string z in zipAttr.Split(new char[] { (char)44 }, StringSplitOptions.RemoveEmptyEntries)) {
                 string zp = Path.Combine(dir, z.Trim());
                 if (File.Exists(zp)) zipPaths.Add(zp);
             }
         }
         foreach (string zp in Directory.GetFiles(dir, "*.zip")) {
             if (!zipPaths.Contains(zp)) zipPaths.Add(zp);
         }
         foreach (string zp in zipPaths) {
             try {
                 using (ZipArchive za = ZipFile.OpenRead(zp)) {
                     foreach (ZipArchiveEntry e in za.Entries) {
                         if (e.Length == 0) continue;
                         using (MemoryStream ms = new MemoryStream())
                         using (Stream s = e.Open()) {
                             s.CopyTo(ms);
                             byte[] b = ms.ToArray();
                             string fn = Path.GetFileName(e.Name).ToLowerInvariant();
                             if (!byName.ContainsKey(fn)) byName[fn] = b;
                             string c = CalcCrc(b);
                             if (!byCrc.ContainsKey(c)) byCrc[c] = b;
                         }
                     }
                 }
             } catch {}
         }

         using (MemoryStream outMs = new MemoryStream()) {
             bool failed = false;
             foreach (XmlNode n in romNode.ChildNodes) {
                 XmlElement el = n as XmlElement;
                 if (el == null) continue;
                 if (el.Name == "part") {
                     string err;
                     byte[] b = GetPart(el, byName, byCrc, out err);
                     if (b == null) {
                         Console.ForegroundColor = ConsoleColor.Red;
                         Console.WriteLine("  [ERROR] " + err + " (check " + zipAttr + ")");
                         Console.ResetColor();
                         failed = true; break;
                     }
                     outMs.Write(b, 0, b.Length);
                 } else if (el.Name == "interleave") {
                     int width = int.Parse(el.GetAttribute("output")) / 8;
                     var parts = new List<InterleavePart>();
                     foreach (XmlNode cn in el.ChildNodes) {
                         XmlElement cp = cn as XmlElement;
                         if (cp == null || cp.Name != "part") continue;
                         string err;
                         byte[] b = GetPart(cp, byName, byCrc, out err);
                         if (b == null) {
                             Console.ForegroundColor = ConsoleColor.Red;
                             Console.WriteLine("  [ERROR] " + err + " (check " + zipAttr + ")");
                             Console.ResetColor();
                             failed = true; break;
                         }
                         string map = cp.GetAttribute("map").Trim();
                         var laneList = new List<LaneInfo>();
                         for (int i = 0; i < map.Length; i++) {
                             if (map[i] != 48) laneList.Add(new LaneInfo { Ch = map[i], Lane = map.Length - 1 - i });
                         }
                         laneList.Sort((a, b2) => a.Ch.CompareTo(b2.Ch));
                         int[] lanes = new int[laneList.Count];
                         for (int i = 0; i < laneList.Count; i++) lanes[i] = laneList[i].Lane;
                         parts.Add(new InterleavePart { Data = b, Lanes = lanes });
                     }
                     if (failed || parts.Count == 0) break;
                     int words = parts[0].Data.Length / parts[0].Lanes.Length;
                     byte[] buf = new byte[words * width];
                     foreach (var pt in parts) {
                         int k = pt.Lanes.Length;
                         for (int w = 0; w < words; w++) {
                             for (int j = 0; j < k; j++) {
                                 buf[w * width + pt.Lanes[j]] = pt.Data[w * k + j];
                             }
                         }
                     }
                     if (el.GetAttribute("endian") == "big") {
                         for (int i = 0; i + 1 < buf.Length; i += 2) {
                             byte t = buf[i]; buf[i] = buf[i + 1]; buf[i + 1] = t;
                         }
                     }
                     outMs.Write(buf, 0, buf.Length);
                 } else if (el.Name == "patch") {
                     int pOff = ParseNum(el.GetAttribute("offset"));
                     string hex = Regex.Replace(el.InnerText ?? "", "[^0-9a-fA-F]", "");
                     byte[] cur = outMs.ToArray();
                     for (int i = 0; i < hex.Length / 2; i++) {
                         if (pOff + i < cur.Length) cur[pOff + i] = Convert.ToByte(hex.Substring(i * 2, 2), 16);
                     }
                     outMs.SetLength(0);
                     outMs.Write(cur, 0, cur.Length);
                 }
             }
             if (!failed && outMs.Length > 0) {
                 string baseName = Path.GetFileNameWithoutExtension(mraPath);
                 string romPath = Path.Combine(outDir, baseName + ".rom");
                 File.WriteAllBytes(romPath, outMs.ToArray());
                 Console.ForegroundColor = ConsoleColor.Green;
                 Console.WriteLine("  [OK] -> output\\" + baseName + ".rom (" + outMs.Length + " bytes)");
                 Console.ResetColor();
                 ok++;
             }
         }
     }
     Console.ForegroundColor = ConsoleColor.Green;
     Console.WriteLine("\nDone! Generated " + ok + " ROM(s) in \\output\\");
     Console.ResetColor();
 }
}
