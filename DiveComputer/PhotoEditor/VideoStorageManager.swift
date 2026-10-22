//
//  VideoStorageManager.swift
//  DiveComputer
//
//  DiveCore Studio — 영상 파일 저장/로드 관리
//  Documents/DiveVideos/{originals,processed,thumbnails}/
//

#if os(iOS)

import Foundation
import AVFoundation
import UIKit

nonisolated final class VideoStorageManager {
    nonisolated(unsafe) static let shared = VideoStorageManager()

    private let fileManager = FileManager.default

    private var baseDir: URL {
        (fileManager.urls(for: .documentDirectory, in: .userDomainMask).first ?? fileManager.temporaryDirectory)
            .appendingPathComponent("DiveVideos", isDirectory: true)
    }

    private var originalsDir: URL { baseDir.appendingPathComponent("originals", isDirectory: true) }
    private var processedDir: URL { baseDir.appendingPathComponent("processed", isDirectory: true) }
    private var thumbnailsDir: URL { baseDir.appendingPathComponent("thumbnails", isDirectory: true) }

    private init() {
        createDirectories()
    }

    private func createDirectories() {
        for dir in [originalsDir, processedDir, thumbnailsDir] {
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        // 대용량 다이브 영상을 iCloud·기기 백업에서 제외(MED) — 백업 비대화 방지.
        var excludeURL = baseDir
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excludeURL.setResourceValues(values)
    }

    // MARK: - Save

    /// 원본 영상 저장 (임시 URL → 영구 저장소로 복사)
    func saveOriginalVideo(from sourceURL: URL, id: UUID) -> String? {
        let filename = "\(id.uuidString)_original.mp4"
        let dest = originalsDir.appendingPathComponent(filename)
        do {
            if fileManager.fileExists(atPath: dest.path) {
                try fileManager.removeItem(at: dest)
            }
            try fileManager.copyItem(at: sourceURL, to: dest)
            return filename
        } catch {
            dlog("❌ VideoStorageManager: Failed to save original — \(error)")
            return nil
        }
    }

    /// 처리 완료 영상 URL 반환 (VideoProcessingEngine이 직접 이 경로에 씀)
    func processedVideoURL(for id: UUID) -> URL {
        processedDir.appendingPathComponent("\(id.uuidString)_processed.mp4")
    }

    // MARK: - Load

    func originalVideoURL(filename: String) -> URL? {
        let url = originalsDir.appendingPathComponent(filename)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func processedVideoURL(filename: String) -> URL? {
        let url = processedDir.appendingPathComponent(filename)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - Existence Checks

    func originalExists(filename: String) -> Bool {
        fileManager.fileExists(atPath: originalsDir.appendingPathComponent(filename).path)
    }

    func processedExists(filename: String) -> Bool {
        fileManager.fileExists(atPath: processedDir.appendingPathComponent(filename).path)
    }

    func thumbnailExists(filename: String) -> Bool {
        fileManager.fileExists(atPath: thumbnailsDir.appendingPathComponent(filename).path)
    }

    /// v1.2 (2026-06 실사용 점검): originals 디렉토리의 전체 파일명 목록 — 메타데이터 유실 시 고아 원본 회수용.
    func allOriginalFilenames() -> [String] {
        (try? fileManager.contentsOfDirectory(atPath: originalsDir.path)) ?? []
    }

    // MARK: - Thumbnail

    /// 영상 첫 프레임으로 썸네일 생성 (300px)
    /// iOS 18: copyCGImage(at:) deprecated → async image(at:)로 전환 (호출부는 모두 async 컨텍스트).
    func generateThumbnail(from videoURL: URL, id: UUID) async -> String? {
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 300, height: 300)

        do {
            let cgImage = try await generator.image(at: .zero).image
            let uiImage = UIImage(cgImage: cgImage)
            let filename = "\(id.uuidString)_thumb.jpg"
            let dest = thumbnailsDir.appendingPathComponent(filename)

            if let data = uiImage.jpegData(compressionQuality: 0.80) {
                try data.write(to: dest)
                return filename
            }
        } catch {
            dlog("❌ VideoStorageManager: Thumbnail failed — \(error)")
        }
        return nil
    }

    /// 썸네일 로드 (UUID)
    func loadThumbnail(for id: UUID) -> UIImage? {
        let filename = "\(id.uuidString)_thumb.jpg"
        return loadThumbnail(filename: filename)
    }

    /// 썸네일 로드 (파일명)
    func loadThumbnail(filename: String) -> UIImage? {
        let url = thumbnailsDir.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    // MARK: - Delete

    func deleteAllFiles(for id: UUID) {
        let patterns = [
            originalsDir.appendingPathComponent("\(id.uuidString)_original.mp4"),
            processedDir.appendingPathComponent("\(id.uuidString)_processed.mp4"),
            thumbnailsDir.appendingPathComponent("\(id.uuidString)_thumb.jpg")
        ]
        for url in patterns {
            try? fileManager.removeItem(at: url)
        }
    }

    // MARK: - Storage Info

    /// DiveVideos 폴더 총 크기 (bytes) — Studio 합산 표시용(사진+영상).
    var totalStorageSize: Int64 { Int64(directorySize(baseDir)) }

    var formattedStorageSize: String {
        let size = directorySize(baseDir)
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(size))
    }

    private func directorySize(_ url: URL) -> UInt64 {
        guard let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: UInt64 = 0
        for case let fileURL as URL in enumerator {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += UInt64(size)
            }
        }
        return total
    }
}

#endif
