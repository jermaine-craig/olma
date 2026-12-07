import Foundation

enum SecureHTTPError: LocalizedError {
    case invalidStatus(Int)
    case oversizedResponse(Int)

    var errorDescription: String? {
        switch self {
        case .invalidStatus(let status):
            return "The provider returned HTTP \(status)."
        case .oversizedResponse:
            return "The provider response was too large."
        }
    }
}

final class SecureHTTPClient {
    static let shared = SecureHTTPClient()

    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.waitsForConnectivity = true
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 120
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.urlCache = nil
            self.session = URLSession(configuration: configuration)
        }
    }

    func data(
        for request: URLRequest,
        acceptedStatuses: Range<Int> = 200..<300,
        maxResponseBytes: Int = 2_000_000
    ) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw SecureHTTPError.invalidStatus(-1)
        }
        guard acceptedStatuses.contains(httpResponse.statusCode) else {
            throw SecureHTTPError.invalidStatus(httpResponse.statusCode)
        }
        guard data.count <= maxResponseBytes else {
            throw SecureHTTPError.oversizedResponse(data.count)
        }
        return data
    }
}
