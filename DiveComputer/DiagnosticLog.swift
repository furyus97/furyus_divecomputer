import Foundation

/// v1.1.4 (2026-07): 경량 진단 로그.
/// 앱 동작/에러 이벤트를 링버퍼(메모리) + 파일(diagnostic.log)에 남겨, 사용자 버그 신고(피드백 메일)에
/// 자동 첨부해 원인 파악을 가능하게 한다. dlog()는 콘솔에만 남아 사라지므로, 진단 가치가 있는 이벤트
/// (CloudKit 결과/계정상태/연결/복원·교체/데이터손실 가드 발동 등)는 여기로도 기록한다.
///
/// - 개인정보: 다이브 수치/좌표/사진 등 사용자 데이터는 기록하지 않는다. 이벤트 종류·개수·에러 클래스만.
/// - 크기 상한: 최근 maxEntries줄 / maxFileBytes 바이트만 유지(오래된 것부터 폐기).
/// - iOS 전용(피드백 메일이 iOS). 파일은 Application Support/diagnostic.log.
final class DiagnosticLog: @unchecked Sendable {
    static let shared = DiagnosticLog()

    private let queue = DispatchQueue(label: "dev.furyus.divecore.diaglog")
    private let maxEntries = 600
    private let maxFileBytes = 256 * 1024
    private var buffer: [String] = []

    private lazy var fileURL: URL? = {
        guard let dir = try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        ) else { return nil }
        return dir.appendingPathComponent("diagnostic.log", isDirectory: false)
    }()

    private let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private init() {
        // 시작 시 직전 세션 로그를 버퍼로 로드(연속성 — 재시작 전 로그도 신고에 포함).
        queue.async { [weak self] in
            guard let self, let url = self.fileURL,
                  let s = try? String(contentsOf: url, encoding: .utf8) else { return }
            self.buffer = s.split(separator: "\n", omittingEmptySubsequences: true)
                .suffix(self.maxEntries).map(String.init)
        }
    }

    /// 진단 이벤트 기록. category 예: "cloudkit", "backup", "restore", "watch", "app".
    static func log(_ message: String, _ category: String = "app") {
        shared.append("[\(category)] \(message)")
    }

    private func append(_ line: String) {
        let stamped = "\(stampFormatter.string(from: Date())) \(line)"
        queue.async { [weak self] in
            guard let self else { return }
            self.buffer.append(stamped)
            if self.buffer.count > self.maxEntries {
                self.buffer.removeFirst(self.buffer.count - self.maxEntries)
            }
            self.flush()
        }
        #if DEBUG
        dlog("🩺 \(line)")
        #endif
    }

    private func flush() {
        guard let url = fileURL else { return }
        var text = buffer.joined(separator: "\n")
        if text.utf8.count > maxFileBytes {
            text = String(text.suffix(maxFileBytes))  // 뒤(최신)에서부터 상한 유지
        }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// 피드백 메일 첨부용 — 헤더(기기/앱/시각) + 최근 로그.
    func exportText() -> String {
        let header = """
        ─── DiveCore Diagnostic Log ───
        Exported: \(stampFormatter.string(from: Date()))
        (앱 동작·에러 이벤트만 기록 — 다이브 수치/좌표/사진 등 개인 데이터는 포함하지 않음)
        ───────────────────────────────
        """
        let body = queue.sync { buffer.joined(separator: "\n") }
        return header + "\n" + body + "\n"
    }
}
