import Foundation
import LoomCore
import LoomGame
import LoomTiledImport

extension LoomFuzz {
    private static let tileset = #"""
    <tileset version="1.10" name="set" tilewidth="16" tileheight="16" spacing="1" margin="1" tilecount="6" columns="3" objectalignment="center">
     <tileoffset x="2" y="-3"/><image source="set.png" trans="ff00ff" width="52" height="35"/>
     <tile id="1" type="solid"><objectgroup><object id="1" x="0" y="0"><polygon points="0,0 16,0 8,12"/></object></objectgroup></tile>
     <tile id="2"><properties><property name="trigger" value="coin"/></properties><animation><frame tileid="2" duration="100"/><frame tileid="3" duration="50"/></animation></tile>
    </tileset>
    """#

    private static let template = #"<template><tileset firstgid="1" source="../sets/set.tsx"/><object name="coin" type="item" gid="3" width="16" height="16"><properties><property name="value" type="int" value="5"/></properties></object></template>"#

    static let tiledCorpus: [String] = [
        #"""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE map SYSTEM "map.dtd">
        <map version="1.10" orientation="orthogonal" renderorder="left-up" width="4" height="3" tilewidth="16" tileheight="16" infinite="0" parallaxoriginx="8" parallaxoriginy="4">
         <tileset firstgid="1" source="sets/set.tsx"/>
         <tileset firstgid="7" name="pictures" tilewidth="20" tileheight="30" tilecount="1" columns="0"><tile id="5"><image source="a &amp; b.png" width="20" height="30"/></tile></tileset>
         <imagelayer id="1" name="sky" offsetx="3" parallaxx="0.5" repeatx="1"><image source="sky.png" trans="ffffff" width="64" height="32"/></imagelayer>
         <group id="2" name="all" opacity="0.5" tintcolor="#80ff0000">
          <layer id="3" name="ground" width="4" height="3" offsety="-2"><data encoding="csv">1,2,3,4,
        2147483649,1073741826,536870915,0,12,1,1,1</data></layer>
          <layer id="4" name="old" width="4" height="3"><data><tile gid="1"/><tile/><tile gid="2"/><tile gid="3"/><tile/><tile/><tile/><tile/><tile/><tile/><tile/><tile gid="1"/></data></layer>
         </group>
         <objectgroup id="5" name="things" draworder="index">
          <object id="1" gid="2147483651" x="4" y="20" width="16" height="24" rotation="30"/><object id="2" template="objects/coin.tx" x="8" y="9"/>
          <object id="3" x="1" y="2"><point/></object><object id="4" x="1" y="2"><polyline points="0,0 5.5,-3"/></object><object id="5" x="0" y="0" width="9" height="9"><ellipse/></object>
         </objectgroup>
        </map>
        """#,
        #"""
        {"type":"map","orientation":"orthogonal","width":2,"height":2,"tilewidth":16,"tileheight":16,"infinite":false,
         "tilesets":[{"firstgid":1,"name":"t","image":"t.png","imagewidth":32,"imageheight":32,"tilewidth":16,"tileheight":16,"columns":2,"tilecount":4,"margin":0,"spacing":0,"transparentcolor":"#ff00ff","tileoffset":{"x":1,"y":-1},
          "tiles":[{"id":0,"animation":[{"tileid":0,"duration":100},{"tileid":1,"duration":200}]},{"id":1,"properties":[{"name":"collision","type":"string","value":"oneWay"}]}]}],
         "layers":[{"type":"imagelayer","name":"sky","image":"sky.png","repeatx":true,"parallaxx":0.25,"tintcolor":"#336699"},
          {"type":"tilelayer","name":"a","width":2,"height":2,"data":[1,2,0,4],"offsetx":4,"opacity":0.5},
          {"type":"tilelayer","name":"b","width":2,"height":2,"encoding":"base64","data":"AQAAAAIAAAADAAAABAAAAA=="},
          {"type":"objectgroup","name":"o","objects":[{"id":1,"gid":1,"x":3,"y":4,"width":16,"height":16,"rotation":90},{"id":2,"x":0,"y":0,"polygon":[{"x":0,"y":0},{"x":4,"y":0},{"x":2,"y":3}]}]}]}
        """#
    ]

    static func executeTiled(_ data: Data, _ rng: inout LoomFuzzRng) {
        var random = rng
        let map = try? LoomTiled.parse(String(decoding: data, as: UTF8.self)) { path in
            let file = Data((path.hasSuffix(".tx") ? template : tileset).utf8)
            return random.chance(70) ? String(decoding: file, as: UTF8.self) : String(decoding: mutate(file, &random), as: UTF8.self)
        }
        guard let map, let (first, _) = LoomGameValues.tilemap(LoomGameValues.tilemap(map)) else { return }
        guard let (second, _) = LoomGameValues.tilemap(LoomGameValues.tilemap(first)) else { preconditionFailure("a map that was read once can't be read again") }
        precondition(first == second)
    }
}
