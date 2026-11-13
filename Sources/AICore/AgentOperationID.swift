import Foundation

public enum AgentOperationID {
    public static func uuid(taskID:UUID,callID:String)->UUID {
        let hex=StudySource.hash(taskID.uuidString+":"+callID)
        let value="\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20).prefix(12))"
        return UUID(uuidString:value)!
    }
}
