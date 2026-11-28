import SwiftUI

extension Binding {
    /// A text field can still read its binding after its row or a parent was removed.
    /// Resolve the ID again on every access and discard edits to vanished rows.
    func element<Row: Identifiable>(_ snapshot: Row) -> Binding<Row> where Value == [Row] {
        Binding<Row>(
            get: { wrappedValue.first { $0.id == snapshot.id } ?? snapshot },
            set: { row, transaction in
                var rows = wrappedValue
                guard let index = rows.firstIndex(where: { $0.id == snapshot.id }) else { return }
                rows[index] = row
                self.transaction(transaction).wrappedValue = rows
            }
        )
    }
}
