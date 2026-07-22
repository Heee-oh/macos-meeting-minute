import Darwin
import Foundation

final class ProcessLock {
    private let url: URL
    private var descriptor: Int32 = -1

    init(url: URL) {
        self.url = url
    }

    func acquire() throws {
        guard descriptor == -1 else { return }

        descriptor = Darwin.open(
            url.path,
            O_CREAT | O_RDWR | O_NOFOLLOW,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else {
            throw ProcessingError.invalidConfiguration("프로세스 잠금 파일을 열 수 없습니다.")
        }
        guard Darwin.fchmod(descriptor, S_IRUSR | S_IWUSR) == 0 else {
            Darwin.close(descriptor)
            descriptor = -1
            throw ProcessingError.invalidConfiguration("프로세스 잠금 권한을 설정할 수 없습니다.")
        }
        guard flock(descriptor, LOCK_EX) == 0 else {
            Darwin.close(descriptor)
            descriptor = -1
            throw ProcessingError.invalidConfiguration("프로세스 잠금을 획득할 수 없습니다.")
        }
    }

    func release() {
        guard descriptor >= 0 else { return }
        flock(descriptor, LOCK_UN)
        Darwin.close(descriptor)
        descriptor = -1
    }

    deinit {
        release()
    }
}
