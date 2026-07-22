import Darwin
import Foundation

enum FileSystemErrorClassifier {
    static func isPermissionDenied(_ error: Error) -> Bool {
        contains(error) { nsError in
            if nsError.domain == NSPOSIXErrorDomain {
                return nsError.code == Int(EACCES) || nsError.code == Int(EPERM)
            }
            if nsError.domain == NSCocoaErrorDomain {
                return nsError.code == CocoaError.Code.fileReadNoPermission.rawValue
                    || nsError.code == CocoaError.Code.fileWriteNoPermission.rawValue
            }
            return false
        }
    }

    static func isMissingFile(_ error: Error) -> Bool {
        contains(error) { nsError in
            if nsError.domain == NSPOSIXErrorDomain {
                return nsError.code == Int(ENOENT)
            }
            if nsError.domain == NSCocoaErrorDomain {
                return nsError.code == CocoaError.Code.fileNoSuchFile.rawValue
                    || nsError.code == CocoaError.Code.fileReadNoSuchFile.rawValue
            }
            return false
        }
    }

    private static func contains(
        _ error: Error,
        matching predicate: (NSError) -> Bool
    ) -> Bool {
        let nsError = error as NSError
        if predicate(nsError) {
            return true
        }
        guard let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
              underlying !== nsError else {
            return false
        }
        return predicate(underlying)
    }
}
