import Testing
@testable import RoweCore

@Suite("Bloub's onboarding desk")
struct OnboardingCompanionTests {
    typealias Scene = OnboardingCompanion.Scene

    @Test func sevenStopsOnBothPlatforms() {
        #expect((0...6).map { Scene.resolve(step: $0, isMac: false) } ==
            [.welcome, .documents, .vault, .permissions, .importPhone, .practice, .signIn])
        #expect((0...6).map { Scene.resolve(step: $0, isMac: true) } ==
            [.welcome, .documents, .vault, .permissions, .importMac, .practice, .signIn])
    }

    @Test func contextOnlyAffectsItsOwnStop() {
        #expect(Scene.resolve(step: 3, isMac: true, permissionsReady: true) == .permissionsReady)
        #expect(Scene.resolve(step: 4, isMac: true, importing: true) == .importBusy)
        #expect(Scene.resolve(step: 4, isMac: true, importing: true, imported: true) == .importDone)
        #expect(Scene.resolve(step: 4, isMac: false, imported: true) == .importPhone)
        #expect(Scene.resolve(step: 6, isMac: false, registering: true) == .register)
        #expect(Scene.resolve(step: 6, isMac: true, registering: true, passwordFocused: true) == .privacy)
        #expect(Scene.resolve(step: 1, isMac: false, passwordFocused: true) == .documents)
    }

    @Test func greetingsCannotAdvanceSetupAndNeverCarryAcrossSteps() {
        var guide = OnboardingCompanion()
        guide.greet(.tap)
        #expect(guide.mark == .paw)
        let first = guide.line
        guide.greet(.tap)
        #expect(guide.line != first && guide.mark == .star)
        guide.greet(.pet)
        #expect(guide.line != first && guide.scene == .welcome && guide.mark == .heart)
        guide.visit(.documents)
        #expect(guide.line == Scene.documents.line && guide.mark == nil)
        guide.visit(.welcome)
        #expect(guide.line == Scene.welcome.line)
    }

    @Test func privacyAndGoodbyeDoNotRespondToPlay() {
        var guide = OnboardingCompanion()
        for scene in [Scene.privacy, .farewell] {
            guide.visit(scene)
            guide.greet(.tap)
            guide.greet(.pet)
            #expect(guide.line == scene.line && guide.mark == nil)
        }
        #expect(Scene.privacy.cue == nil)
        #expect(Scene.importDone.cue == .celebrate)
    }
}
