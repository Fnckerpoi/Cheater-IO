import hashlib,io,json,zipfile
from dataclasses import dataclass
from pathlib import Path
R3_BYTES=11539869; R3_SHA256="33f7d1a94fa42e62c779cdd28a72564090d1a62f7b4e694d7b64bc1941b43bd1"; MAX_SLICE=51200
@dataclass(frozen=True)
class Frame:
    frame_type:int
    json:dict
    binary:bytes=b""
def load_archive(path):
    raw=Path(path).read_bytes()
    if len(raw)!=R3_BYTES or hashlib.sha256(raw).hexdigest()!=R3_SHA256: raise ValueError("T10822 R3 archive digest mismatch")
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        rows=json.loads(z.read("OtaFileInfo.json")); data={}
        if len(rows)!=23 or len(z.namelist())!=24: raise ValueError("unexpected manifest")
        for row in rows:
            b=z.read(row["Name"])
            if len(b)!=row["Size"] or hashlib.md5(b).hexdigest()!=row["Md5"]: raise ValueError("manifest mismatch: "+row["Name"])
            data[row["Name"]]=b
        return data
def build_plan(path,chunk_size=MAX_SLICE):
    if not 1<=chunk_size<=MAX_SLICE: raise ValueError("invalid chunk size")
    data=load_archive(path); frames=[Frame(4,{"Mode":2}),Frame(5,{"OtaVersion":"Strix OS 1.0.8.22"}),Frame(6,{"files":[{"Name":n,"Size":len(b),"Md5":hashlib.md5(b).hexdigest()} for n,b in data.items()]})]
    for n,b in data.items():
        for start in range(0,len(b),chunk_size): frames.append(Frame(7,{"Name":n,"Start":start,"Size":len(b[start:start+chunk_size])},b[start:start+chunk_size]))
    return frames