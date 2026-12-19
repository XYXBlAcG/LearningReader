import Foundation

public struct MatrixEditingState: Equatable, Sendable {
    public let configuration: MatrixConfiguration
    public let activeRow: Int?
    public let activeColumn: Int?
    public let cells: [String]

    public init(configuration: MatrixConfiguration, activeIndex: Int?, cells: [String]) {
        self.configuration = configuration
        self.cells = cells
        let columns = configuration.columns
        if let activeIndex, activeIndex >= 0, activeIndex < configuration.rows * columns {
            self.activeRow = activeIndex / columns
            self.activeColumn = activeIndex % columns
        } else {
            self.activeRow = nil
            self.activeColumn = nil
        }
    }

    public var rows: Int { configuration.rows }
    public var columns: Int { configuration.columns }
}
