import XCTest
import SwiftUI
import UIKit
import RoweCore
@testable import IconSeProbe

@MainActor
final class IconSeProbeTests: XCTestCase {
    func testNativeImageBridgeAndSelection() throws {
        for pack: IconPackChoice in [.iconSe, .mingcuteFill, .sfSymbols] {
            for name in ["house.fill", "books.vertical.fill", "pin.fill", "checklist", "calendar"] {
                let pair = RoweIconRenderer.tabBarImages(systemName:name,size:22,pack:pack)
                XCTAssertNotNil(pair.image, "\(pack) inactive \(name)")
                XCTAssertNotNil(pair.selectedImage, "\(pack) selected \(name)")
            }
        }
        let ui = try XCTUnwrap(RoweIconRenderer.uiImage(systemName:"checklist",size:22,pack:.iconSe))
        XCTAssertEqual(ui.renderingMode,.alwaysTemplate)
        XCTAssertEqual(ui.size.width,22,accuracy:0.01)
        XCTAssertNotNil(ui.cgImage)
        XCTAssertNotNil(RoweIconRenderer.uiImage(systemName:"house.fill",size:22,pack:.iconSe))
        XCTAssertNil(RoweIconRenderer.uiImage(systemName:"unknown.user.symbol",size:22,pack:.iconSe))
        XCTAssertNotNil(RoweRuneIconCatalog.glyph(forSystemName:"house.fill",styleKey:"mingcute_fill"))
        XCTAssertNil(RoweRuneIconCatalog.glyph(forSystemName:"house.fill",styleKey:"mingcute_line"))
    }

    func testRealQuartzAndSwiftUIImageRenderer() throws {
        let root = try XCTUnwrap(Bundle.main.url(forResource:"RoweIconSe",withExtension:"bundle"))
        for name in ["catalog.json","THIRD-PARTY.txt","MingCute-LICENSE.txt","MingCute-NOTICE.txt"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath:root.appendingPathComponent(name).path),name)
        }
        for name in ["checklist","calendar","arrow.triangle.2.circlepath","books.vertical","pin.slash","house","pin","gearshape","lock","magnifyingglass"] {
            let entry = try XCTUnwrap(RoweIconSe.resolve(name,size:24))
            XCTAssertEqual(entry.frames,85)
            var renders: [Data] = []
            for frame in [0,33,84] {
                let planes = try XCTUnwrap(RoweIconSe.planes(entry,size:24,scale:3,frame:frame,padded:true))
                let bytes = try XCTUnwrap(planes.silhouette.dataProvider?.data)
                let n = CFDataGetLength(bytes)
                let ptr = try XCTUnwrap(CFDataGetBytePtr(bytes))
                XCTAssertTrue(stride(from:3,to:n,by:4).contains { ptr[$0] > 96 },"blank \(name) \(frame)")
                let renderer = ImageRenderer(content:RoweIconSeArtwork(entry:entry,size:24,frame:frame,fallback:name)
                    .foregroundStyle(Color(red:0.37,green:0.75,blue:0.91))
                    .frame(width:40,height:40).background(Color(red:0.12,green:0.13,blue:0.18)))
                renderer.scale=3
                let shot = try XCTUnwrap(renderer.uiImage)
                let image = try XCTUnwrap(shot.pngData())
                renders.append(image)
                let attachment=XCTAttachment(image:shot)
                attachment.name="iconSe-\(name)-\(frame)-3x"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            XCTAssertNotEqual(renders[0],renders[1],"motion not painted for \(name)")
        }
    }
}
