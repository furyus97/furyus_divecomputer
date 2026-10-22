//
//  WatermarkRenderer.swift
//  DiveComputer
//
//  DiveCore Studio — 브랜드 워터마크 렌더링 엔진
//  CoreGraphics 기반: 자동 대비 분석, 프로그래밍 방식 로고, 다이빙 정보 합성
//  Export 시 원본 해상도 유지, GPU 가속 UIGraphicsImageRenderer 사용
//

#if os(iOS)

import UIKit
import CoreGraphics

// MARK: - Watermark Dive Info

/// 워터마크에 표시할 다이빙 데이터 DTO
struct WatermarkDiveInfo {
    let depth: String       // "22.3m"
    let duration: String    // "41min"
    let location: String?   // "제주도"
    let diveMode: String?   // "Scuba"

    /// DiveLog에서 변환
    ///
    /// v1.1.7 (2026-09 감사): 수심이 `String(format: "%.1fm", …)`로 하드코딩돼 있어 단위를 피트로 쓰는
    ///   사용자도 내보낸 사진/영상에 미터 값이 구워졌다(앱의 다른 모든 화면은 UnitConversion.formatDepth 사용).
    ///   워터마크는 공유되는 산출물이라 되돌릴 수 없다. 분("min")도 하드코딩 영어였다.
    ///   워터마크는 뷰모델 밖(내보내기 파이프라인·프리뷰)에서도 생성돼 설정 주입 경로가 없으므로,
    ///   단일 소스인 appSettings에서 직접 읽는다(호출부가 알고 있으면 depthUnit으로 주입).
    static func from(_ log: DiveLog, depthUnit: DepthUnit? = nil) -> WatermarkDiveInfo {
        let unit = depthUnit ?? persistedDepthUnit
        let depthStr = UnitConversion.formatDepth(log.maxDepth, unit: unit)
        let mins = Int(log.duration) / 60
        let durationStr = "\(mins)\("unit.min".localized)"
        return WatermarkDiveInfo(
            depth: depthStr,
            duration: durationStr,
            location: log.location,
            diveMode: log.diveMode?.localizedName
        )
    }

    /// 저장된 사용자 단위 설정(iPhoneDiveViewModel.saveSettings가 쓰는 "appSettings" 블롭).
    /// 읽기 실패 시 미터 — 기존 동작과 동일한 보수적 기본값.
    private static var persistedDepthUnit: DepthUnit {
        guard let data = UserDefaults.standard.data(forKey: "appSettings"),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return .meters
        }
        return settings.depthUnit
    }
}

// MARK: - Watermark Renderer

/// 브랜드 워터마크 합성 엔진 (stateless, per-export 인스턴스)
nonisolated final class WatermarkRenderer {

    // MARK: - Public API

    /// 워터마크를 이미지에 합성
    /// - Parameters:
    ///   - image: 보정 완료된 원본 해상도 UIImage
    ///   - settings: 워터마크 설정
    ///   - diveInfo: 연결된 다이빙 정보 (nil이면 앱 이름만 표시)
    ///   - log: diveLogCard 스타일 합성에 필요한 풀 DiveLog (옵션)
    /// - Returns: 워터마크가 합성된 UIImage (원본 해상도 유지)
    func apply(
        to image: UIImage,
        settings: WatermarkSettings,
        diveInfo: WatermarkDiveInfo?,
        log: DiveLog? = nil
    ) -> UIImage {
        guard settings.enabled else { return image }

        // diveLogCard 스타일은 SwiftUI 카드 풀스크린 합성으로 별도 처리
        if settings.style == .diveLogCard, let log = log {
            return composeDiveLogCard(over: image, log: log, settings: settings)
        }

        return autoreleasepool {
            guard let overlay = makeOverlay(
                size: image.size,
                scale: image.scale,
                settings: settings,
                diveInfo: diveInfo,
                backgroundImage: image
            ) else {
                return image
            }

            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
            return renderer.image { _ in
                image.draw(at: .zero)
                overlay.draw(at: .zero)
            }
        }
    }

    /// SwiftUI DiveLogShareCard를 사진 위에 풀스크린 합성
    ///
    /// v2.0.1 (감사 P2, 개인정보): 종전에는 `renderOverlay`를 **옵션 없이** 불러 기본값이 그대로 적용됐다
    ///   (`persistedUnits`는 단위 둘만 덮어쓴 새 ShareCardOptions라 showLocation·showGas·showSAC·
    ///   showPressure가 전부 true). 그래서 역지오코딩으로 자동 채워진 위치명이 사진 픽셀에 구워졌고,
    ///   공유 시트에는 있는 스위치가 워터마크 경로에는 없었다. 이제 WatermarkSettings를 통해 전달한다.
    private func composeDiveLogCard(over image: UIImage, log: DiveLog, settings: WatermarkSettings) -> UIImage {
        let opacity = settings.opacity
        var options = ShareCardOptions.persistedUnits
        options.showLocation = settings.showLocation
        // ImageRenderer는 SwiftUI View body 평가가 필요 → MainActor 격리 보장 필요
        var overlay: UIImage?
        if Thread.isMainThread {
            overlay = MainActor.assumeIsolated {
                DiveLogShareCard.renderOverlay(for: log, size: image.size, scale: image.scale, options: options)
            }
        } else {
            DispatchQueue.main.sync {
                overlay = MainActor.assumeIsolated {
                    DiveLogShareCard.renderOverlay(for: log, size: image.size, scale: image.scale, options: options)
                }
            }
        }
        guard let overlayImage = overlay else { return image }

        return autoreleasepool {
            let format = UIGraphicsImageRendererFormat()
            format.scale = image.scale
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
            return renderer.image { _ in
                image.draw(at: .zero)
                overlayImage.draw(at: .zero, blendMode: .normal, alpha: CGFloat(opacity))
            }
        }
    }

    /// 투명 배경 워터마크 오버레이 생성 (영상 프레임 합성/프리뷰 공유용)
    func makeOverlay(
        size imageSize: CGSize,
        scale: CGFloat = 1.0,
        settings: WatermarkSettings,
        diveInfo: WatermarkDiveInfo?,
        backgroundImage: UIImage? = nil
    ) -> UIImage? {
        guard settings.enabled else { return nil }

        return autoreleasepool {
            let shortEdge = min(imageSize.width, imageSize.height)

            // 해상도 비례 스케일링 (v2: 가시성 개선 — 상한/하한/계수 상향)
            // 1080p → 60px, 4K → 108px, 8K → 200px
            let logoSize = max(60, min(200, shortEdge * 0.05))
            let nameFontSize = logoSize * 0.55
            let infoFontSize = logoSize * 0.45
            let margin = shortEdge * 0.025

            // 자동 대비 분석
            let brightness = backgroundImage.map { analyzeBottomBrightness(of: $0) } ?? 0.5
            let isDark = brightness <= 0.45

            let mainColor: UIColor = isDark
                ? .white.withAlphaComponent(settings.opacity)
                : .black.withAlphaComponent(settings.opacity)
            let shadowColor: UIColor = isDark
                ? .black.withAlphaComponent(0.4)
                : .white.withAlphaComponent(0.3)

            // 텍스트 빌드
            let nameFont = UIFont.systemFont(ofSize: nameFontSize, weight: .bold)
            let infoFont = UIFont.systemFont(ofSize: infoFontSize, weight: .medium)

            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            format.opaque = false

            let renderer = UIGraphicsImageRenderer(size: imageSize, format: format)
            return renderer.image { ctx in
                let cgCtx = ctx.cgContext

                switch settings.style {
                case .logoOnly:
                    let enlargedLogo = logoSize * 1.5
                    let logoCenter = CGPoint(
                        x: imageSize.width / 2,
                        y: imageSize.height - margin - enlargedLogo / 2
                    )
                    if settings.showLogo {
                        drawLogoMark(
                            in: cgCtx,
                            center: logoCenter,
                            size: enlargedLogo,
                            color: mainColor,
                            shadowColor: shadowColor
                        )
                    }

                case .diveLogCard:
                    // 풀카드는 별도 패스 — DiveLogShareCard SwiftUI View를 UIImage로 캡처 후 합성
                    // (외부에서 합성 이미지 inject 또는 fallback to detailed)
                    fallthrough
                case .minimal, .detailed:
                    // v2.1 (2026-09-22, 전체 점검): 한 줄이 이미지 폭을 넘으면 줄 전체(로고·글자)를 같은 비율로 줄인다.
                    //   종전에는 폭 검사 없이 가운데 정렬만 해서, 좁은 세로 사진·작은 이미지에서 startX가 음수가 되고
                    //   글자가 양쪽 가장자리 밖으로 잘려 나갔다(구워진 픽셀이라 되돌릴 수 없다).
                    var markSize = logoSize
                    var lineNameFont = nameFont
                    var lineInfoFont = infoFont
                    var watermarkAttrText = buildWatermarkText(
                        style: settings.style,
                        diveInfo: diveInfo,
                        showLocation: settings.showLocation,
                        nameFont: lineNameFont,
                        infoFont: lineInfoFont,
                        color: mainColor
                    )
                    var textSize = watermarkAttrText.size()
                    var totalWidth = (settings.showLogo ? markSize + lineNameFont.pointSize * 0.4 : 0) + textSize.width
                    // 시스템 글꼴은 작은 크기에서 상대적으로 넓어져(광학 크기) 한 번의 비례 축소로 모자랄 수 있다 — 최대 3회 다시 잰다.
                    let availableWidth = imageSize.width - margin * 2
                    var lineScale: CGFloat = 1
                    for _ in 0..<3 {
                        let fit = Self.fitScale(contentWidth: totalWidth, availableWidth: availableWidth)
                        guard fit < 1 else { break }
                        lineScale *= fit
                        markSize = logoSize * lineScale
                        lineNameFont = nameFont.withSize(nameFont.pointSize * lineScale)
                        lineInfoFont = infoFont.withSize(infoFont.pointSize * lineScale)
                        watermarkAttrText = buildWatermarkText(
                            style: settings.style,
                            diveInfo: diveInfo,
                            showLocation: settings.showLocation,
                            nameFont: lineNameFont,
                            infoFont: lineInfoFont,
                            color: mainColor
                        )
                        textSize = watermarkAttrText.size()
                        totalWidth = (settings.showLogo ? markSize + lineNameFont.pointSize * 0.4 : 0) + textSize.width
                    }
                    let shadowAttrText = buildWatermarkText(
                        style: settings.style,
                        diveInfo: diveInfo,
                        showLocation: settings.showLocation,
                        nameFont: lineNameFont,
                        infoFont: lineInfoFont,
                        color: shadowColor
                    )

                    let startX = (imageSize.width - totalWidth) / 2
                    let baselineY = imageSize.height - margin - max(markSize, textSize.height)

                    if settings.showLogo {
                        let logoCenter = CGPoint(
                            x: startX + markSize / 2,
                            y: baselineY + markSize / 2
                        )
                        drawLogoMark(
                            in: cgCtx,
                            center: logoCenter,
                            size: markSize,
                            color: mainColor,
                            shadowColor: shadowColor
                        )
                    }

                    let textX = settings.showLogo ? startX + markSize + lineNameFont.pointSize * 0.4 : startX
                    let textY = baselineY + (max(markSize, textSize.height) - textSize.height) / 2

                    let shadowOffset: CGFloat = max(1, markSize * 0.03)
                    shadowAttrText.draw(at: CGPoint(x: textX + shadowOffset, y: textY + shadowOffset))

                    watermarkAttrText.draw(at: CGPoint(x: textX, y: textY))
                }
            }
        }
    }

    // MARK: - Auto Contrast Analysis

    /// 이미지 하단 15% 영역의 평균 밝기 분석
    private func analyzeBottomBrightness(of image: UIImage, stripRatio: CGFloat = 0.15) -> CGFloat {
        // 분석용 200px 다운샘플
        let sampleWidth: CGFloat = 200
        let scale = sampleWidth / image.size.width
        let sampleSize = CGSize(
            width: sampleWidth,
            height: image.size.height * scale
        )

        let sampleFormat = UIGraphicsImageRendererFormat()
        sampleFormat.scale = 1.0
        let sampleRenderer = UIGraphicsImageRenderer(size: sampleSize, format: sampleFormat)
        let sampled = sampleRenderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: sampleSize))
        }

        guard let cgImage = sampled.cgImage else { return 0.5 }

        // 하단 stripRatio (15%) 크롭
        let stripHeight = Int(CGFloat(cgImage.height) * stripRatio)
        guard stripHeight > 0 else { return 0.5 }
        let startY = cgImage.height - stripHeight
        let rect = CGRect(x: 0, y: startY, width: cgImage.width, height: stripHeight)

        guard let cropped = cgImage.cropping(to: rect),
              let data = cropped.dataProvider?.data,
              let ptr = CFDataGetBytePtr(data) else { return 0.5 }

        let bytesPerPixel = cropped.bitsPerPixel / 8
        let bytesPerRow = cropped.bytesPerRow
        guard bytesPerPixel >= 3 else { return 0.5 }
        let width = cropped.width
        let height = stripHeight
        let totalPixels = width * height

        var totalBrightness: Double = 0
        for row in 0..<height {
            let rowBase = row * bytesPerRow
            for col in 0..<width {
                let offset = rowBase + col * bytesPerPixel
                let r = Double(ptr[offset]) / 255.0
                let g = Double(ptr[offset + 1]) / 255.0
                let b = Double(ptr[offset + 2]) / 255.0
                // ITU-R BT.709 perceived luminance
                totalBrightness += 0.2126 * r + 0.7152 * g + 0.0722 * b
            }
        }

        return CGFloat(totalBrightness / Double(max(1, totalPixels)))
    }

    // MARK: - App Icon Logo

    /// 앱 아이콘을 워터마크 로고로 렌더링
    private func drawLogoMark(
        in context: CGContext,
        center: CGPoint,
        size: CGFloat,
        color: UIColor,
        shadowColor: UIColor
    ) {
        let logoRect = CGRect(
            x: center.x - size / 2,
            y: center.y - size / 2,
            width: size,
            height: size
        )

        // 앱 아이콘 로드 (DiveCoreLogo 에셋)
        if let appIcon = UIImage(named: "DiveCoreLogo") {
            context.saveGState()

            // 드롭 섀도
            context.setShadow(
                offset: CGSize(width: 0, height: size * 0.03),
                blur: size * 0.1,
                color: shadowColor.cgColor
            )

            // 라운드 클리핑 (앱 아이콘 모서리)
            let cornerRadius = size * 0.22
            let roundedPath = UIBezierPath(roundedRect: logoRect, cornerRadius: cornerRadius)
            context.addPath(roundedPath.cgPath)
            context.clip()

            // 아이콘 그리기 (원본 색상 유지, opacity 적용)
            context.setAlpha(color.cgColor.alpha)
            appIcon.draw(in: logoRect)

            context.restoreGState()
        } else {
            // 폴백: "DC" 텍스트 모노그램
            drawFallbackLogo(in: context, center: center, size: size, color: color, shadowColor: shadowColor)
        }
    }

    /// 앱 아이콘 로드 실패 시 폴백 로고
    private func drawFallbackLogo(
        in context: CGContext,
        center: CGPoint,
        size: CGFloat,
        color: UIColor,
        shadowColor: UIColor
    ) {
        let circleRect = CGRect(
            x: center.x - size / 2,
            y: center.y - size / 2,
            width: size,
            height: size
        )

        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: size * 0.02),
            blur: size * 0.08,
            color: shadowColor.cgColor
        )

        // 원형 배경
        context.setFillColor(color.withAlphaComponent(0.08).cgColor)
        context.fillEllipse(in: circleRect)
        context.setStrokeColor(color.withAlphaComponent(0.25).cgColor)
        context.setLineWidth(max(1, size * 0.035))
        context.strokeEllipse(in: circleRect)
        context.restoreGState()

        // "DC" 텍스트
        let dcFont = UIFont.systemFont(ofSize: size * 0.42, weight: .heavy)
        let dcText = "DC" as NSString
        let dcAttrs: [NSAttributedString.Key: Any] = [
            .font: dcFont,
            .foregroundColor: color
        ]
        let dcSize = dcText.size(withAttributes: dcAttrs)
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: 1), blur: max(1, size * 0.04), color: shadowColor.cgColor)
        dcText.draw(
            at: CGPoint(x: center.x - dcSize.width / 2, y: center.y - dcSize.height / 2),
            withAttributes: dcAttrs
        )
        context.restoreGState()
    }

    // MARK: - Fit / Detailed Info (프리뷰·내보내기 단일 소스)

    /// 내용 폭이 가용 폭을 넘을 때 줄 전체에 곱할 축소 비율(넘지 않으면 1).
    nonisolated static func fitScale(contentWidth: CGFloat, availableWidth: CGFloat) -> CGFloat {
        guard contentWidth > 0, availableWidth > 0, contentWidth.isFinite, availableWidth.isFinite else { return 1 }
        return min(1, availableWidth / contentWidth)
    }

    /// `.detailed` 스타일의 다이브 정보 조각 사이 구분자.
    nonisolated static let detailedInfoSeparator = " \u{2022} "

    /// `.detailed` 스타일에 구워지는 다이브 정보 조각 — **내보내기와 편집기 프리뷰가 같은 함수를 쓴다.**
    ///
    /// v2.1 (2026-09-22, 전체 점검, 개인정보): 종전 `.detailed` 경로는 `settings.showLocation`을 읽지 않고
    ///   `info.location`을 그대로 붙였다. v2.0.1은 이 플래그를 `.diveLogCard` 합성(composeDiveLogCard)에만 연결했는데,
    ///   새 프로젝트의 기본 스타일이 바로 `.detailed`라서 역지오코딩으로 **자동** 채워진 도시·행정구역명이 기본 설정 그대로
    ///   사진 픽셀에 구워졌다(한 번 구워지면 되돌릴 수 없다). 편집기 프리뷰는 수심·시간만 그려서 사용자는 저장된 파일에서야
    ///   알 수 있었다. 이제 위치는 showLocation이 켜졌을 때만 들어가고, 프리뷰도 이 조각을 그대로 그린다.
    nonisolated static func detailedInfoParts(_ info: WatermarkDiveInfo, showLocation: Bool) -> [String] {
        var parts: [String] = [info.depth, info.duration]
        if showLocation, let loc = info.location, !loc.isEmpty { parts.append(loc) }
        if let mode = info.diveMode, !mode.isEmpty { parts.append(mode) }
        return parts
    }

    // MARK: - Watermark Text Builder

    /// 스타일별 워터마크 Attributed String 생성
    private func buildWatermarkText(
        style: WatermarkStyle,
        diveInfo: WatermarkDiveInfo?,
        showLocation: Bool,
        nameFont: UIFont,
        infoFont: UIFont,
        color: UIColor
    ) -> NSAttributedString {
        let result = NSMutableAttributedString()

        // 앱 이름
        let nameAttrs: [NSAttributedString.Key: Any] = [
            .font: nameFont,
            .foregroundColor: color,
            .kern: nameFont.pointSize * 0.06
        ]
        result.append(NSAttributedString(string: "DiveCore", attributes: nameAttrs))

        // minimal 모드 또는 다이브 정보 없으면 여기서 종료
        guard style == .detailed, let info = diveInfo else {
            return result
        }

        // 구분선
        let sepAttrs: [NSAttributedString.Key: Any] = [
            .font: infoFont,
            .foregroundColor: color.withAlphaComponent(0.5)
        ]
        result.append(NSAttributedString(string: "  \u{2502}  ", attributes: sepAttrs))

        // 다이빙 데이터 (bullet separator)
        let infoAttrs: [NSAttributedString.Key: Any] = [
            .font: infoFont,
            .foregroundColor: color,
            .kern: infoFont.pointSize * 0.02
        ]

        // v2.1 (2026-09-22, 전체 점검): 위치는 showLocation일 때만 — detailedInfoParts 참고.
        let parts = Self.detailedInfoParts(info, showLocation: showLocation)
        let infoString = parts.joined(separator: Self.detailedInfoSeparator)
        result.append(NSAttributedString(string: infoString, attributes: infoAttrs))

        return result
    }
}
#endif
