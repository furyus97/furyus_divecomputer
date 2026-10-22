//
//  PhotoStorageManager.swift
//  DiveComputer
//
//  DiveCore Studio — 사진 파일 I/O 관리자
//  Documents/DivePhotos/ 내에 원본/편집/썸네일 저장
//

#if os(iOS)

import UIKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

nonisolated final class PhotoStorageManager {
    nonisolated(unsafe) static let shared = PhotoStorageManager()

    // MARK: - Directory Structure

    private let baseDir = "DivePhotos"
    private let originalsDir = "originals"
    private let editedDir = "edited"
    private let thumbnailsDir = "thumbnails"

    private var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    private var baseURL: URL { documentsURL.appendingPathComponent(baseDir) }
    private var originalsURL: URL { baseURL.appendingPathComponent(originalsDir) }
    private var editedURL: URL { baseURL.appendingPathComponent(editedDir) }
    private var thumbnailsURL: URL { baseURL.appendingPathComponent(thumbnailsDir) }

    private init() {
        createDirectories()
    }

    /// 필요한 디렉토리 구조 생성
    private func createDirectories() {
        let fm = FileManager.default
        for url in [originalsURL, editedURL, thumbnailsURL] {
            if !fm.fileExists(atPath: url.path) {
                try? fm.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
        // 대용량 다이브 사진/원본을 iCloud·기기 백업에서 제외(MED) — 백업 비대화 방지.
        var excludeURL = baseURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excludeURL.setResourceValues(values)
    }

    // MARK: - Save

    /// 원본 이미지 저장 → 파일명 반환
    /// JPEG 0.95 품질로 압축
    func saveOriginal(image: UIImage, id: UUID = UUID()) -> String? {
        let filename = "\(id.uuidString).jpg"
        let url = originalsURL.appendingPathComponent(filename)
        guard let data = image.jpegData(compressionQuality: 0.95) else { return nil }
        do {
            try data.write(to: url)
            // 썸네일 동시 생성
            saveThumbnail(image: image, id: id)
            return filename
        } catch {
            dlog("❌ PhotoStorage: Failed to save original — \(error)")
            return nil
        }
    }

    /// 편집된 이미지 저장
    func saveEdited(image: UIImage, id: UUID) -> String? {
        let filename = "\(id.uuidString)_edited.jpg"
        let url = editedURL.appendingPathComponent(filename)
        guard writeJPEG(image: image, to: url, quality: 0.92) else { return nil }
        return filename
    }

    /// 썸네일 생성 및 저장 (300px)
    @discardableResult
    func saveThumbnail(image: UIImage, id: UUID) -> String? {
        let filename = "\(id.uuidString)_thumb.jpg"
        let url = thumbnailsURL.appendingPathComponent(filename)
        guard let thumbImage = generateThumbnail(from: image, maxSize: 300),
              let data = thumbImage.jpegData(compressionQuality: 0.80) else { return nil }
        do {
            try data.write(to: url)
            return filename
        } catch {
            dlog("❌ PhotoStorage: Failed to save thumbnail — \(error)")
            return nil
        }
    }

    // MARK: - Load

    /// 배치/내보내기용 원본 로드
    /// ImageIO 디코딩 경로를 사용해 Data 전체 복사를 피하고, 필요 시 최대 해상도를 제한한다.
    func loadOriginalForProcessing(filename: String, maxDimension: CGFloat? = nil) -> UIImage? {
        let url = originalsURL.appendingPathComponent(filename)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }

        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? CGFloat ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? CGFloat ?? 0
        let originalMaxDimension = max(width, height)
        let targetMaxDimension = maxDimension.map { min($0, originalMaxDimension) } ?? originalMaxDimension

        let decodeOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
            kCGImageSourceShouldCache: false,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(targetMaxDimension))
        ] as CFDictionary

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, decodeOptions) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }

    func imagePixelSize(filename: String) -> CGSize? {
        let url = originalsURL.appendingPathComponent(filename)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? CGFloat,
              let height = properties[kCGImagePropertyPixelHeight] as? CGFloat else {
            return nil
        }
        return CGSize(width: width, height: height)
    }

    /// 썸네일 로드
    func loadThumbnail(filename: String) -> UIImage? {
        let url = thumbnailsURL.appendingPathComponent(filename)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    // MARK: - Existence Checks

    func originalExists(filename: String) -> Bool {
        FileManager.default.fileExists(atPath: originalsURL.appendingPathComponent(filename).path)
    }

    func editedExists(filename: String) -> Bool {
        FileManager.default.fileExists(atPath: editedURL.appendingPathComponent(filename).path)
    }

    func thumbnailExists(filename: String) -> Bool {
        FileManager.default.fileExists(atPath: thumbnailsURL.appendingPathComponent(filename).path)
    }

    /// v1.2 (2026-06 실사용 점검): originals 디렉토리의 전체 파일명 목록 — 메타데이터 유실 시 고아 원본 회수용.
    func allOriginalFilenames() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: originalsURL.path)) ?? []
    }

    /// 프로젝트 ID로 썸네일 로드 (편의 메서드)
    func loadThumbnail(for projectID: UUID) -> UIImage? {
        let filename = "\(projectID.uuidString)_thumb.jpg"
        return loadThumbnail(filename: filename)
    }

    // MARK: - Delete

    /// 프로젝트의 모든 이미지 파일 삭제
    func deleteAllFiles(for project: PhotoProject) {
        let fm = FileManager.default
        // 원본
        let origURL = originalsURL.appendingPathComponent(project.originalImageID)
        try? fm.removeItem(at: origURL)
        // 편집
        if let editedID = project.editedImageID {
            let editURL = editedURL.appendingPathComponent(editedID)
            try? fm.removeItem(at: editURL)
        }
        // 썸네일
        if let thumbID = project.thumbnailID {
            let thumbURL = thumbnailsURL.appendingPathComponent(thumbID)
            try? fm.removeItem(at: thumbURL)
        }
        // 표준 썸네일 파일명도 시도
        let defaultThumb = thumbnailsURL.appendingPathComponent("\(project.id.uuidString)_thumb.jpg")
        try? fm.removeItem(at: defaultThumb)
        // v1.1.2 (2026-06): 표준 편집본 파일명도 무조건 시도 — editedImageID가 nil이면(export 후 영속화 전 백그라운드 종료, 또는 sanitize로 nil) 수십 MB 편집본이 영구 고아로 남던 누수 차단. 썸네일 fallback과 동일 패턴.
        let defaultEdited = editedURL.appendingPathComponent("\(project.id.uuidString)_edited.jpg")
        try? fm.removeItem(at: defaultEdited)

        dlog("🗑 PhotoStorage: Deleted files for project \(project.id)")
    }

    // MARK: - Storage Info

    /// DivePhotos 폴더 총 크기 (bytes)
    var totalStorageSize: Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: baseURL, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    /// 저장소 크기를 사람이 읽을 수 있는 형식으로
    var formattedStorageSize: String {
        let bytes = totalStorageSize
        if bytes < 1024 * 1024 {
            return String(format: "%.0f KB", Double(bytes) / 1024.0)
        } else {
            return "\(UnitConversion.decimal(Double(bytes) / (1024.0 * 1024.0), fractionDigits: 1)) MB"
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func writeJPEG(image: UIImage, to url: URL, quality: CGFloat) -> Bool {
        let finalImage: CGImage
        if let cgImage = image.cgImage {
            finalImage = cgImage
        } else {
            let rendererFormat = UIGraphicsImageRendererFormat()
            rendererFormat.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: image.size, format: rendererFormat)
            let rendered = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }
            guard let cgImage = rendered.cgImage else { return false }
            finalImage = cgImage
        }

        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return false
        }

        let properties = [
            kCGImageDestinationLossyCompressionQuality: quality
        ] as CFDictionary
        CGImageDestinationAddImage(destination, finalImage, properties)
        return CGImageDestinationFinalize(destination)
    }

    /// 이미지를 maxSize로 다운스케일 (썸네일용)
    private func generateThumbnail(from image: UIImage, maxSize: CGFloat) -> UIImage? {
        let size = image.size
        let scale: CGFloat
        if size.width > size.height {
            scale = maxSize / size.width
        } else {
            scale = maxSize / size.height
        }
        if scale >= 1.0 { return image } // 이미 작으면 그대로
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    /// 스크린 해상도로 다운샘플 (실시간 미리보기용)
    @MainActor
    func downsampleForPreview(image: UIImage) -> UIImage? {
        let screenScale = UIScreen.main.scale
        let screenWidth = UIScreen.main.bounds.width * screenScale
        let size = image.size
        let scale = screenWidth / size.width
        if scale >= 1.0 { return image }
        let newSize = CGSize(width: size.width * scale, height: size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
}
#endif
