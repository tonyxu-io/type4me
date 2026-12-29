import Foundation

/// Where the user's context file is, on Muse or any other host. The address
/// can be a secret in itself, so it is kept with the token.
struct ContextSource: Codable, Equatable {
    let url: URL
    let token: String

    /// nil unless it is an https address without a user name or password.
    init?(address: String, token: String) {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil, let url = parts.url
        else { return nil }
        var token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.lowercased().hasPrefix("bearer ") { token = token.dropFirst(7).trimmingCharacters(in: .whitespaces) }
        guard !token.contains(where: \.isWhitespace) else { return nil }
        self.url = url
        self.token = token
    }
}

/// Fetches the context file from its host, and nothing else: no cookies, no
/// cache on disk, and no redirects, which could take the token elsewhere.
enum ContextFile {
    static let maxBytes = 64 * 1024

    enum Result: Equatable {
        case unchanged
        case changed(String, etag: String?)
    }

    enum Problem: Error, Codable, Equatable {
        case offline, redirected, tooLarge, notText
        case status(Int)

        var message: String {
            switch self {
            case .offline: return L("连不上存放文件的地址", "Couldn't reach the file's address")
            case .redirected: return L("这个地址会跳转，请填跳转后的地址", "This address redirects. Enter the one it leads to")
            case .tooLarge: return L("文件超过 64 KB", "The file is over 64 KB")
            case .notText: return L("这个地址返回的不是纯文本文件", "This address doesn't return a plain text file")
            case .status(401), .status(403): return L("没有权限读取，请检查令牌", "Not allowed to read it. Check the token")
            case .status(404), .status(410): return L("这个地址没有文件", "There is no file at this address")
            case .status(let code): return L("服务器返回 \(code)", "The server returned \(code)")
            }
        }
    }

    static func request(_ source: ContextSource, etag: String?) -> URLRequest {
        var request = URLRequest(url: source.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("text/plain, text/markdown;q=0.9, */*;q=0.1", forHTTPHeaderField: "Accept")
        if !source.token.isEmpty { request.setValue("Bearer \(source.token)", forHTTPHeaderField: "Authorization") }
        if let etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    static func fetch(_ source: ContextSource, etag: String?, configuration: URLSessionConfiguration = .ephemeral) async throws -> Result {
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 20
        let download = Download()
        let session = URLSession(configuration: configuration, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await download.run(session.dataTask(with: request(source, etag: etag)))
        return try read(data, response, sentETag: etag != nil)
    }

    static func read(_ data: Data, _ response: HTTPURLResponse, sentETag: Bool) throws -> Result {
        switch response.statusCode {
        case 200: break
        case 304 where sentETag: return .unchanged
        case 300..<400: throw Problem.redirected
        default: throw Problem.status(response.statusCode)
        }
        guard data.count <= maxBytes else { throw Problem.tooLarge }
        // A sign-in page answers 200 as well.
        let type = response.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        guard !type.contains("html"), let text = String(data: data, encoding: .utf8), !text.contains("\0"),
              text.range(of: #"^\s*<(?:!doctype\s+html|html)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
        else { throw Problem.notText }
        return .changed(text, etag: response.value(forHTTPHeaderField: "ETag"))
    }

    /// Stops at `maxBytes`: the keyboard has little memory.
    private final class Download: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
        private var data = Data()

        func run(_ task: URLSessionDataTask) async throws -> (Data, HTTPURLResponse) {
            try await withCheckedThrowingContinuation {
                continuation = $0
                task.resume()
            }
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            self.data.append(data)
            guard self.data.count > maxBytes else { return }
            finish(.failure(Problem.tooLarge))
            dataTask.cancel()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard error == nil, let response = task.response as? HTTPURLResponse else { return finish(.failure(Problem.offline)) }
            finish(.success((data, response)))
        }

        private func finish(_ result: Swift.Result<(Data, HTTPURLResponse), Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }
}
