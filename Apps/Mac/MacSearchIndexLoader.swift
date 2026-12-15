import Foundation
import LearningCore

enum MacSearchIndexLoader {
    static func load(from snapshot: CourseSnapshot) async -> CourseSearchIndex? {
        guard !Task.isCancelled else { return nil }
        guard let data = snapshot.course.indices["search-index.json"] else { return nil }
        let documents = snapshot.course.documents
        return try? await BackgroundWork.run {
            try CourseSearchIndex(data: data, documents: documents)
        }
    }
}
