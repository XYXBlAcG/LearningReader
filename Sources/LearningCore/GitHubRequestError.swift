import Foundation

public struct GitHubRequestError:LocalizedError,Sendable {
    public let status:Int
    public let message:String
    public let requestID:String?
    public let requiredPermissions:String?
    public var errorDescription:String? {
        let hint:String
        switch status {
        case 401:hint="登录凭据无效或已过期，请重新登录 GitHub。"
        case 403:hint="GitHub 拒绝此操作，请检查 App 安装的仓库范围、已批准的 Contents 写权限及账号权限。"
        case 404:hint="仓库或分支不存在，或当前账号及 GitHub App 无权访问。"
        case 409,422:hint="GitHub 拒绝写入，请检查文件冲突和分支规则。"
        default:hint="GitHub 请求未完成。"
        }
        var parts=["GitHub HTTP \(status)："+hint]
        if !message.isEmpty{parts.append(message)}
        if let requiredPermissions{parts.append("接口所需权限："+requiredPermissions)}
        if let requestID{parts.append("请求编号："+requestID)}
        return parts.joined(separator:"\n")
    }
    static func validate(data:Data,response:URLResponse)throws {
        guard let http=response as? HTTPURLResponse else{throw ReaderError.unavailable(0)}
        guard !(200...299).contains(http.statusCode) else{return}
        struct Failure:Decodable{let message:String}
        throw Self(status:http.statusCode,message:(try? JSONDecoder().decode(Failure.self,from:data).message) ?? "",requestID:http.value(forHTTPHeaderField:"X-GitHub-Request-Id"),requiredPermissions:http.value(forHTTPHeaderField:"X-Accepted-GitHub-Permissions"))
    }
}
