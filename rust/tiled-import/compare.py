import argparse
import base64
import gzip
import json
import math
import os
from pathlib import Path
import random
import struct
import subprocess
import sys
import time
import zlib

parser = argparse.ArgumentParser(description="Run LoomGame admission mutations against both Tiled readers.")
parser.add_argument("out", type=Path)
parser.add_argument("--iterations",type=int,default=20000)
parser.add_argument("--seconds",type=int)
parser.add_argument("--first",type=int,default=0)
parser.add_argument("--save-inputs",type=Path)
parser.add_argument("--replay",type=Path)
args = parser.parse_args()
out = args.out.resolve()
pkg = Path(__file__).resolve().parent
suffix = ".exe" if os.name=="nt" else ""
swift = out/("swift-reference"+suffix)
rust = out/"target/release/examples"/("tiled_compare"+suffix)
border = out/("swift-border"+suffix)
if not args.replay:
    subprocess.run(["cargo","build","-j","6","--release","--manifest-path",pkg/"Cargo.toml","--example","tiled_compare","--target-dir",out/"target"],check=True)
else:
    rust = out/("rust-reference"+suffix)
archive = gzip.open(args.save_inputs,"wb") if args.save_inputs else None
compared = accepted = damaged_texts = 0

def is_damaged_text(part):
    try:
        return b"\0" not in part and not part.decode()
    except UnicodeDecodeError:
        return True

def refuses_damaged_text(row,actual):
    return sys.platform=="darwin" and actual.endswith(b"is not valid JSON") and any(is_damaged_text(base64.b64decode(part)) for part in row.split())

def compare(rows):
    global compared,accepted,damaged_texts
    data = b"\n".join(rows)+b"\n"
    if archive:
        archive.write(data)
    try:
        reference = subprocess.check_output([swift],input=data).splitlines()
        candidate = subprocess.check_output([rust],input=data)
        through = subprocess.check_output([border],input=data).splitlines()
    except subprocess.CalledProcessError:
        (out/"failed-batch.txt").write_bytes(data)
        raise
    if len(through)!=len(reference):
        raise RuntimeError("incomplete batch through the border")
    for row,expected,actual in zip(rows,reference,through):
        if expected!=actual and not refuses_damaged_text(row,base64.b64decode(actual)):
            (out/"difference.txt").write_bytes(row+b"\n")
            (out/"swift.bytes").write_bytes(base64.b64decode(expected))
            (out/"border.bytes").write_bytes(base64.b64decode(actual))
            raise SystemExit(f"through the border differs after {compared} comparisons, saved in {out}")
    if len(reference)!=len(rows):
        raise RuntimeError("incomplete Swift batch")
    offset = 0
    for row,expected in zip(rows,reference):
        size, = struct.unpack_from("<Q",candidate,offset)
        offset += 8
        actual = candidate[offset:offset+size]
        expected = base64.b64decode(expected,validate=True)
        if actual!=expected and len(actual)==size and refuses_damaged_text(row,actual):
            damaged_texts += 1
        elif actual!=expected or len(actual)!=size:
            (out/"difference.txt").write_bytes(row+b"\n")
            (out/"swift.bytes").write_bytes(expected)
            (out/"rust.bytes").write_bytes(actual)
            i = next((i for i,(x,y) in enumerate(zip(actual,expected)) if x!=y),min(len(actual),len(expected)))
            raise SystemExit(f"comparison {compared} differs at byte {i}, saved in {out}")
        offset += size
        compared += 1
        accepted += actual[0]
    if offset!=len(candidate):
        raise RuntimeError("extra Rust output")

def fixtures():
    def encoded(value):
        return base64.b64encode(json.dumps(value,ensure_ascii=False).encode())
    def tilemap(**fields):
        return encoded(dict(width=2,height=1,tilewidth=16,tileheight=16,**fields))
    for raw in (b"",b"{}",b"[]",b"null",b'{"width":true}',b'{"a":1,}',b'{"width":1,"height":1,"tilewidth":1,"tileheight":1}'):
        yield base64.b64encode(raw)
    for token in (b"-9223372036854775808.5e-92233720368547758088", b"-NaN", b"NaN", b"-11e3002", b"1e309", b"-1e99999", b"-1e309"):
        yield base64.b64encode(b'{"width":1,"data":[' + token + b']}')
    yield tilemap()
    for key in ("compression","parallaxx","opacity","visible","data","properties","name"):
        for value in (None,1.5,"true","x",[],{},[0,1]):
            layer = dict(type="tilelayer",data=[0,1])
            layer[key] = value
            yield tilemap(layers=[layer])
    layer = dict(type="tilelayer",data=[2,0x80000001],properties={"collides":False})
    for _ in range(10):
        yield tilemap(layers=[layer])
        layer = dict(type="group",name="g",opacity=0.75,offsetx=3.125,layers=[layer])
    for compression,raw in [("",bytes(range(8))),("gzip",gzip.compress(bytes(range(8)))),("zlib",zlib.compress(bytes(range(8)))),("zstd",bytes.fromhex("28b52ffd2008410000")+bytes(range(8)))]:
        for length in range(len(raw)+1):
            yield tilemap(layers=[dict(type="tilelayer",encoding="base64",compression=compression,data=base64.b64encode(raw[:length]).decode())])
    for path in ("../tiles/a.tsj","a.tsj","./../tiles/a.tsj","../../a.tsj","/tiles/a.tsj","a:box","../tiles/a.png"):
        tiled = tilemap(tilesets=[dict(firstgid=1,source=path)])
        yield tiled
        for asset in ({},dict(tilewidth=16,tileheight=16,image="../art/t.png"),dict(tilewidth=16,tileheight=16,tiles=[dict(id=1),dict(id=1)])):
            yield tiled+b" "+encoded(asset)
    for obj in [dict(ellipse=True),{},dict(polygon=[dict(x=x,y=y) for x,y in [(0,0),(8,0),(8,3),(3,3),(3,8),(0,8)]]),dict(polygon=[dict(x=x,y=y) for x,y in [(0,0),(8,8),(8,0),(0,8)]])]:
        for preserve in (True,False):
            for angle in (0,30,90,-180,270,360):
                shape = dict(x=2,y=3,width=12,height=11,rotation=angle,**obj)
                tile = dict(id=0,objectgroup=dict(objects=[shape]),properties=dict(preserveConcavity=preserve))
                yield tilemap(tilesets=[dict(firstgid=1,tiles=[tile])])
    for align in ("center","top","topleft","bottomright","left","right","bottom",None):
        obj = dict(name="root",gid=1,x=2,y=6,width=4,height=8,properties=[dict(name="tint",type="color",value="#80ff0000"),dict(name="v",value=3.125)])
        yield tilemap(tilesets=[dict(firstgid=1,objectalignment=align)],layers=[dict(type="objectgroup",offsetx=1.25,objects=[obj])])

def damaged():
    def line(raw,asset=None):
        return base64.b64encode(raw)+(b"" if asset is None else b" "+base64.b64encode(asset))
    base = dict(width=2,height=2,tilewidth=16,tileheight=16)
    tile = dict(id=1,properties=[dict(name="trigger",value="d")],objectgroup=dict(objects=[dict(x=1,y=1,width=9,height=7,rotation=30)]))
    full = dict(base,tilesets=[dict(firstgid=1,image="a/b.png",imagewidth=64,imageheight=64,tiles=[tile])],
                layers=[dict(type="tilelayer",name="z\u00e9 \U0001F600",data=[1,2,3,4]),dict(type="objectgroup",objects=[dict(id=7,gid=2,width=3,height=5,properties={"a":1.5,"b":True,"c":"x"})])])
    text = json.dumps(full,ensure_ascii=False)
    for encoding in ("utf-8-sig","utf-16-le","utf-16-be","utf-32-le","utf-32-be"):
        for marked in ("","\ufeff"):
            raw = (marked+text).encode(encoding)
            for length in (len(raw),len(raw)-1,len(raw)-2,len(raw)//2,1,2,3,4,5):
                yield line(raw[:length])
    rng = random.Random(3947)
    marks = [b"",b"\xef\xbb\xbf",b"\xfe\xff",b"\xff\xfe",b"\0\0\xfe\xff",b"\xff\xfe\0\0",b"\xef\xbb",b"\xfe",b"\0\0"]
    encodings = ("utf-8","utf-16-le","utf-16-be","utf-32-le","utf-32-be")
    small = dict(base,layers=[dict(type="tilelayer",name="n",data=[1,2,3,4])])
    for first in ("","\u00e9","\U0001F600","\u4e00"):
        body = json.dumps(dict({first+"k":1},**small) if first else small,ensure_ascii=False)
        for mark in marks:
            for again in (b"",mark):
                for encoding in encodings:
                    raw = mark+again+body.encode(encoding)
                    for extra in (b"",b"\0",b"\0\0",b" "):
                        yield line(raw+extra)
                    yield line(mark+again)
    for unit in (0xd800,0xdbff,0xdc00,0xdfff,0xfffe,0xffff,0xfeff,0):
        body = json.dumps(dict(base,layers=[dict(type="tilelayer",name="NAME",data=[1,2,3,4])]))
        before,after = body.split("NAME")
        for order in ("little","big"):
            codec = "utf-16-le" if order=="little" else "utf-16-be"
            yield line(before.encode(codec)+unit.to_bytes(2,order)+after.encode(codec))
            codec = "utf-32-le" if order=="little" else "utf-32-be"
            for wide in (unit,0x110000+unit,0xffffffff):
                yield line(before.encode(codec)+wide.to_bytes(4,order)+after.encode(codec))
    pieces = ("\ufeff","a","\\n","\\\\","\\\"","\\/","\\u0041","\\ufeff","\\ud83d\\ude00","\u00e9","\U0001F600","")
    for _ in range(3000):
        word = "".join(rng.choice(pieces) for _ in range(rng.randrange(1,7)))
        place = rng.choice(('"name":"%s"','"%sname":"n"','"name":"n","%s":1','"name":"n","properties":{"%s":"%s"}','"name":"n","properties":{"collision":"%ssolid"}',
                            '"name":"n","encoding":"%scsv"','"name":"n","%sdata":[1]'))
        text = json.dumps(dict(base,layers=[dict(type="objectgroup",objects=[{}])]))[:-4]
        text = '{"width":2,"height":2,"tilewidth":16,"tileheight":16,"layers":[{"type":"tilelayer",%s,"data":[1,2,3,4]},{"type":"objectgroup","objects":[{%s}]}]}' % (place.replace("%s",word),place.replace("%s",word))
        yield line(text.encode(rng.choice(encodings)))
        source = json.dumps(dict(base,tilesets=[dict(firstgid=1,source="../tiles/a.tsj")])).replace("../tiles",rng.choice(("\ufeff../tiles","../\ufefftiles","../tiles")))
        yield line(source.encode(),('{"tilewidth":16,"tileheight":16,"image":"%s.png","tiles":[{"id":0,"type":"%ssolid"}]}' % (word,rng.choice(("","\ufeff")))).encode())
    for encoding in encodings:
        for mark in ("","\ufeff"):
            raw = (mark+json.dumps(small)).encode(encoding)
            for at in range(len(raw)):
                for value in (0,1,0x22,0x7b,0x80,0xd8,0xfe,0xff):
                    changed = bytearray(raw)
                    changed[at] = value
                    yield line(bytes(changed))
            for length in range(len(raw)):
                yield line(raw[:length] or b" ")
    for raw in (text.encode(),text.encode("utf-16-le"),b"\xff\xfe"+text.encode("utf-16-le")):
        for _ in range(1500):
            changed = bytearray(raw)
            for _ in range(rng.choice((1,1,2,4))):
                at = rng.randrange(len(changed))
                kind = rng.randrange(3)
                if kind==0:
                    changed[at] = rng.randrange(256)
                elif kind==1:
                    del changed[at]
                else:
                    changed.insert(at,rng.choice(b'{}[]",:0123456789.-e\\'))
            yield line(bytes(changed))
    reference = json.dumps(dict(base,tilesets=[dict(firstgid=1,source="../tiles/a.tsj")])).encode()
    asset = json.dumps(dict(tilewidth=16,tileheight=16,image="t.png",tiles=[tile]))
    for encoding in ("utf-8","utf-8-sig","utf-16","utf-16-be","utf-32"):
        yield line(reference,asset.encode(encoding))
    for _ in range(1500):
        changed = bytearray(asset.encode())
        changed[rng.randrange(len(changed))] = rng.randrange(256)
        yield line(reference,bytes(changed))
    for code in (0,31,127,159,0xad,0x600,0x61c,0x6dd,0x70f,0x890,0x8e2,0x180e,0x200b,0x202e,0x2064,0x206f,0xfeff,0xfff9,0x110bd,0x13430,0x1bca0,0x1d173,0xe0001,0xe007f,0x20,0xe9,0x301,0x2028,0x3a):
        for path in (f"../tiles/a{chr(code)}.tsj",f"../tiles/a.tsj{chr(code)}"):
            yield line(json.dumps(dict(base,tilesets=[dict(firstgid=1,source=path)])).encode(),asset.encode())
        yield line(reference,json.dumps(dict(tilewidth=1,tileheight=1,image=f"t{chr(code)}.png")).encode())
    for length in (255,256,257):
        word = "a"*length
        for extra in (dict(layers=[dict(type="tilelayer",name=word,data=[0]*4)]),dict(layers=[dict(type="tilelayer",data=[0]*4,properties={word:1})]),
                      dict(layers=[dict(type="tilelayer",data=[0]*4,properties={"k":word})]),dict(tilesets=[dict(source=word)])):
            yield line(json.dumps(dict(base,**extra)).encode())
    for count in (64,65):
        yield line(json.dumps(dict(base,layers=[dict(type="tilelayer",data=[0]*4,properties={f"k{i}":1 for i in range(count)})])).encode())
        yield line(json.dumps(dict(base,tilesets=[dict(firstgid=1,tiles=[dict(id=0,objectgroup=dict(objects=[{}]*count))])])).encode())
    for count in (50,51,256,257):
        points = [dict(x=8+8*math.cos(math.tau*i/count),y=8+8*math.sin(math.tau*i/count)) for i in range(count)]
        for preserve in (True,False):
            yield line(json.dumps(dict(base,tilesets=[dict(firstgid=1,tiles=[dict(id=0,properties=dict(preserveConcavity=preserve),objectgroup=dict(objects=[dict(polygon=points)]))])])).encode())

def batches(rows):
    batch = []
    for row in rows:
        batch.append(row.rstrip(b"\r\n"))
        if len(batch)==128:
            compare(batch)
            batch = []
    if batch:
        compare(batch)

if args.replay:
    with gzip.open(args.replay,"rb") as stream:
        batches(stream)
else:
    batches(fixtures())
    batches(damaged())
    start = last = time.monotonic()
    index = args.first
    while True:
        count = 256
        if args.seconds is None:
            count = min(count,args.first+args.iterations-index)
            if count<=0:
                break
        elif time.monotonic()-start>=args.seconds:
            break
        rows = subprocess.check_output([swift,str(index),str(count)]).splitlines()
        if len(rows)!=count:
            raise RuntimeError("incomplete admission generator batch")
        compare(rows)
        index += count
        now = time.monotonic()
        if now-last>=60:
            print(f"{now-start:.1f}s next {index}, {compared} comparisons",flush=True)
            last = now
    print(f"{time.monotonic()-start:.1f}s iterations [{args.first}, {index})")
if archive:
    archive.close()
print(f"{compared} comparisons, {accepted} parsed, {compared-accepted} refused, zero differences in the crate and through the border")
if damaged_texts:
    print(f"{damaged_texts} texts with a damaged UTF-8 byte are refused, Foundation on a Mac reads them")
