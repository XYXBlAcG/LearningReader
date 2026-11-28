import CoreTransferable
import UniformTypeIdentifiers

struct ClassroomPhotoTransfer: Transferable {
    let file: ClassroomCaptureFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = received.file.lastPathComponent
            let target = folder.appendingPathComponent(name)
            let source = ClassroomCaptureFile(url: received.file, name: name, kind: .image)
            do { try source.copy(to: target) }
            catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            return Self(file: .init(url: target, name: name, kind: .image))
        }
    }
}
