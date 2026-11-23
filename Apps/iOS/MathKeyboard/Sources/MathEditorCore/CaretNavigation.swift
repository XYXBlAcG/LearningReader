import Foundation

public enum CaretNavigation {
    public static func verticalOffset(before:String,after:String,direction:Int)->Int {
        let left=Array(before),right=Array(after)
        let column=left.reversed().prefix{ $0 != "\n" }.count
        if direction<0 {
            guard left.count>column else {return 0}
            let previous=left.dropLast(column+1).reversed().prefix{$0 != "\n"}.count
            return -(column+1+previous-min(column,previous))
        }
        guard let newline=right.firstIndex(of:"\n") else {return 0}
        let next=right.dropFirst(newline+1).prefix{$0 != "\n"}.count
        return newline+1+min(column,next)
    }
}
