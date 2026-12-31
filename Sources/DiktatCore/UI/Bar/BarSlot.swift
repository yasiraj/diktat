/// Where the floating bar rests: four corners, bottom center, and the middle of each side.
enum BarSlot: String, CaseIterable, Identifiable {
    case topLeft, topRight, left, right, bottomLeft, bottom, bottomRight
    var id: String { rawValue }

    enum Column { case left, center, right }
    enum Row { case top, middle, bottom }

    var column: Column {
        switch self {
        case .topLeft, .left, .bottomLeft: .left
        case .bottom: .center
        case .topRight, .right, .bottomRight: .right
        }
    }
    var row: Row {
        switch self {
        case .topLeft, .topRight: .top
        case .left, .right: .middle
        case .bottomLeft, .bottom, .bottomRight: .bottom
        }
    }
    var title: String {
        switch self {
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .left: "Left side"
        case .right: "Right side"
        case .bottomLeft: "Bottom left"
        case .bottom: "Bottom center"
        case .bottomRight: "Bottom right"
        }
    }
}
