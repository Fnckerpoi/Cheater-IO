"""Compile isolated host ABI fixtures; no Android runtime or device required."""
import pathlib
import re
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[1]
javac = sys.argv[1] if len(sys.argv) > 1 else "javac"
java = str(pathlib.Path(javac).with_name("java.exe" if javac.endswith(".exe") else "java"))


def put(root, name, body):
    path = root / (name.replace(".", "/") + ".java")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("package " + name.rsplit(".", 1)[0] + ";" + chr(10) + body, encoding="utf-8")


def fixture(root, modern):
    a, b, c, packet, send, file = ("Y3", "j4", "k4", "S", "t", "u") if modern else ("E3", "P3", "Q3", "Q", "u", "v")
    put(root, b + ".h", "public enum h { MARS_FOTA, LAUNCHER, AI_SUBTITLE, TELEPROMPTER }")
    put(root, b + ".A", "public enum A { r }")
    put(root, b + ".Q", "public class Q {}")
    put(root, a + ".b", "public enum b { NORMAL }")
    put(root, c + ".q", "public enum q { b }")
    put(root, c + ".p", "public interface p {}")
    put(root, a + ".C", "public class C { public String a; public boolean b(){ return false; } }")
    put(root, a + ".V", "public class V { public static void o(" + packet + " x){} }")
    put(root, a + "." + packet, "public class " + packet + " { public String b; public " + b + ".h c; public byte[] e; public kotlin.jvm.functions.Function2 k; public " + packet + "(byte[] p,String id,String device," + b + ".h biz," + b + ".Q opt,b priority,boolean one,boolean two," + c + ".p listener,kotlin.jvm.functions.Function2 cb){} }")
    put(root, a + ".u", "public class u implements " + c + ".p { static { if(System.nanoTime()!=0)throw new AssertionError(123); } public static volatile u h; public static java.util.List g(){return null;} public void " + send + "(" + packet + " p,kotlin.jvm.functions.Function2 cb){} public String " + file + "(java.io.File f,String peer," + c + ".q mode,String id){return null;} }")


def coreconnect_fixture(root, version, mixed_methods=False):
    base = "com.ffalconxr.mercury.coreconnect"
    if version == "1.0.36":
        mgr, pkt, queue, biz, files, device, send, send_file = "y", "y0", "b1", "wb", "xb", "i0", "v", "w"
        put(root, base + ".w", "public final class w {}")
        put(root, base + ".v0", "public final class v0 {}")
        put(root, "lc.h", "public enum h { OTHER }")
    elif version == "1.0.30":
        mgr, pkt, queue, biz, files, device, send, send_file = "w", "v0", "y0", "lc", "mc", "f0", "v", "w"
        put(root, "vb.h", "public enum h { OTHER }")
    else:
        mgr, pkt, queue, biz, files, device, send, send_file = "w", "v0", "y0", "vb", "wb", "g0", "u", "v"
        put(root, "lc.h", "public enum h { OTHER }")
    if mixed_methods:
        send, send_file = "u", "v"
    put(root, biz + ".h", "public enum h { MARS_FOTA, LAUNCHER, AI_SUBTITLE }")
    put(root, biz + ".a0", "public enum a0 { MESSAGE_SEND_FAILED }")
    put(root, biz + ".r0", "public class r0 {}")
    put(root, files + ".q", "public enum q { SmallCore }")
    put(root, files + ".p", "public interface p {}")
    put(root, base + ".b", "public enum b { NORMAL }")
    put(root, base + "." + device, f'public class {device} {{ public String a="peer"; public boolean b(){{return true;}} }}')
    put(root, base + "." + queue, f"public class {queue} {{ public static void s({pkt} packet){{}} }}")
    put(root, base + "." + pkt, f"""public class {pkt} {{
        public String b; public {biz}.h c; public byte[] e; public kotlin.jvm.functions.Function2 k;
        public {pkt}(byte[] payload, String id, String device, {biz}.h biz, {biz}.r0 option,
                  b priority, boolean first, boolean second, {files}.p listener, kotlin.jvm.functions.Function2 cb) {{
            b=device; c=biz; e=payload; k=cb;
        }}
    }}""")
    put(root, base + "." + mgr, f"""public class {mgr} implements {files}.p {{
        public static volatile {mgr} h = new {mgr}(); public {pkt} sent;
        public static java.util.List i() {{return java.util.Collections.singletonList(new {device}());}}
        public void {send}({pkt} packet, kotlin.jvm.functions.Function2 cb) {{sent=packet;}}
        public String {send_file}(java.io.File file, String peer, {files}.q mode, String id) {{return id;}}
    }}""")


cases = [
    ("105", ["1.0.5"], True), ("107", ["1.0.7"], True),
    ("120", ["1.0.20"], True), ("130", ["1.0.30"], True), ("136", ["1.0.36"], True),
    ("broken120", ["1.0.20"], False), ("broken130", ["1.0.30"], False), ("broken136", ["1.0.36"], False),
    ("mixed130", ["1.0.30"], False), ("mixed136", ["1.0.36"], False),
    ("ambiguous120", ["1.0.20", "1.0.5"], False), ("ambiguous136", ["1.0.36", "1.0.5"], False),
    ("partial107-with105", ["1.0.5"], False), ("unknown", [], False),
    ("ambiguous", ["1.0.5", "1.0.7"], False), ("partial107", [], False),
    ("broken107", ["1.0.7"], False), ("107-legacy-collision", ["1.0.7"], True),
]

with tempfile.TemporaryDirectory(prefix="host-symbols-") as temp:
    for label, versions, accepted in cases:
        root = pathlib.Path(temp) / label
        put(root, "kotlin.jvm.functions.Function2", "public interface Function2 {}")
        for version in versions:
            if version in ("1.0.20", "1.0.30", "1.0.36"):
                coreconnect_fixture(root, version, label in ("mixed130", "mixed136"))
            else:
                fixture(root, version == "1.0.7")
        if label in ("broken120", "broken130", "broken136"):
            device = "i0" if label == "broken136" else ("f0" if label == "broken130" else "g0")
            put(root, "com.ffalconxr.mercury.coreconnect." + device,
                f"public class {device} {{ public int a; public boolean b(){{return false;}} }}")
        if label == "107-legacy-collision":
            put(root, "E3.b", "public class b {}")
        if label in ("partial107", "partial107-with105"):
            put(root, "Y3.u", "public class u {}")
        if label == "broken107":
            put(root, "Y3.C", "public class C { public int a; public boolean b(){return false;} }")
        out = root / "classes"
        src = ROOT / "src/com/turboio/addon"
        sources = [*root.rglob("*.java"), src / "host/HostSymbols.java", src / "host/HostAbi.java",
                   src / "navigation/NavReflect.java", ROOT / "tests/HostSymbolsProbe.java"]
        subprocess.run([javac, "-encoding", "UTF-8", "-source", "8", "-target", "8", "-Xlint:-options", "-d", out, *sources], check=True)
        subprocess.run([java, "-cp", out, "com.turboio.addon.HostSymbolsProbe", versions[0] if accepted else "reject"], check=True)
        print(label + " OK", flush=True)

for name in ["NavGlasses", "OfficialOtaBridge", "OtaController", "NativeTransfer", "EntryProbe"]:
    text = next((ROOT / "src/com/turboio/addon").rglob(name + ".java")).read_text(encoding="utf-8")
    assert not re.search(r'NavReflect\.call\((?:manager(?:\(\))?|sdkManager),"[uv]",', text), name
    assert re.search(r'NavReflect\.call\((?:manager(?:\(\))?|sdkManager),(?:HostSymbols\.METHOD_SEND_PACKET|HostAbi\.send\(\)),', text), name
print("All five packet senders use mapped methods OK")
