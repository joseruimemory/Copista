import CopistaKit
import Foundation

extension Error {
    /// What the user reads about this error, in the language of the app (see `ErrorMessages`).
    var userMessage: String { ErrorMessages.text(for: self) }
}

/// The words for the errors that reach the user. CopistaKit describes its errors in English, for developers and for
/// its command-line tool; the app says the same things in its own words and languages, from its string catalogue,
/// and the English description goes to the log. Errors of the system (AVFoundation, Foundation) come in the user's
/// language already, and so do the reasons from AVFoundation that some cases carry.
enum ErrorMessages {
    static func text(for error: Error) -> String {
        switch error {
        case let error as CameraError: return text(for: error)
        case let error as StillError: return text(for: error)
        case let error as DewarpError: return text(for: error)
        case let error as ImageFileError: return text(for: error)
        case let error as ExportError: return text(for: error)
        case let error as BookError: return text(for: error)
        case let error as LightFieldError: return text(for: error)
        // The system's errors are worded already.
        default: return error.localizedDescription
        }
    }

    // MARK: - CopistaKit

    private static func text(for error: CameraError) -> String {
        switch error {
        case .notFound: return String(localized: "The camera was not found.")
        case .notAuthorized:
            return String(localized: "Copista is not allowed to use the camera: allow it in System Settings › Privacy & Security › Camera.")
        case .cannotConfigure(let why): return String(localized: "The camera could not be prepared: \(why)")
        case .sessionFailed: return String(localized: "The camera could not be started.")
        case .disconnected: return String(localized: "The camera was disconnected.")
        case .interrupted(let why?): return String(localized: "The camera stopped: \(why)")
        case .interrupted(.none): return String(localized: "The camera stopped.")
        case .noPictures: return String(localized: "The simulator folder has no pictures.")
        }
    }

    private static func text(for error: LightFieldError) -> String {
        switch error {
        case .noWhitePaper:
            return String(localized: "Too little white paper was found. Cover most of the mat with plain white paper (two A4 sheets side by side) and try again.")
        case .paperNotEven:
            return String(localized: "The paper is not evenly white: use plain white paper, with nothing printed on it, lying flat.")
        }
    }

    private static func text(for error: StillError) -> String {
        switch error {
        case .timedOut: return String(localized: "The camera did not deliver a picture in time.")
        case .sourceStopped: return String(localized: "The camera stopped.")
        case .busy: return String(localized: "A picture is already being taken.")
        case .unsupportedPixelFormat: return String(localized: "The camera delivers its pictures in a format Copista cannot read.")
        }
    }

    private static func text(for error: DewarpError) -> String {
        switch error {
        case .modelMissing: return String(localized: "The UVDoc model is not in this build; pages are split but not flattened.")
        case .badModelOutput: return String(localized: "The UVDoc model gave an unexpected answer.")
        case .cannotPrepareInput: return String(localized: "The page could not be prepared for the UVDoc model.")
        }
    }

    private static func text(for error: ImageFileError) -> String {
        switch error {
        case .cannotRead(let url): return String(localized: "The picture \(url.path) could not be read.")
        case .cannotWrite(let url): return String(localized: "The picture \(url.path) could not be written.")
        }
    }

    private static func text(for error: ExportError) -> String {
        switch error {
        case .nothingToExport: return String(localized: "The book has no pages yet.")
        case .cannotCreate(let url): return String(localized: "\(url.path) could not be created.")
        }
    }

    private static func text(for error: BookError) -> String {
        switch error {
        case .notABook(let url): return String(localized: "There is no book in \(url.path).")
        case .newerFormat(let version):
            return String(localized: "This book was written by a newer version of Copista (format \(version)).")
        case .captureNotFound(let id): return String(localized: "The picture \(id) is not in this book.")
        case .cannotCreate(let why): return String(localized: "The book could not be created: \(why)")
        case .sameBook: return String(localized: "The picture is already in this scan.")
        case .cannotTransfer(let why):
            return String(localized: "The picture could not be moved to the other scan, and stays where it was: \(why)")
        case .fileInTheWay(let file, let book):
            return String(localized: "The picture could not be moved to the other scan, and stays where it was: there is already a file \(file) in “\(book)”.")
        case .inUse: return String(localized: "The scan is in use by another program; try again in a moment.")
        }
    }
}
