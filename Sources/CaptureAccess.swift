import Foundation
import ScreenCaptureKit

enum CaptureAccess {
    static func checkDisplays() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard !content.displays.isEmpty else {
            throw ShotError.fail("No display is available. Connect or wake a display and try again.")
        }
    }

    // Errors from recording and screenshot APIs may wrap the original denial.
    static func wasDenied(_ error: Error) -> Bool {
        let outer = error as NSError
        let underlying = outer.userInfo[NSUnderlyingErrorKey] as? NSError
        return [outer, underlying].compactMap { $0 }.contains {
            $0.domain == SCStreamErrorDomain && $0.code == SCStreamError.Code.userDeclined.rawValue
        }
    }
}
