//
//  VideoProjectModel.swift
//  DiveComputer
//
//  DiveCore Studio — 수중 영상 보정 프로젝트 모델
//  VideoProject, VideoResolution, VideoProcessingStatus
//

#if os(iOS)

import Foundation

// MARK: - Video Processing Status

/// 영상 처리 상태
enum VideoProcessingStatus: String, Codable {
    case idle           // 대기
    case importing      // 가져오는 중
    case processing     // 보정 처리 중
    case exporting      // 내보내는 중
    case completed      // 완료
    case failed         // 실패
}

// MARK: - Video Resolution

/// 영상 출력 해상도
enum VideoResolution: String, Codable, CaseIterable, Identifiable {
    case original = "original"
    case hd1080 = "1080p"
    case uhd4k = "4K"

    var id: String { rawValue }

    /// v2.1 (2026-09-22, 전체 점검): `rawValue`를 그대로 보여 첫 선택지가 모든 로케일(영어 포함)에서 소문자
    ///   'original'로 나왔다. '원본'은 이미 번역된 photo.original을 쓴다. 1080p·4K는 로케일과 무관한 규격 표기다.
    var localizedName: String {
        switch self {
        case .original: return "photo.original".localized
        case .hd1080, .uhd4k: return rawValue
        }
    }

    var icon: String {
        switch self {
        case .original: return "arrow.up.left.and.arrow.down.right"
        case .hd1080: return "tv"
        case .uhd4k: return "4k.tv"
        }
    }

    var pixelHeight: Int {
        switch self {
        case .original: return 0    // 원본 해상도 유지
        case .hd1080: return 1080
        case .uhd4k: return 2160
        }
    }
}

// MARK: - Video Project

/// 영상 보정 프로젝트
nonisolated struct VideoProject: Identifiable, Codable {
    var id: UUID = UUID()
    var originalVideoURL: String        // Documents/DiveVideos/originals/ 내 파일명
    var editedVideoURL: String?         // 처리 완료된 영상 파일명
    var thumbnailID: String?            // 첫 프레임 썸네일 (JPEG)
    var correctionParams: PhotoCorrectionParams = PhotoCorrectionParams()
    var watermarkSettings: WatermarkSettings = .default
    var linkedDiveLogID: UUID?          // DiveLog 연결
    var targetResolution: VideoResolution = .original
    var durationSeconds: Double = 0     // 영상 길이 (초)
    var processingStatus: VideoProcessingStatus = .idle
    var createdDate: Date = Date()
    var modifiedDate: Date = Date()

    /// 수정 시각 업데이트
    mutating func markModified() {
        modifiedDate = Date()
    }

    private enum CodingKeys: String, CodingKey {
        case id, originalVideoURL, editedVideoURL, thumbnailID
        case correctionParams, watermarkSettings, linkedDiveLogID
        case targetResolution, durationSeconds, processingStatus
        case createdDate, modifiedDate
    }

    init(
        id: UUID = UUID(),
        originalVideoURL: String,
        editedVideoURL: String? = nil,
        thumbnailID: String? = nil,
        correctionParams: PhotoCorrectionParams = PhotoCorrectionParams(),
        watermarkSettings: WatermarkSettings = .default,
        linkedDiveLogID: UUID? = nil,
        targetResolution: VideoResolution = .original,
        durationSeconds: Double = 0,
        processingStatus: VideoProcessingStatus = .idle,
        createdDate: Date = Date(),
        modifiedDate: Date = Date()
    ) {
        self.id = id
        self.originalVideoURL = originalVideoURL
        self.editedVideoURL = editedVideoURL
        self.thumbnailID = thumbnailID
        self.correctionParams = correctionParams
        self.watermarkSettings = watermarkSettings
        self.linkedDiveLogID = linkedDiveLogID
        self.targetResolution = targetResolution
        self.durationSeconds = durationSeconds
        self.processingStatus = processingStatus
        self.createdDate = createdDate
        self.modifiedDate = modifiedDate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.originalVideoURL = try container.decode(String.self, forKey: .originalVideoURL)
        self.editedVideoURL = try container.decodeIfPresent(String.self, forKey: .editedVideoURL)
        self.thumbnailID = try container.decodeIfPresent(String.self, forKey: .thumbnailID)
        self.correctionParams = try container.decodeIfPresent(PhotoCorrectionParams.self, forKey: .correctionParams) ?? PhotoCorrectionParams()
        self.watermarkSettings = try container.decodeIfPresent(WatermarkSettings.self, forKey: .watermarkSettings) ?? .default
        self.linkedDiveLogID = try container.decodeIfPresent(UUID.self, forKey: .linkedDiveLogID)
        self.targetResolution = try container.decodeIfPresent(VideoResolution.self, forKey: .targetResolution) ?? .original
        self.durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds) ?? 0
        self.processingStatus = try container.decodeIfPresent(VideoProcessingStatus.self, forKey: .processingStatus) ?? .idle
        self.createdDate = try container.decodeIfPresent(Date.self, forKey: .createdDate) ?? Date()
        self.modifiedDate = try container.decodeIfPresent(Date.self, forKey: .modifiedDate) ?? Date()
    }
}

#endif
