import CoreGraphics

/// Which parts of a screen have felt a finger. Only real touch points count:
/// joining them up with lines would hide a dead strip.
public struct TouchGrid: Sendable, Equatable {
    public let size: CGSize
    public let columns: Int
    public let rows: Int
    public private(set) var touched: Set<Int> = []

    public init(size: CGSize, cell: CGFloat = 44) {
        self.size = size
        columns = max(1, Int(size.width / cell))
        rows = max(1, Int(size.height / cell))
    }

    public var count: Int { columns * rows }
    public var isComplete: Bool { touched.count == count }
    public var missing: Int { count - touched.count }

    public mutating func touch(_ point: CGPoint) {
        guard point.x >= 0, point.y >= 0, point.x <= size.width, point.y <= size.height,
              size.width > 0, size.height > 0 else { return }
        let column = min(columns - 1, Int(point.x / size.width * CGFloat(columns)))
        let row = min(rows - 1, Int(point.y / size.height * CGFloat(rows)))
        touched.insert(row * columns + column)
    }

    public func rect(_ index: Int) -> CGRect {
        let width = size.width / CGFloat(columns), height = size.height / CGFloat(rows)
        return CGRect(x: CGFloat(index % columns) * width, y: CGFloat(index / columns) * height, width: width, height: height)
    }
}
