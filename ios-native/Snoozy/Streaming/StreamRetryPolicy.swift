import Foundation

/**
 Decides how a failed online stream resolution is handled: retry, give up, and
 what the user is told. Kept pure so the rules are testable without a network.
 */
public enum StreamRetryPolicy {
    /// Total resolution attempts for a single play intent, including the first.
    public static let maxAttempts: Int = 3

    /// True when another attempt could plausibly succeed.
    public static func isRetryable(_ error: Error) -> Bool {
        if error is CancellationError { return false }

        if let streaming = error as? StreamingError {
            switch streaming {
            case .streamResolutionTimedOut,
                 .invalidResponse,
                 .emptyResponse,
                 .noAudioStream,
                 .provider:
                return true
            case .httpStatus(let status):
                return isRetryableStatus(status)
            case .invalidURL,
                 .decodingFailed,
                 .notConfigured,
                 .cacheMiss,
                 .downloadTooLarge,
                 .unsupportedContent:
                return false
            }
        }

        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut,
                 .networkConnectionLost,
                 .cannotConnectToHost,
                 .cannotFindHost,
                 .notConnectedToInternet,
                 .dnsLookupFailed,
                 .resourceUnavailable:
                return true
            default:
                return false
            }
        }

        return false
    }

    /// 401 and 403 mean an expired visitor token, which a fresh resolve can mint.
    public static func isRetryableStatus(_ status: Int) -> Bool {
        status == 403 || status == 408 || status == 425 || status == 429 || (500...599).contains(status)
    }

    /// Backs off before attempt `attempt` (1 means the first retry).
    public static func delayBeforeRetry(attempt: Int) -> Duration {
        switch attempt {
        case ..<2: return .milliseconds(400)
        case 2: return .milliseconds(1200)
        default: return .milliseconds(2000)
        }
    }

    /// Short, non-technical copy for the player error banner.
    public static func userMessage(for error: Error, isOffline: Bool) -> String {
        if isOffline {
            return "You're offline. Downloaded songs still play."
        }

        if let streaming = error as? StreamingError {
            switch streaming {
            case .httpStatus(let status):
                if status == 401 || status == 403 {
                    return "YouTube Music declined this stream. Try another track."
                }
                if status == 429 {
                    return "Too many requests. Give it a moment, then try again."
                }
                if (500...599).contains(status) {
                    return "The music service is having a moment. Try again shortly."
                }
                return "The music service answered with an error. Try again."
            case .streamResolutionTimedOut:
                return "The stream took too long. Check your connection and try again."
            case .noAudioStream:
                return "No playable audio for this track."
            case .notConfigured(let message):
                return message
            case .cacheMiss:
                return "This download is no longer on the phone."
            case .unsupportedContent, .downloadTooLarge:
                return "This track can't be downloaded at the chosen quality."
            case .provider(let message):
                return message.isEmpty ? "The provider could not return this track." : message
            case .emptyResponse, .invalidResponse, .decodingFailed, .invalidURL:
                return "Couldn't read the response for this track. Try again."
            }
        }

        if let urlError = error as? URLError, urlError.code == .notConnectedToInternet {
            return "You're offline. Downloaded songs still play."
        }

        return "Couldn't play this track. Try again."
    }
}
