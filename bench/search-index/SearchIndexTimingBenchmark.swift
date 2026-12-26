// Copied into RoweCoreTests by the isolated QA job; run the identical fixture on both revisions.
import Foundation
import Testing
@testable import RoweCore

struct SearchIndexTimingBenchmark {
    @Test func benchmarkChangedOwners() async {
        let index = SearchIndexActor()
        var docs = (0..<256).map { n in
            let id = "doc-\(n)"
            return RoweDocument(id: id, spaceId: "fixture", title: "Notebook \(n)", blocks: (0..<16).map { row in
                Block(id: "\(id)-\(row)", documentId: id, content: "Journal \(row) in notebook \(n): a sample paragraph about birds.")
            })
        }
        await index.rebuildFullIndex(documents: docs, folders: [], tags: [], connections: [], sharedDocuments: [])
        var one: [Double] = [], thirteen: [Double] = []
        for run in 0..<12 {
            for batchSize in [1, 13] {
                for i in 0..<batchSize { docs[i].blocks[15].content = "edited fixture needle \(run) \(batchSize) \(i)" }
                let start = DispatchTime.now().uptimeNanoseconds
                #if ROWE_BATCH_SEARCH
                await index.applyDocumentChanges(Array(docs.prefix(batchSize)), deleting: [])
                #else
                if batchSize > 12 {
                    await index.rebuildFullIndex(documents: docs, folders: [], tags: [], connections: [], sharedDocuments: [])
                } else {
                    await index.indexDocument(docs[0])
                }
                #endif
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
                if run >= 3 {
                    if batchSize == 1 { one.append(elapsed) } else { thirteen.append(elapsed) }
                }
                let result = await index.searchContextual(query: "fixture needle", context: .allDocs, maxDepth: .everything, autoDeepen: true)
                #expect(result.hits.count == (run == 0 && batchSize == 1 ? 1 : 13))
            }
        }
        print("INDEX_BENCH records=4361 measured_iterations=9 single_median_ms=\(one.sorted()[4]) batch13_median_ms=\(thirteen.sorted()[4])")
    }
}
