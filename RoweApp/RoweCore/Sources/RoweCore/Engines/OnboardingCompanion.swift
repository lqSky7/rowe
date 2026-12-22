// A presentation-only director: accepts no field contents, makes no setup decisions,
// and never writes to the workspace. Navigation and permissions belong to their controls.
public struct OnboardingCompanion: Sendable {
    public enum Scene: CaseIterable, Equatable, Sendable {
        case welcome, documents, vault, permissions, permissionsReady, importMac, importPhone
        case importBusy, importDone, practice, signIn, register, privacy, farewell

        public var cue: MascotChoreography.Input? {
            switch self {
            case .privacy: return nil
            case .welcome, .documents, .practice, .importBusy: return .inspect
            case .importDone, .farewell: return .celebrate
            default: return .nod
            }
        }

        public var line: String {
            switch self {
            case .welcome: return "I’m Bloub. I saved you a seat."
            case .documents: return "A blank page! I’ll hold the corner."
            case .vault: return "Some pages are just for you."
            case .permissions: return "You pick what’s allowed. I’ll wait here."
            case .permissionsReady: return "Noted. You can change those later."
            case .importMac: return "Bringing pages along? There’s room."
            case .importPhone: return "Your Mac can carry the big box of pages."
            case .importBusy: return "One box of pages, coming through."
            case .importDone: return "Look at that. Your pages made it!"
            case .practice: return "Give it a try."
            case .signIn: return "Sync your space, or stay offline."
            case .register: return "A new space! I’ll keep you company."
            case .privacy: return "I’ll look away for this bit."
            case .farewell: return "See you on the first page."
            }
        }

        public static func resolve(step: Int, isMac: Bool, permissionsReady: Bool = false,
                                   importing: Bool = false, imported: Bool = false,
                                   registering: Bool = false, passwordFocused: Bool = false) -> Self {
            switch step {
            case 1: return .documents
            case 2: return .vault
            case 3: return permissionsReady ? .permissionsReady : .permissions
            case 4:
                guard isMac else { return .importPhone }
                if imported { return .importDone }
                return importing ? .importBusy : .importMac
            case 5: return .practice
            case 6:
                if passwordFocused { return .privacy }
                return registering ? .register : .signIn
            default: return .welcome
            }
        }
    }

    public enum Greeting: Sendable { case tap, pet }
    public private(set) var scene: Scene
    private enum Reply: Equatable, Sendable { case none, hello, encore, petted }
    private var reply: Reply = .none

    public init(scene: Scene = .welcome) { self.scene = scene }

    public mutating func visit(_ scene: Scene) {
        guard self.scene != scene else { return }
        self.scene = scene
        reply = .none
    }

    public mutating func greet(_ greeting: Greeting) {
        guard scene != .privacy && scene != .farewell else { return }
        switch greeting {
        case .tap: reply = reply == .hello ? .encore : .hello
        case .pet: reply = .petted
        }
    }

    public enum Mark: Equatable, Sendable { case paw, star, heart }
    public var mark: Mark? {
        switch reply {
        case .none: return nil
        case .hello: return .paw
        case .encore: return .star
        case .petted: return .heart
        }
    }

    public var line: String {
        switch reply {
        case .none: return scene.line
        case .petted: return "Oh. That’s the good spot."
        case .encore: return "One more, just for you."
        case .hello:
            switch scene {
            case .welcome: return "Hi back! Hold me for a cuddle."
            case .documents: return "Boop. Consider this page signed."
            case .vault: return "My lips are sealed."
            case .importBusy, .importDone, .importMac, .importPhone: return "A little company for the unpacking."
            default: return "Boop received."
            }
        }
    }
}
