import CoreGraphics
import Foundation
import SwiftUI

/// A real Quartz/Compression decode in a bundle, not a source-text assertion.
@main struct Probe {
    enum Failure: Error { case check(String) }
    @MainActor static func main() throws {
        func require(_ ok: Bool, _ label: String) throws { if !ok { throw Failure.check(label) } }
        func bytes(_ image: CGImage) throws -> [UInt8] {
            guard let data=image.dataProvider?.data else { throw Failure.check("missing pixels") }
            let size=CFDataGetLength(data)
            guard let p=CFDataGetBytePtr(data) else { throw Failure.check("missing data") }
            return Array(UnsafeBufferPointer(start:p,count:size))
        }
        // Compare the actual three pixel planes. A non-nil pigment plane alone
        // proves nothing: rounding can leave unchanged pigment at both poses.
        func sample(_ planes: RoweIconSe.Planes) throws -> [UInt8] {
            let silhouette = try bytes(planes.silhouette)
            let ink = try bytes(planes.ink)
            let pigment = try planes.pigment.map(bytes) ?? [UInt8](repeating:0,count:ink.count)
            return silhouette + ink + pigment
        }
        // Exercise the production frame sampler and state transition used by the
        // interactive labels. Each real selection/activation gets one bounded run.
        for i in 0..<84 {
            let seconds = (Double(i) + 0.5) / 60
            try require(RoweIconSe.playbackFrame(elapsed: seconds, frames: 85) == i, "clock sample " + String(i))
        }
        try require(RoweIconSe.playbackFrame(elapsed: 0, frames: 85) == 0, "exact start")
        for t: Double in [-1, 1.4, 10, .nan, .infinity, -.infinity] {
            try require(RoweIconSe.playbackFrame(elapsed: t, frames: 85) == nil, "clock outside finite run")
        }
        try require(RoweIconSe.playbackFrame(elapsed: 0.5, frames: 1) == nil, "static source animated")
        func input(_ trigger: Int = 0, active: Bool = false, allowed: Bool = true,
                   symbol: String = "first", pack: String = "iconSe") -> RoweIconInteraction<String> {
            RoweIconInteraction(pack: pack, symbol: symbol, trigger: trigger, active: active, allowed: allowed)
        }
        try require(input().response(to: input()) == .unchanged, "idle activity")
        try require(input(1).response(to: input()) == .play, "committed action")
        try require(input(2).response(to: input(1)) == .play, "repeat action")
        try require(input(active: true).response(to: input()) == .play, "selected")
        try require(input(1, active: true, symbol: "second").response(to: input()) == .play, "select and retarget")
        try require(input(2).response(to: input(1, active: true)) == .rest, "deselect before retrigger")
        try require(input(1, allowed: false).response(to: input()) == .rest, "reduce motion while playing")
        try require(input(1).response(to: input(allowed: false)) == .rest, "no foreground or motion-resume autoplay")
        try require(input(1, pack: "other").response(to: input()) == .rest, "pack change")
        try require(input(symbol: "second").response(to: input()) == .rest, "reused view")
        let root = Bundle.main.url(forResource:"RoweIconSe",withExtension:"bundle")
        try require(root != nil,"bundle not copied")
        guard let root else { throw Failure.check("invalid resources") }
        let catalog=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("catalog.json")))
        guard let catalog=catalog as? [String:Any],let aliases=catalog["aliases"] as? [String:[Any]],
              let glyphs=catalog["glyphs"] as? [String:[Any]] else { throw Failure.check("invalid catalog") }
        var captured=0, kinetic=0
        for (key,pair) in aliases.sorted(by:{$0.key<$1.key}) {
            guard let slug=pair.first as? String,glyphs[slug] != nil else { throw Failure.check("bad alias "+key) }
            for size:CGFloat in [16,24,40] {
                guard let entry=RoweIconSe.resolve(key,size:size),
                      let p=RoweIconSe.planes(entry,size:size,scale:2,frame:0,padded:false) else { throw Failure.check("rest "+key) }
                let ink=try bytes(p.silhouette)
                try require(stride(from:3,to:ink.count,by:4).contains { ink[$0] > 96 },"blank "+key)
                captured+=1
                if size==24 && entry.frames>1 {
                    guard let r=RoweIconSe.planes(entry,size:size,scale:2,frame:0,padded:true),
                          let z=RoweIconSe.planes(entry,size:size,scale:2,frame:84,padded:true) else { throw Failure.check("motion "+key) }
                    let first=try bytes(r.silhouette),last=try bytes(z.silhouette)
                    let reference=try sample(r),end=try sample(z)
                    try require(first.count==last.count && reference.count==end.count,"canvas size "+key)
                    // A real authored gesture need not be moving at an arbitrary midpoint.
                    // Demand meaningful pixel motion on a fixed five-phase grid.
                    var strongest=0
                    for frame in [8,21,33,49,63] {
                        guard let pose=RoweIconSe.planes(entry,size:size,scale:2,frame:frame,padded:true) else {
                            throw Failure.check("motion "+key+" frame "+String(frame))
                        }
                        let pixels=try sample(pose)
                        try require(pixels.count==reference.count,"motion canvas size "+key)
                        strongest=max(strongest,zip(reference,pixels).reduce(0) { $0+abs(Int($1.0)-Int($1.1)) })
                    }
                    try require(strongest>=1024,"frozen authored timeline "+key)
                    // Preserve the original silhouette endpoint check; also reject a
                    // color-only discontinuity left behind by a moving accent.
                    let delta=zip(first,last).reduce(0) { $0+abs(Int($1.0)-Int($1.1)) }
                    try require(Double(delta)/Double(first.count) < 1.0,"end pose "+key)
                    let fullDelta=zip(reference,end).reduce(0) { $0+abs(Int($1.0)-Int($1.1)) }
                    try require(Double(fullDelta)/Double(reference.count) < 1.0,"end pigment pose "+key)
                    kinetic+=1
                }
            }
        }
        // Motion canvases preserve the transparent safety margin even when the
        // raster size is not an integer multiple of the original PDF page.
        for name in ["house", "books.vertical", "pin"] {
            let size: CGFloat = 22 * 1.18
            guard let entry = RoweIconSe.resolve(name, size: size),
                  let pose = RoweIconSe.planes(entry, size: size, scale: 3, frame: 7, padded: true)
            else { throw Failure.check("fractional plate " + name) }
            let image = pose.silhouette
            let data = try bytes(image), n = image.width, stride = image.bytesPerRow
            for i in 0..<n {
                let edges = [4*i+3, (n-1)*stride+4*i+3, i*stride+3, i*stride+4*(n-1)+3]
                try require(edges.allSatisfy { data[$0] <= 2 }, "page-edge artifact " + name)
            }
        }
        try require(RoweIconSe.resolve("edited.user.symbol.unknown",size:20)==nil,"unexpected default")
        for key in ["house","pin","gearshape","lock","magnifyingglass"] {
            try require(RoweIconSe.resolve(key,size:20) != nil,"published essential missing "+key)
        }
        try require(RoweIconSe.resolve("lock.icloud",size:20)==nil,"preserve precise offline-security native fallback")
        try require(captured>300 && kinetic>20, "catalog unexpectedly small")
        print("PASS native: \(captured) rest vectors, \(kinetic) authored timelines, one-shot clock & interaction policy")
    }
}
