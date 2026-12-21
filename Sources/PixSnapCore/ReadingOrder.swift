import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Pieces of text put in the order they're read: rows from the top, each from the left.
public enum ReadingOrder {
    /// `items` in reading order, by their boxes (bottom-left origin). Boxes are on one row when their
    /// middles are within half the lower one's height of the row's first. Comparing pairs that way
    /// while sorting wouldn't do: with A level with B and B with C but not A with C, there is no
    /// consistent order to find.
    public static func sorted<Item>(_ items: [Item], box: (Item) -> CGRect) -> [Item] {
        var rows: [(first: CGRect, items: [Item])] = []
        for item in items.sorted(by: { box($0).midY > box($1).midY }) {
            let place = box(item)
            if let row = rows.last, row.first.midY - place.midY <= min(row.first.height, place.height) / 2 {
                rows[rows.count - 1].items.append(item)
            } else {
                rows.append((place, [item]))
            }
        }
        return rows.flatMap { $0.items.sorted { box($0).minX < box($1).minX } }
    }
}
