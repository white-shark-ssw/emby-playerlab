import Foundation
import QuartzCore

final class RedirectCaptureDelegate: NSObject, URLSessionTaskDelegate {
    private let initialOrigin: URL
    private let lock = NSLock()
    private var redirectURLs: [URL] = []
    private var finalHeaders: [String: String] = [:]

    init(initialOrigin: URL) {
        self.initialOrigin = initialOrigin
    }

    var redirects: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return redirectURLs
    }

    var latestHeaders: [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return finalHeaders
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let target = request.url else {
            completionHandler(request)
            return
        }

        var sanitized = request
        let sourceURL = response.url ?? initialOrigin
        if !Self.sameOrigin(sourceURL, target) && !Self.same115Family(sourceURL, target) {
            [
                "Authorization",
                "X-Emby-Token",
                "X-MediaBrowser-Token",
                "Cookie",
                "Set-Cookie",
            ].forEach { sanitized.setValue(nil, forHTTPHeaderField: $0) }
        }
        sanitized.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        lock.lock()
        redirectURLs.append(target)
        finalHeaders = sanitized.allHTTPHeaderFields ?? [:]
        lock.unlock()
        completionHandler(sanitized)
    }

    // 每一跳（Emby → 302 → CDN）的 DNS / 建连 / TLS / 等待首字节耗时，用来区分慢在服务器生成直链还是慢在建连。
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        for (index, item) in metrics.transactionMetrics.enumerated() {
            func ms(_ start: Date?, _ end: Date?) -> String {
                guard let start, let end else { return "-" }
                return String(Int(end.timeIntervalSince(start) * 1000))
            }
            let status = (item.response as? HTTPURLResponse)?.statusCode ?? 0
            DiagnosticsLogger.shared.playback("TransportResolveHop", "hop=\(index) host=\(item.request.url?.host ?? "?") status=\(status) reused=\(item.isReusedConnection) dnsMs=\(ms(item.domainLookupStartDate, item.domainLookupEndDate)) connectMs=\(ms(item.connectStartDate, item.connectEndDate)) tlsMs=\(ms(item.secureConnectionStartDate, item.secureConnectionEndDate)) waitMs=\(ms(item.requestStartDate, item.responseStartDate)) totalMs=\(ms(item.fetchStartDate, item.responseEndDate)) proto=\(item.networkProtocolName ?? "?")")
        }
    }

    private static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.scheme?.lowercased() == rhs.scheme?.lowercased()
            && lhs.host?.lowercased() == rhs.host?.lowercased()
            && lhs.port == rhs.port
    }

    private static func same115Family(_ lhs: URL, _ rhs: URL) -> Bool {
        is115Host(lhs.host) && is115Host(rhs.host)
    }

    private static func is115Host(_ host: String?) -> Bool {
        let value = host?.lowercased() ?? ""
        return value == "115.com"
            || value.hasSuffix(".115.com")
            || value.contains("115cdn")
    }
}

struct RedirectResolver {
    func resolve(source: ResolvedPlaybackSource) async throws -> TransportResolvedResource {
        if let task = PlaybackClickResolveRegistry.shared.task(for: source) {
            DiagnosticsLogger.shared.playback("StartupFastPath", "transport resolve joined click-prewarm item=\(source.itemId)")
            do { return try await task.value }
            catch {
                // 详情页提前解析可能早于点击数十秒，那次失败（如网络切换）不代表现在也失败，重新解析一次。
                PlaybackClickResolveRegistry.shared.discard(source: source)
                DiagnosticsLogger.shared.playback("StartupFastPath", "prewarm resolve failed item=\(source.itemId) error=\(error.localizedDescription) action=resolve-again")
            }
        }
        return try await resolveNetwork(source: source)
    }

    func resolveNetwork(source: ResolvedPlaybackSource) async throws -> TransportResolvedResource {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 45
        configuration.waitsForConnectivity = true
        configuration.httpMaximumConnectionsPerHost = 4

        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: source.url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        request.setValue("EmbyPlayerLab/\(AppIdentity.sourceVersion)", forHTTPHeaderField: "User-Agent")
        source.headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }

        let delegate = RedirectCaptureDelegate(initialOrigin: source.url)
        let began = CACurrentMediaTime()
        let (_, response) = try await session.data(for: request, delegate: delegate)
        let elapsedMs = Int((CACurrentMediaTime() - began) * 1000)
        guard let http = response as? HTTPURLResponse, let finalURL = http.url else {
            throw MediaTransportError.invalidResponse
        }

        if http.statusCode == 403 || http.statusCode == 410 {
            throw MediaTransportError.expiredURL(statusCode: http.statusCode)
        }
        guard http.statusCode == 206 || http.statusCode == 200 else {
            throw MediaTransportError.rangeUnsupported(statusCode: http.statusCode)
        }

        let contentLength = Self.totalLength(from: http)
        guard contentLength > 0 else { throw MediaTransportError.unavailableContentLength }
        let acceptsRanges = http.statusCode == 206
            || http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased().contains("bytes") == true

        let host = finalURL.host?.lowercased() ?? ""
        let path = finalURL.path.lowercased()
        let looksLike115 = host.contains("115") || host.contains("115cdn") || path.contains("115cdn")

        DiagnosticsLogger.shared.log(
            "TransportResolve",
            "status=\(http.statusCode) redirects=\(delegate.redirects.count) bytes=\(contentLength) range=\(acceptsRanges) looksLike115=\(looksLike115) ms=\(elapsedMs)"
        )

        var finalHeaders = delegate.latestHeaders.isEmpty ? source.headers : delegate.latestHeaders
        ["Range", "Host", "Content-Length", "Authorization", "X-Emby-Token", "X-MediaBrowser-Token"].forEach {
            finalHeaders.removeValue(forKey: $0)
        }
        if let cookieStorage = session.configuration.httpCookieStorage,
           let cookies = cookieStorage.cookies(for: finalURL),
           !cookies.isEmpty,
           let cookie = HTTPCookie.requestHeaderFields(with: cookies)["Cookie"] {
            finalHeaders["Cookie"] = cookie
        }

        return TransportResolvedResource(
            originalURL: source.url,
            finalURL: finalURL,
            requestHeaders: finalHeaders,
            contentLength: contentLength,
            contentType: http.mimeType,
            supportsByteRanges: acceptsRanges,
            etag: http.value(forHTTPHeaderField: "ETag"),
            lastModified: http.value(forHTTPHeaderField: "Last-Modified"),
            redirectCount: delegate.redirects.count,
            looksLike115CDN: looksLike115
        )
    }

    private static func totalLength(from response: HTTPURLResponse) -> Int64 {
        if let contentRange = response.value(forHTTPHeaderField: "Content-Range"),
           let slash = contentRange.lastIndex(of: "/") {
            let total = contentRange[contentRange.index(after: slash)...]
            if let value = Int64(total), value > 0 { return value }
        }
        return response.expectedContentLength > 0 ? response.expectedContentLength : 0
    }
}
