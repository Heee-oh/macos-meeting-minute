import Foundation

struct AudioFormat: Equatable {
    let fileExtension: String
    let mimeType: String

    static func detect(from url: URL) throws -> AudioFormat {
        let fileExtension = url.pathExtension.lowercased()
        let mimeTypes = [
            "m4a": "audio/m4a",
            "aac": "audio/aac",
            "wav": "audio/wav",
            "mp3": "audio/mp3",
            "aiff": "audio/aiff",
            "aif": "audio/aiff",
            "ogg": "audio/ogg",
            "flac": "audio/flac",
            "mpeg": "audio/mpeg",
            "mpga": "audio/mpeg",
            "opus": "audio/opus"
        ]

        guard let mimeType = mimeTypes[fileExtension] else {
            throw ProcessingError.unsupportedAudioFormat(
                "지원하지 않는 음성 파일 형식입니다: .\(fileExtension)"
            )
        }
        return AudioFormat(fileExtension: fileExtension, mimeType: mimeType)
    }
}

struct FileSnapshot: Equatable {
    let size: Int64
    let modificationDate: Date
}
