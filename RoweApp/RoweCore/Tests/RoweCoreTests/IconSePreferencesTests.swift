import Foundation
import Testing
@testable import RoweCore

@Suite("iconSe preferences and migration")
struct IconSePreferencesTests {
    @Test func oldSnapshotsMigrateWithoutLosingUnrelatedSettings() throws {
        for raw in ["mingcute_line","mingcute_duotone","pastel","rune_outline","rune_pixelated","rune_duotone"] {
            var object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppSettings())) as? [String:Any])
            object["iconPack"] = raw
            object["reduceAnimations"] = true
            let settings = try JSONDecoder().decode(AppSettings.self,from: JSONSerialization.data(withJSONObject:object))
            #expect(settings.iconPack == .iconSe)
            #expect(settings.reduceAnimations)
            let reencoded = try #require(try JSONSerialization.jsonObject(with:JSONEncoder().encode(settings)) as? [String:Any])
            #expect(reencoded["iconPack"] as? String == "iconse")
        }
    }
    @Test func existingChoicesAndForwardCompatibility() throws {
        let values: [(String,IconPackChoice)] = [("sf_symbols",.sfSymbols),("mingcute_fill",.mingcuteFill),
                                                  ("rune_fill",.mingcuteFill),("iconse",.iconSe),("some_future_pack",.sfSymbols)]
        for (raw,want) in values {
            #expect(try JSONDecoder().decode(IconPackChoice.self,from: JSONEncoder().encode(raw)) == want)
        }
        #expect(AppSettings().iconPack == .iconSe)
        #expect(Set(IconPackChoice.allCases) == Set([.iconSe,.mingcuteFill,.sfSymbols]))
        #expect(IconPackChoice.iconSe.runeStyleKey == nil)
        #expect(IconPackChoice.mingcuteFill.runeStyleKey == "mingcute_fill")
    }
}
