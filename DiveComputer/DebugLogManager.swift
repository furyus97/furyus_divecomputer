//
//  DebugLogManager.swift
//  DiveComputer
//
//  Watch에서 전송된 디버그 CSV 로그 파일 관리
//  - WatchConnectivity로 수신한 CSV 파일을 Documents에 저장
//  - 저장된 로그 목록 제공
//  - Share Sheet용 URL 제공
//  - 오래된 로그 자동 정리
//

import Foundation
import Combine

/// 디버그 CSV 로그 파일 정보
struct DebugLogFile: Identifiable, Comparable {
    let id = UUID()
    let filename: String
    let fileURL: URL
    let fileSize: Int
    let receivedDate: Date

    /// 파일 크기 포맷 (KB/MB)
    var fileSizeFormatted: String {
        if fileSize > 1_048_576 {
            return String(format: "%.1f MB", Double(fileSize) / 1_048_576)
        } else {
            return "\(fileSize / 1024) KB"
        }
    }

    /// 수신 날짜 포맷
    var receivedDateFormatted: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy.MM.dd HH:mm"
        return formatter.string(from: receivedDate)
    }

    static func < (lhs: DebugLogFile, rhs: DebugLogFile) -> Bool {
        lhs.receivedDate > rhs.receivedDate  // 최신순
    }
}

/// Watch에서 수신한 디버그 CSV 로그 관리
final class DebugLogManager: ObservableObject {

    static let shared = DebugLogManager()

    @Published var logFiles: [DebugLogFile] = []
    @Published var lastReceivedFile: DebugLogFile?

    /// CSV 로그 저장 디렉토리
    private var logsDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("DebugLogs", isDirectory: true)

        // 디렉토리 생성 (없으면)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        return dir
    }

    /// 보관 기간 (일) — 30일 이상 된 로그는 자동 삭제
    private let retentionDays: Int = 30

    private init() {
        loadLogFiles()
        cleanOldLogs()
    }

    // MARK: - Save Received CSV

    /// WatchConnectivity에서 수신한 CSV 파일 저장
    /// - Parameters:
    ///   - data: CSV 파일 데이터
    ///   - filename: 원본 파일명 (dive_debug_YYYYMMDD_HHmmss.csv)
    /// - Returns: 저장된 파일 URL (nil이면 실패)
    @discardableResult
    func saveReceivedCSV(data: Data, filename: String) -> URL? {
        let destinationURL = logsDirectory.appendingPathComponent(filename)

        // 동일 파일명 존재 시 덮어쓰기
        do {
            try data.write(to: destinationURL)
            dlog("📥 Debug CSV saved: \(filename) (\(data.count / 1024)KB)")

            let logFile = DebugLogFile(
                filename: filename,
                fileURL: destinationURL,
                fileSize: data.count,
                receivedDate: Date()
            )

            DispatchQueue.main.async {
                self.lastReceivedFile = logFile
                self.loadLogFiles()
            }

            return destinationURL
        } catch {
            dlog("❌ Failed to save debug CSV: \(error)")
            return nil
        }
    }

    // MARK: - Load / Delete

    /// Documents/DebugLogs/ 디렉토리에서 CSV 파일 목록 로드
    func loadLogFiles() {
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: logsDirectory,
                includingPropertiesForKeys: [.fileSizeKey, .creationDateKey],
                options: [.skipsHiddenFiles]
            )

            let csvFiles = files
                .filter { $0.pathExtension == "csv" }
                .compactMap { url -> DebugLogFile? in
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    let size = attrs?[.size] as? Int ?? 0
                    let created = attrs?[.creationDate] as? Date ?? Date()

                    return DebugLogFile(
                        filename: url.lastPathComponent,
                        fileURL: url,
                        fileSize: size,
                        receivedDate: created
                    )
                }
                .sorted()

            DispatchQueue.main.async {
                self.logFiles = csvFiles
            }
        } catch {
            dlog("❌ Failed to load debug logs: \(error)")
        }
    }

    /// 특정 로그 파일 삭제
    func deleteLog(_ logFile: DebugLogFile) {
        do {
            try FileManager.default.removeItem(at: logFile.fileURL)
            dlog("🗑 Debug log deleted: \(logFile.filename)")
            loadLogFiles()
        } catch {
            dlog("❌ Failed to delete debug log: \(error)")
        }
    }

    /// 모든 로그 파일 삭제
    func deleteAllLogs() {
        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: logsDirectory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            for file in files {
                try FileManager.default.removeItem(at: file)
            }
            dlog("🗑 All debug logs deleted")
            loadLogFiles()
        } catch {
            dlog("❌ Failed to delete all logs: \(error)")
        }
    }

    // MARK: - Auto Cleanup

    /// 보관 기간 초과 로그 자동 삭제
    private func cleanOldLogs() {
        let cutoffDate = Calendar.current.date(byAdding: .day, value: -retentionDays, to: Date()) ?? Date()

        do {
            let files = try FileManager.default.contentsOfDirectory(
                at: logsDirectory,
                includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles]
            )

            for file in files {
                let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
                if let created = attrs[.creationDate] as? Date, created < cutoffDate {
                    try FileManager.default.removeItem(at: file)
                    dlog("🗑 Auto-cleaned old debug log: \(file.lastPathComponent)")
                }
            }
        } catch {
            dlog("⚠️ Failed to clean old logs: \(error)")
        }
    }

    /// 전체 로그 디렉토리 크기 (바이트)
    var totalSize: Int {
        logFiles.reduce(0) { $0 + $1.fileSize }
    }

    /// 전체 크기 포맷
    var totalSizeFormatted: String {
        let total = totalSize
        if total > 1_048_576 {
            return String(format: "%.1f MB", Double(total) / 1_048_576)
        } else {
            return "\(total / 1024) KB"
        }
    }
}
