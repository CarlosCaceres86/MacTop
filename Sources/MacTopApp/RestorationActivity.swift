/// The visible action stays stable across internal inventory checks.
enum RestorationActivity: Equatable {
    case move(sourceBuiltIn: Bool, targetBuiltIn: Bool, sameDisplay: Bool, display: String, position: Int, count: Int)
    case create(builtIn: Bool, display: String)
    case windows(builtIn: Bool, display: String)
    case verify
}
