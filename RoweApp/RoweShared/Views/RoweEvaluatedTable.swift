import RoweCore
import SwiftUI

/// Results belong only to this mounted table; never publish results for a previous revision.
struct RoweEvaluatedTable<Content: View>: View {
    let table: TableData
    @ViewBuilder let content: ([[EvaluatedTableCell]]?) -> Content
    @State private var snapshot: TableData?
    @State private var cells: [[EvaluatedTableCell]]?

    var body: some View {
        content(snapshot == table ? cells : nil)
            .task(id: table) {
                guard let result = await FormulaEngine().evaluateVisible(table: table),
                      !Task.isCancelled else { return }
                snapshot = table
                cells = result
            }
    }
}
