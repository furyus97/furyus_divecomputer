//
//  PhotoProjectModel.swift
//  DiveComputer
//
//  DiveCore Studio — 수중 사진 보정 프로젝트 모델
//  PhotoProject, PhotoCorrectionParams, CorrectionMode, WaterType
//

import Foundation

// MARK: - Correction Mode

/// 보정 모드: 자동 / 수동 / 수심 기반
enum CorrectionMode: String, Codable, CaseIterable, Identifiable {
    case auto = "auto"          // AI 자동 분석
    case manual = "manual"      // 수동 슬라이더
    case depthBased = "depth"   // DiveLog 수심 기반

    var id: String { rawValue }

    var localizedName: String {
        "photo.mode.\(rawValue)".localized
    }

    var icon: String {
        switch self {
        case .auto: return "wand.and.stars"
        case .manual: return "slider.horizontal.3"
        case .depthBased: return "water.waves.and.arrow.down"
        }
    }
}

// MARK: - Water Type

/// 수중 환경 타입 (색 보정 프리셋)
enum WaterType: String, Codable, CaseIterable, Identifiable {
    case tropical = "tropical"          // 열대 맑은 물 (카리브해, 몰디브)
    case temperate = "temperate"        // 온대 (지중해, 일본 남부)
    case coldGreen = "cold_green"       // 한류 녹조 (한국 동해, 북태평양)
    case murky = "murky"                // 탁한 물 (시야 < 3m)
    case deepBlue = "deep_blue"         // 심해 청색 (30m+)

    var id: String { rawValue }

    var localizedName: String {
        "photo.water.\(rawValue)".localized
    }

    var icon: String {
        switch self {
        case .tropical: return "sun.max.fill"
        case .temperate: return "cloud.sun.fill"
        case .coldGreen: return "leaf.fill"
        case .murky: return "aqi.medium"
        case .deepBlue: return "arrow.down.to.line"
        }
    }

    /// 기본 색온도 오프셋
    var baseColorTempOffset: Double {
        switch self {
        case .tropical: return 0.1
        case .temperate: return 0.2
        case .coldGreen: return 0.25
        case .murky: return 0.35
        case .deepBlue: return 0.4
        }
    }

    /// 기본 레드 채널 부스트
    var baseRedBoost: Double {
        switch self {
        case .tropical: return 0.15
        case .temperate: return 0.25
        case .coldGreen: return 0.3
        case .murky: return 0.4
        case .deepBlue: return 0.5
        }
    }
}

// MARK: - Enhancement Intensity

/// AI 보정 강도 프로파일 — 자연스러운 다큐멘터리 스타일 기본
// v1.1.4 (2026-06): nonisolated — 프로젝트 기본 격리(SWIFT_DEFAULT_ACTOR_ISOLATION=MainActor)로 이 순수
//   값 enum이 @MainActor로 추론되면, nonisolated struct PhotoCorrectionParams.profileScaled()(영상 export
//   off-main 경로 VideoEditorViewModel에서 호출)가 scaleFactor/캡을 참조할 때 'main actor 격리 프로퍼티 참조'
//   경고가 난다. 계산 프로퍼티는 전부 순수(self 스위치→상수)라 nonisolated가 정확하며, 이웃 값 타입
//   (WatermarkSettings/PhotoCorrectionParams/PhotoProject)과 일관.
nonisolated enum EnhancementIntensity: String, Codable, CaseIterable, Identifiable {
    case natural = "natural"        // 자연스러운 보정 (기본값) — 원래 이랬던 것처럼
    case balanced = "balanced"      // 중간 보정 — 약간의 색감 강화
    case enhanced = "enhanced"      // 강한 보정 — 눈에 띄는 색 복원

    var id: String { rawValue }

    /// v2.1 (2026-09-22, 전체 점검): 사진 편집기 세 모드 모두에 나오는 큰 선택 버튼인데 이름만 영어 리터럴이었다
    ///   (아래 설명 subtitle은 이미 14개 로케일로 번역돼 있었다).
    var localizedName: String {
        switch self {
        case .natural: return "photo.intensity.natural".localized
        case .balanced: return "photo.intensity.balanced".localized
        case .enhanced: return "photo.intensity.enhanced".localized
        }
    }

    var icon: String {
        switch self {
        case .natural: return "leaf.fill"
        case .balanced: return "slider.horizontal.3"
        case .enhanced: return "wand.and.stars"
        }
    }

    var subtitle: String {
        switch self {
        case .natural: return "photo.intensity.natural_desc".localized
        case .balanced: return "photo.intensity.balanced_desc".localized
        case .enhanced: return "photo.intensity.enhanced_desc".localized
        }
    }

    /// 전체 보정 스케일 팩터 (파라미터 곱셈)
    var scaleFactor: Double {
        switch self {
        case .natural: return 0.45       // 절반 이하 — 부드럽고 자연스러운 보정
        case .balanced: return 0.70      // 중간 — 적당히 눈에 띄는 보정
        case .enhanced: return 1.0       // 원래 계산된 값 그대로 (이전 버전 수준)
        }
    }

    /// 대비 최대 한도 (±% 기준)
    var contrastCap: Double {
        switch self {
        case .natural: return 0.10       // ±10%
        case .balanced: return 0.18      // ±18%
        case .enhanced: return 0.35      // ±35%
        }
    }

    /// 채도 최대 한도 (±% 기준)
    var saturationCap: Double {
        switch self {
        case .natural: return 0.08       // ±8%
        case .balanced: return 0.15      // ±15%
        case .enhanced: return 0.30      // ±30%
        }
    }

    /// Clarity 최대 한도
    var clarityCap: Double {
        switch self {
        case .natural: return 0.08       // 최소 clarity
        case .balanced: return 0.15      // 약간의 clarity
        case .enhanced: return 0.35      // 눈에 띄는 clarity
        }
    }

    /// Dehaze 최대 한도
    var dehazeCap: Double {
        switch self {
        case .natural: return 0.15       // 미세한 디헤이즈만
        case .balanced: return 0.30      // 중간 디헤이즈
        case .enhanced: return 0.60      // 강한 디헤이즈
        }
    }

    /// 샤프닝 스케일 (1.0 기준)
    var sharpenScale: Double {
        switch self {
        case .natural: return 0.3        // 절반 이하
        case .balanced: return 0.5       // 절반
        case .enhanced: return 0.85      // 거의 원래 수준
        }
    }
}

// MARK: - Watermark Style

/// 워터마크 스타일
enum WatermarkStyle: String, Codable, CaseIterable, Identifiable {
    case minimal = "minimal"          // "DiveCore" 텍스트만
    case detailed = "detailed"        // 로고 + 이름 + 다이빙 데이터
    case logoOnly = "logoOnly"        // DC 로고 마크만
    case diveLogCard = "diveLogCard"  // Suunto 스타일 풀카드 (프로파일 + 3컬럼 데이터)

    var id: String { rawValue }

    /// v2.0.1 (감사 3라운드): **영상에서 실제로 결과가 갈리는 스타일만.**
    ///   `VideoProject.linkedDiveLogID`는 저장소 전체에서 대입되는 곳이 없고(연결 UI는 사진에만 있다),
    ///   영상 경로는 WatermarkRenderer에 `log`를 넘기지 않는다. 그래서 `.detailed`는 diveInfo가 nil이라
    ///   'DiveCore' 한 줄로 강등되고 `.diveLogCard`는 fallthrough로 같은 그림이 된다 —
    ///   네 스타일 중 셋이 픽셀 단위로 동일했다. 골라도 아무것도 바뀌지 않는 선택지는 거짓말이다.
    static let videoSupported: [WatermarkStyle] = [.minimal, .logoOnly]

    var localizedName: String {
        "photo.watermark.style.\(rawValue)".localized
    }

    var icon: String {
        switch self {
        case .minimal: return "textformat.size"
        case .detailed: return "text.badge.checkmark"
        case .logoOnly: return "seal.fill"
        case .diveLogCard: return "rectangle.stack.badge.person.crop"
        }
    }
}

// MARK: - Watermark Settings

/// 워터마크 설정 (프로젝트별 저장)
nonisolated struct WatermarkSettings: Codable, Equatable {
    var enabled: Bool = true        // 워터마크 활성화
    var showLogo: Bool = true       // DC 로고 마크 표시
    var style: WatermarkStyle = .detailed  // 스타일
    var opacity: Double = 0.6       // 불투명도 (0.5~0.7)
    /// v2.0.1 (감사 P2, 개인정보): 다이브 사이트 위치명을 **사진 픽셀에 굽는가.** 기본 false.
    ///
    ///   `.diveLogCard` 스타일은 DiveLogShareCard를 사진 위에 풀스크린 합성하는데, 종전에는
    ///   `renderOverlay`를 옵션 없이 불러 기본값(showLocation·showGas·showSAC·showPressure 전부 true)이
    ///   그대로 적용됐다. log.location은 입수 GPS가 있으면 역지오코딩으로 **자동으로** 채워지므로
    ///   (사용자가 입력한 적이 없다) 도시·행정구역명이 공유 사진에 새겨졌고, 한 번 구워지면 되돌릴 수 없다.
    ///   공유 시트에는 showLocation 스위치가 있는데 워터마크 경로에는 없었다 — 그 비대칭을 없앤다.
    ///   v2.1 (2026-09-22, 전체 점검): 2.0.1은 이 플래그를 `.diveLogCard`에만 연결했고, **기본 스타일인 `.detailed`**는
    ///   여전히 위치명을 구웠다. 이제 `.detailed`도(WatermarkRenderer.detailedInfoParts) 편집기 프리뷰도 이 값을 따른다.
    var showLocation: Bool = false

    enum CodingKeys: String, CodingKey { case enabled, showLogo, style, opacity, showLocation }

    nonisolated static let `default` = WatermarkSettings()
}

/// v2.0.1 (출시 전 점검, 데이터 손실): **이전 빌드가 저장한 워터마크를 읽는다.**
///
///   `showLocation`은 2.0.1에서 추가된 필드다. 합성 Decodable은 기본값이 있어도 비옵셔널 키를 **요구**하므로,
///   2.0 (147)이 저장한 모든 사진·영상 프로젝트(`watermarkSettings` 키는 항상 있었다)가 keyNotFound로 디코딩에
///   실패했다. PhotoProject/VideoProject의 `decodeIfPresent(WatermarkSettings.self, …)`는 키가 **없을 때만** 기본값을
///   주고 키가 있는데 내용이 모자라면 그대로 던진다 → 배열 디코딩·요소별 구제가 모두 실패 → 보정값·워터마크·
///   업스케일·생성일이 초기화된 빈 프로젝트로 재생성됐다(원본 파일과 로그 연결만 남음).
///   모든 필드를 `decodeIfPresent ?? 기본값`으로 읽는다. 인코딩은 합성 그대로(키 5개). 멤버와이즈 이니셜라이저를
///   지키려고 확장에 둔다(BatchProcessingView가 `WatermarkSettings(enabled:)`를 쓴다). 필드를 추가할 때 여기도 추가할 것.
extension WatermarkSettings {
    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = WatermarkSettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? fallback.enabled
        showLogo = try c.decodeIfPresent(Bool.self, forKey: .showLogo) ?? fallback.showLogo
        style = try c.decodeIfPresent(WatermarkStyle.self, forKey: .style) ?? fallback.style
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? fallback.opacity
        showLocation = try c.decodeIfPresent(Bool.self, forKey: .showLocation) ?? fallback.showLocation
    }
}

// MARK: - Photo Correction Params

/// 사진 보정 파라미터 (슬라이더 값들)
nonisolated struct PhotoCorrectionParams: Codable, Equatable {
    // 기본 보정 (Free)
    var redChannel: Double = 0.0        // -1.0~1.0 (Red 복원)
    var contrast: Double = 0.0          // -1.0~1.0
    var saturation: Double = 0.0        // -1.0~1.0

    // 고급 보정 (Pro)
    var colorTemperature: Double = 0.0  // -1.0~1.0 (색온도 따뜻↔차가운)
    var clarity: Double = 0.0           // 0.0~1.0 (로컬 대비)
    var dehaze: Double = 0.0            // 0.0~1.0 (탁함 제거)
    var greenChannel: Double = 0.0      // -1.0~1.0
    var blueChannel: Double = 0.0       // -1.0~1.0
    var brightness: Double = 0.0        // -1.0~1.0
    var whiteBalance: Double = 0.0      // -1.0~1.0 (미세 WB)
    var denoiseStrength: Double = 0.0   // 0.0~1.0 (AI 노이즈 제거 강도)

    // 메타데이터
    var correctionMode: CorrectionMode = .manual
    var waterType: WaterType = .tropical
    var estimatedDepth: Double? = nil   // 연결된 로그의 평균 수심
    var autoIntensity: Double = 1.0     // 자동 보정 강도 (0.0~1.5) — deprecated, enhancementIntensity 사용
    var autoWaterTypeDetection: Bool = true  // AI 자동 수중환경 감지 (false → 수동 선택)
    var enhancementIntensity: EnhancementIntensity = .natural  // 보정 강도 프로파일 (기본: Natural)

    /// 모든 파라미터가 기본값인지 확인
    var isDefault: Bool {
        redChannel == 0 && contrast == 0 && saturation == 0 &&
        colorTemperature == 0 && clarity == 0 && dehaze == 0 &&
        greenChannel == 0 && blueChannel == 0 && brightness == 0 &&
        whiteBalance == 0 && denoiseStrength == 0
    }

    /// 모든 값을 0으로 리셋
    mutating func reset() {
        redChannel = 0; contrast = 0; saturation = 0
        colorTemperature = 0; clarity = 0; dehaze = 0
        greenChannel = 0; blueChannel = 0; brightness = 0
        whiteBalance = 0; denoiseStrength = 0; autoIntensity = 1.0
    }

    /// EnhancementIntensity 프로파일 스케일/캡 적용 — 사진·영상 공통 단일 소스.
    /// v1.1.2 (2026-06): 기존엔 PhotoEditorViewModel.applyEnhancementProfile에만 있어 영상 경로가
    ///   강도 프로파일을 적용하지 않았다(Natural/Balanced/Enhanced 선택이 영상에 무효). 영상도 이
    ///   메서드로 동일 스케일/캡을 적용해 선택이 영상 export에 반영되게 한다.
    /// Manual: 사용자 슬라이더 존중(캡만), Auto/Depth: 전체 스케일 + 캡.
    func profileScaled() -> PhotoCorrectionParams {
        func clamp(_ v: Double, _ limit: Double) -> Double { max(-limit, min(limit, v)) }
        let intensity = enhancementIntensity
        let scale = intensity.scaleFactor
        var p = self
        if correctionMode == .manual {
            p.contrast = clamp(p.contrast, intensity.contrastCap)
            p.saturation = clamp(p.saturation, intensity.saturationCap)
            p.clarity = min(p.clarity, intensity.clarityCap)
            p.dehaze = min(p.dehaze, intensity.dehazeCap)
        } else {
            p.redChannel *= scale
            p.greenChannel *= scale
            p.blueChannel *= scale
            p.colorTemperature *= scale
            p.brightness *= scale
            p.contrast = clamp(p.contrast * scale, intensity.contrastCap)
            p.saturation = clamp(p.saturation * scale, intensity.saturationCap)
            p.clarity = min(p.clarity * scale, intensity.clarityCap)
            p.dehaze = min(p.dehaze * scale, intensity.dehazeCap)
        }
        return p
    }
}

// MARK: - Photo Project

/// 사진 보정 프로젝트
nonisolated struct PhotoProject: Identifiable, Codable {
    var id: UUID = UUID()
    var originalImageID: String         // 파일명 (Documents/DivePhotos/originals/)
    var editedImageID: String?          // 내보낸 파일명
    var thumbnailID: String?            // 300px 썸네일
    var correctionParams: PhotoCorrectionParams = PhotoCorrectionParams()
    var watermarkSettings: WatermarkSettings = .default  // 워터마크 설정
    var linkedDiveLogID: UUID?          // DiveLog 연결
    var upscaleRatio: Int = 1           // AI 업스케일 배율 (1, 2, 4)
    var aiProcessingApplied: Bool = false  // AI Auto 파이프라인 적용 여부
    var createdDate: Date = Date()
    var modifiedDate: Date = Date()

    /// 수정 시각 업데이트
    mutating func markModified() {
        modifiedDate = Date()
    }

    private enum CodingKeys: String, CodingKey {
        case id, originalImageID, editedImageID, thumbnailID
        case correctionParams, watermarkSettings, linkedDiveLogID
        case upscaleRatio, aiProcessingApplied, createdDate, modifiedDate
    }

    init(
        id: UUID = UUID(),
        originalImageID: String,
        editedImageID: String? = nil,
        thumbnailID: String? = nil,
        correctionParams: PhotoCorrectionParams = PhotoCorrectionParams(),
        watermarkSettings: WatermarkSettings = .default,
        linkedDiveLogID: UUID? = nil,
        upscaleRatio: Int = 1,
        aiProcessingApplied: Bool = false,
        createdDate: Date = Date(),
        modifiedDate: Date = Date()
    ) {
        self.id = id
        self.originalImageID = originalImageID
        self.editedImageID = editedImageID
        self.thumbnailID = thumbnailID
        self.correctionParams = correctionParams
        self.watermarkSettings = watermarkSettings
        self.linkedDiveLogID = linkedDiveLogID
        self.upscaleRatio = upscaleRatio
        self.aiProcessingApplied = aiProcessingApplied
        self.createdDate = createdDate
        self.modifiedDate = modifiedDate
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.originalImageID = try container.decode(String.self, forKey: .originalImageID)
        self.editedImageID = try container.decodeIfPresent(String.self, forKey: .editedImageID)
        self.thumbnailID = try container.decodeIfPresent(String.self, forKey: .thumbnailID)
        self.correctionParams = try container.decodeIfPresent(PhotoCorrectionParams.self, forKey: .correctionParams) ?? PhotoCorrectionParams()
        self.watermarkSettings = try container.decodeIfPresent(WatermarkSettings.self, forKey: .watermarkSettings) ?? .default
        self.linkedDiveLogID = try container.decodeIfPresent(UUID.self, forKey: .linkedDiveLogID)
        self.upscaleRatio = try container.decodeIfPresent(Int.self, forKey: .upscaleRatio) ?? 1
        self.aiProcessingApplied = try container.decodeIfPresent(Bool.self, forKey: .aiProcessingApplied) ?? false
        self.createdDate = try container.decodeIfPresent(Date.self, forKey: .createdDate) ?? Date()
        self.modifiedDate = try container.decodeIfPresent(Date.self, forKey: .modifiedDate) ?? Date()
    }
}
