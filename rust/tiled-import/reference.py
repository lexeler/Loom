import argparse
import os
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "bridge"))
import swift_bridge

parser = argparse.ArgumentParser()
parser.add_argument("out", type=Path)
parser.add_argument("--swift-tree",type=Path,help="tree with the Swift reader (default: taken from the git history)")
parser.add_argument("--target")
args = parser.parse_args()
LAST_SWIFT = "5b47eb369"


def history(out):
    tree = out / "history"
    tree.mkdir(exist_ok=True)
    archive = subprocess.run(["git", "-C", Path(__file__).resolve().parents[2], "archive", LAST_SWIFT, "Sources/LoomTiledImport"], check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", tree], input=archive, check=True)
    return tree


out = args.out.resolve()
out.mkdir(exist_ok=True,parents=True)
repository = Path(__file__).resolve().parents[2]
old = args.swift_tree.resolve() if args.swift_tree else history(out)
src = repository / "Sources"
fuzz = (repository/"Tests/LoomGameTests/AdmissionFuzzTests.swift").read_text()
rng = fuzz[fuzz.index("struct GameFuzzRandom"):fuzz.index("final class GameAdmissionFuzzTests")]
generate = fuzz[fuzz.index('        let base = """',fuzz.index("func testRandomGidStreams")):fuzz.index("            if let map = try? LoomTiled.parse(text)")]
generate = generate.replace("for seed in 0..<20_000", "for seed in first..<(first+count)")
driver = "import Foundation\nimport LoomGame\n" + rng + r"""
let args = CommandLine.arguments
if args.count == 3 {
    let first = Int(args[1])!, count = Int(args[2])!
""" + generate + r"""
        print(Data(text.utf8).base64EncodedString())
    }
} else {
    var result = Data()
    func word(_ n: Int) {
        var v = UInt32(truncatingIfNeeded:n)
        for _ in 0..<4 { result.append(UInt8(truncatingIfNeeded:v)); v >>= 8 }
    }
    func text(_ s: String) { word(s.utf8.count); result.append(contentsOf:s.utf8) }
    func values(_ v: Int...) { for n in v { word(n) } }
    func floats(_ v: Float...) { for f in v { word(Int(f.bitPattern)) } }
    while let line = readLine() {
        let parts = line.components(separatedBy:" ")
        result.removeAll(keepingCapacity:true)
        do {
            let data = Data(base64Encoded:parts[0])!
            let map: LoomTilemap
            if parts.count == 1 { map = try LoomTiled.parse(data) }
            else { map = try LoomTiled.parse(data,mapPath:"maps/main.tmj",externalTilesets:["tiles/a.tsj":Data(base64Encoded:parts[1])!]) }
            values(1,map.width,map.height,map.tileWidth,map.tileHeight,map.tilesets.count)
            for t in map.tilesets {
                word(Int(t.firstGid))
                text(t.image)
                values(t.imageWidth,t.imageHeight,t.tileWidth,t.tileHeight,t.columns,t.tileCount,t.margin,t.spacing,t.tiles.count)
                for key in t.tiles.keys.sorted() {
                    let info = t.tiles[key]!
                    values(Int(key),Int(info.collision.rawValue))
                    text(info.trigger ?? "")
                    word(info.shapes.count)
                    for shape in info.shapes {
                        word(shape.points.count)
                        for point in shape.points { floats(point.x,point.y) }
                    }
                }
            }
            word(map.layers.count)
            for l in map.layers {
                text(l.name)
                values(l.width,l.height,l.visible ? 1:0,l.collides ? 1:0)
                floats(l.opacity,l.offset.x,l.offset.y,l.parallax.x,l.parallax.y)
                for gid in l.gids { word(Int(gid)) }
            }
            word(map.objects.count)
            for o in map.objects {
                word(o.id)
                text(o.name)
                text(o.type)
                floats(o.x,o.y,o.width,o.height)
                word(o.properties.count)
                for k in o.properties.keys.sorted(by: { $0.utf8.lexicographicallyPrecedes($1.utf8) }) { text(k); text(o.properties[k]!) }
            }
        } catch { word(0); text(String(describing:error)) }
        print(result.base64EncodedString())
    }
}
"""
(out/"main.swift").write_text(driver)
swift = [os.environ.get("SWIFTC","swiftc"),"-O","-j","6","-package-name","Loom","-I",out,*swift_bridge.include(out/"target"),"-module-cache-path",out/"modules"]
if args.target:
    swift.extend(["-target",args.target])
if sys.platform=="darwin":
    swift.extend(["-Xfrontend","-solver-expression-time-threshold=60","-Xfrontend","-solver-scope-threshold=100000000","-Xfrontend","-solver-memory-threshold=4000000000"])
objects = swift_bridge.build(out/"target",swift)
modules = ["LoomSIMD","LoomWireBytes","LoomGame"]
if sys.platform!="darwin":
    modules.insert(0,"LoomPortableSIMD")
for module in modules:
    files = sorted((src/module).glob("*.swift"))
    if module=="LoomGame":
        files = [src/module/f for f in ["Sprites.swift","Tilemap.swift"]]
    obj = out/(module+(".obj" if os.name=="nt" else ".o"))
    subprocess.run([*swift,"-parse-as-library","-whole-module-optimization","-emit-object","-emit-module","-module-name",module,
                    "-emit-module-path",out/(module+".swiftmodule"),*files,"-o",obj],check=True,cwd=out)
    objects.append(obj)
suffix = ".exe" if os.name=="nt" else ""
for name, tree in (("swift-reference", old), ("swift-border", repository)):
    subprocess.run([*swift,*sorted((tree/"Sources/LoomTiledImport").glob("*.swift")),out/"main.swift",*objects,
                    "-o",out/(name+suffix)],check=True,cwd=out)
