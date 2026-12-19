import CoreGraphics
import Foundation

/// The command line's flags and the values after them. PixSnap is opened without any; they're for
/// development (see docs/DEVELOPMENT.md).
public struct LaunchArguments: Sendable {
    public static let current = LaunchArguments(CommandLine.arguments)

    private let arguments: [String]

    public init(_ arguments: [String]) {
        self.arguments = arguments
    }

    public func contains(_ flag: String) -> Bool { arguments.contains(flag) }

    /// The `position`th value after `flag`; nil without the flag, or when there aren't that many.
    public func value(after flag: String, position: Int = 1) -> String? {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + position) else { return nil }
        return arguments[index + position]
    }

    public func number(after flag: String, position: Int = 1) -> Double? {
        value(after: flag, position: position).flatMap(Double.init)
    }

    /// A file or folder, from its path.
    public func file(after flag: String, position: Int = 1, isDirectory: Bool = false) -> URL? {
        value(after: flag, position: position).map { URL(fileURLWithPath: $0, isDirectory: isDirectory) }
    }

    /// A rect written `x,y,width,height`.
    public func rect(after flag: String) -> CGRect? {
        guard let parts = value(after: flag)?.split(separator: ",").map({ Double($0) }), parts.count == 4,
              case let numbers = parts.compactMap({ $0 }), numbers.count == 4 else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }
}
