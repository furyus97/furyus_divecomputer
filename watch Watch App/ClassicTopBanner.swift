//
//  ClassicTopBanner.swift
//  watch Watch App
//
//  2.2 (2026-09-28, fix/classic-truncation) — 클래식(미니멀, Datum 플래그 OFF) 상단 배너 세 개(알람 · 안전정지 미완료 ·
//  배터리)의 기하. 최종 통합 비평이 레인 'before' 캡처에서 찾은 결함: 배너가 화면 폭 전체의 띠라 **시스템 시계 밑으로**
//  들어가 문구 끝이 가려졌다(시계는 앱이 그 위에 그릴 수 없는 영역이다). 영어 'SAFETY STOP INCOMPLETE'의 'ETE'가
//  실제 다이브 캡처(-WatchDisplayConfig로 클래식을 켠 실오버레이)에서 '8:19' 밑에 있었다.
//
//  배치: 배너의 **첫 줄은 헤더와 같은 시계 예약**(Spacer(minLength: 55) + 여백 8 → x ≤ W − 63)까지만 쓰고, 둘째 줄부터는
//  시계 아래(y ≥ 34)라 화면 폭 전체를 쓴다 — 시계를 비켜 가는 모양(오른쪽 위가 파인 상자). 세로 위치는 종전과 같다
//  (울트라 3에서 종전 배너 상자 위끝 y 22 → 20): 한 줄 배너는 헤더 행(제목·심박)만 덮고, 두 줄은 DEPTH 라벨 행까지,
//  세 줄(드묾)도 수심 숫자(글리프 위끝 y 65, 캡처 실측) 위에서 끝난다. 줄을 첫 줄에서 좁혀 전부 좁게 쓰면 흔한 치명
//  경보(수심계 한계 · NDL 0)가 세 줄이 되고 네 줄 로케일이 생겨 숫자를 덮는다 — 그래서 첫 줄만 좁힌다.
//
//  시계 영역은 두 출처의 합집합으로 잡는다: 문서(205×251 캔버스 x 150..193, y 8..28)와 이 레인의 울트라 3(49mm, 211×257pt,
//  watchOS 26) 캡처 실측(글리프 x 162..192.5, y 22.5..33.5). 오른쪽 끝에 붙은 시계라 폭이 달라도 W − 63은 양쪽에서 시계 왼쪽이다.
//  배너 위치는 안전 영역과 무관하게 캔버스 좌표로 고정한다(ReadyOverlayLayout과 같은 이유 — 안전 영역 높이는 기기마다 다르다).
//
//  Datum 플래그가 켜진 클래식과 V5는 이 배치를 쓰지 않는다(appliesClockNotch). Datum 클래식은 2.2 추가 결정 5(2026-09-28)에서
//  DatumTopBanner(Components/Datum)로 따로 그린다 — 줄 나누기(split)와 시계 예약(clockReserve 63)은 이 파일의 것을 그대로 쓴다.
//

import SwiftUI
import UIKit
#if os(watchOS)
import WatchKit
#endif

enum ClassicTopBannerLayout {
    // MARK: 적용 범위

    /// 시계를 비켜 가는 배치를 쓰는가 — 클래식이고 Datum 플래그가 꺼져 있을 때만. V5는 이 배너를 그리지 않고(칩으로 간다),
    ///   Datum 클래식의 배너는 DatumTopBanner다(채운 면 없음 — 2.2 추가 결정 5, DiveMainView.datumClassicBanners).
    static func appliesClockNotch(useLegacyLayout: Bool, datum: Bool) -> Bool {
        useLegacyLayout && !datum
    }

    // MARK: 캔버스 좌표(안전 영역 무시)

    /// 배너 스택의 위끝(y). 둘째 줄의 위끝 = 20 + 3 + 11.93 ≈ 34.9 — 시계 아래(문서 y 28 · 울트라 3 실측 33.5).
    static let stackTop: CGFloat = 20
    /// 오버레이 스택의 좌우 여백 — 스택을 함께 쓰는 토스트·HealthKit 안내가 이 값을 쓴다(DiveMainView). 배너는 이 안에서 6을 더 들여 x 10에서 시작한다.
    static let stackHorizontalPadding: CGFloat = 4
    /// 화면 좌우 끝 → 배너 상자(종전 스택 4 + 배너 6과 같다).
    static let outerInset: CGFloat = 10
    /// 헤더의 시계 예약 — `Spacer(minLength: 55)` + `.padding(.horizontal, 8)`. 첫 줄 상자의 오른쪽 끝은 x = W − 63(205 → 142, 211 → 148).
    static let clockReserve: CGFloat = 63
    static let paddingH: CGFloat = 8
    static let paddingV: CGFloat = 3
    static let cornerRadius: CGFloat = 6

    // MARK: 글자·아이콘

    static let fontSize: CGFloat = 10
    static let iconSize: CGFloat = 9
    static let iconSpacing: CGFloat = 4
    /// 알람·미완료 배너 아이콘 칸 — 9pt bold 삼각형 실측 11, 원 10.
    static let alarmIconWidth: CGFloat = 11
    /// 배터리 배너 아이콘 칸 — 9pt bold battery.25 · battery.50 실측 15(삼각형 11도 같은 칸에 둔다: 상태가 바뀌어도 글자가 움직이지 않게).
    static let batteryIconWidth: CGFloat = 15
    /// 확인(acknowledge) 체크 칸 — 8pt bold 실측 9.
    static let checkWidth: CGFloat = 9
    /// 둘째 줄 이후의 줄 수. 첫 줄 + 2 = 최대 세 줄, 상자 아래끝 20 + 6 + 3 × 11.93 ≈ 61.8.
    static let restLineLimit = 2
    /// 넘칠 때의 마지막 수단(종전 배너와 같다) — 10 × 0.8 = 8pt 하한. 실제 문구는 축소 없이 들어간다(ClassicTopBannerClockZoneTests).
    static let minimumScale: CGFloat = 0.8

    /// 뷰와 측정이 같은 글꼴을 쓴다 — SwiftUI `.system(size: 10, weight: .heavy, design: .rounded)`.
    static let measuringFont: UIFont = {
        let base = UIFont.systemFont(ofSize: fontSize, weight: .heavy)
        guard let d = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: d, size: fontSize)
    }()

    static var lineHeight: CGFloat { measuringFont.lineHeight }

    static func measure(_ s: String) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: measuringFont]).width
    }

    static var currentScreenWidth: CGFloat {
        #if os(watchOS)
        return WKInterfaceDevice.current().screenBounds.width
        #else
        return 205
        #endif
    }

    // MARK: 폭

    /// 첫 줄 상자 폭(x 10 … W − 63).
    static func headBoxWidth(screenWidth: CGFloat) -> CGFloat { screenWidth - clockReserve - outerInset }
    /// 둘째 줄 이후 상자 폭(x 10 … W − 10).
    static func fullBoxWidth(screenWidth: CGFloat) -> CGFloat { screenWidth - outerInset * 2 }

    /// 첫 줄 글자 폭 = 상자 − 여백 − 아이콘 − 간격 − (확인 표시가 있으면 간격 + 체크).
    static func headTextWidth(screenWidth: CGFloat, iconWidth: CGFloat, acknowledged: Bool) -> CGFloat {
        headBoxWidth(screenWidth: screenWidth) - paddingH * 2 - iconWidth - iconSpacing
            - (acknowledged ? iconSpacing + checkWidth : 0)
    }

    /// 둘째 줄 이후 글자 폭 — 아이콘 칸만큼 들여 첫 줄 글자와 왼쪽을 맞춘다.
    static func restTextWidth(screenWidth: CGFloat, iconWidth: CGFloat) -> CGFloat {
        fullBoxWidth(screenWidth: screenWidth) - paddingH * 2 - iconWidth - iconSpacing
    }

    // MARK: 줄 나누기

    struct Lines: Equatable {
        /// 시계 왼쪽 첫 줄.
        let head: String
        /// 시계 아래 나머지(없으면 빈 문자열 — 배너는 첫 줄 상자 하나다).
        let rest: String
        /// 첫 낱말 하나가 첫 줄 폭보다 넓어 minimumScale까지 줄여야 들어간다.
        let headScaled: Bool
        /// 낱말 경계로는 첫 줄을 만들 수 없어 글자 단위로 잘랐다(실제 문구에서는 도달하지 않는다 — 테스트가 확인).
        let characterBreak: Bool
    }

    /// 첫 줄에 들어가는 가장 긴 앞부분(탐욕)과 나머지. 끊을 수 있는 곳은 공백 뒤, 그리고 한중일 문자 사이
    ///   (공백 없는 문장 — 행두 금지 문자 앞은 끊지 않는다). 첫 낱말조차 안 들어가면 그 낱말을 minimumScale까지 줄여 첫 줄에
    ///   두고, 그래도 안 되면 마지막 수단으로 글자 단위로 자른다. 어느 경우에도 글자를 버리지 않는다(head + rest = 원문).
    static func split(_ text: String, headWidth: CGFloat, measure: (String) -> CGFloat) -> Lines {
        let chars = Array(text)
        func trimmedEnd(_ s: Substring) -> String { String(s).replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) }
        func trimmedStart(_ s: String) -> String { s.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression) }

        if measure(text) <= headWidth { return Lines(head: text, rest: "", headScaled: false, characterBreak: false) }

        // 끊을 수 있는 위치(이 인덱스 앞에서 끊는다).
        var breaks: [Int] = []
        for i in 1..<max(chars.count, 1) {
            let a = chars[i - 1], b = chars[i]
            if a == " " && b != " " { breaks.append(i); continue }
            if (isCJK(a) || isCJK(b)) && a != " " && b != " " && !noBreakBefore.contains(b) && !noBreakAfter.contains(a) {
                breaks.append(i)
            }
        }
        // 가장 긴 들어가는 앞부분.
        for i in breaks.reversed() {
            let head = trimmedEnd(String(chars[0..<i])[...])
            if !head.isEmpty && measure(head) <= headWidth {
                return Lines(head: head, rest: trimmedStart(String(chars[i...])), headScaled: false, characterBreak: false)
            }
        }
        // 첫 낱말이 첫 줄보다 넓다 — 줄여서 둔다.
        let firstBreak = breaks.first ?? chars.count
        let firstWord = trimmedEnd(String(chars[0..<firstBreak])[...])
        if measure(firstWord) * minimumScale <= headWidth {
            return Lines(head: firstWord, rest: trimmedStart(String(chars[firstBreak...])), headScaled: true, characterBreak: false)
        }
        // 마지막 수단: 글자 단위.
        var n = 1
        while n < chars.count && measure(String(chars[0..<(n + 1)])) <= headWidth { n += 1 }
        return Lines(head: String(chars[0..<n]), rest: trimmedStart(String(chars[n...])), headScaled: false, characterBreak: true)
    }

    /// 뷰가 쓰는 줄 나누기 — 런타임 글꼴로 잰다.
    static func lines(for text: String, iconWidth: CGFloat, acknowledged: Bool, screenWidth: CGFloat) -> Lines {
        // 1pt 여유: 측정과 렌더의 반올림 차이로 첫 줄이 말줄임되지 않게.
        split(text, headWidth: headTextWidth(screenWidth: screenWidth, iconWidth: iconWidth, acknowledged: acknowledged) - 1,
              measure: measure)
    }

    /// 배너 상자 높이(첫 줄 + 나머지 줄 수) — 세로 예산 검사용.
    static func boxHeight(restLines: Int, lineHeight: CGFloat) -> CGFloat {
        paddingV * 2 + lineHeight * CGFloat(1 + restLines)
    }

    // MARK: 한중일 줄바꿈

    static func isCJK(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(v)      // 히라가나 · 가타카나
            || (0x3400...0x4DBF).contains(v)      // 한자 확장 A
            || (0x4E00...0x9FFF).contains(v)      // 한자
            || (0xF900...0xFAFF).contains(v)
            || (0x3000...0x303F).contains(v)      // 한중일 문장 부호
            || (0xFF00...0xFFEF).contains(v)      // 전각
    }

    /// 줄 머리에 올 수 없는 문자(행두 금지) — 그 앞에서는 끊지 않는다.
    static let noBreakBefore: Set<Character> = ["、", "。", "，", "．", "・", "ー", "）", "」", "』", "：", "；", "！", "？", "%", "％", "·", ")", ":", ",", "."]
    /// 줄 끝에 올 수 없는 문자(행말 금지) — 그 뒤에서는 끊지 않는다.
    static let noBreakAfter: Set<Character> = ["（", "「", "『", "("]
}

/// 오른쪽 위가 파인 상자 — 첫 줄 띠(폭 headWidth)와 그 아래 전체 폭 몸통의 합집합. 둘을 **한 경로**로 채워 반투명 배경이
///   겹치는 곳에서 두 번 칠해지지 않는다(0이 아닌 감김 규칙).
struct ClassicTopBannerShape: Shape {
    var headWidth: CGFloat
    var headHeight: CGFloat
    var radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let corner = CGSize(width: radius, height: radius)
        if headWidth >= rect.width - 0.5 || headHeight >= rect.height - 0.5 {
            p.addRoundedRect(in: rect, cornerSize: corner, style: .continuous)
            return p
        }
        p.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY, width: headWidth, height: min(rect.height, headHeight + radius)),
                         cornerSize: corner, style: .continuous)
        p.addRoundedRect(in: CGRect(x: rect.minX, y: rect.minY + headHeight, width: rect.width, height: rect.height - headHeight),
                         cornerSize: corner, style: .continuous)
        return p
    }
}

/// 클래식 상단 배너 하나. 첫 줄은 시계 왼쪽, 나머지는 시계 아래 전체 폭.
struct ClassicTopBanner: View {
    let text: String
    let icon: String
    let iconWidth: CGFloat
    let foreground: Color
    /// 채움 색(점멸 배율까지 곱한 값).
    let background: Color
    var acknowledged: Bool = false
    var screenWidth: CGFloat = ClassicTopBannerLayout.currentScreenWidth

    private typealias L = ClassicTopBannerLayout

    var body: some View {
        let lines = L.lines(for: text, iconWidth: iconWidth, acknowledged: acknowledged, screenWidth: screenWidth)
        let headBox = L.headBoxWidth(screenWidth: screenWidth)
        let font = Font.system(size: L.fontSize, weight: .heavy, design: .rounded)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: L.iconSpacing) {
                Image(systemName: icon)
                    .font(.system(size: L.iconSize, weight: .bold))
                    .frame(width: iconWidth)
                Text(lines.head)
                    .font(font)
                    .lineLimit(1)
                    .minimumScaleFactor(L.minimumScale)
                    .frame(width: L.headTextWidth(screenWidth: screenWidth, iconWidth: iconWidth, acknowledged: acknowledged),
                           alignment: .leading)
                if acknowledged {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .opacity(0.7)
                        .frame(width: L.checkWidth)
                }
            }
            if !lines.rest.isEmpty {
                Text(lines.rest)
                    .font(font)
                    .lineLimit(L.restLineLimit)
                    .minimumScaleFactor(L.minimumScale)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: L.restTextWidth(screenWidth: screenWidth, iconWidth: iconWidth), alignment: .leading)
                    .padding(.leading, iconWidth + L.iconSpacing)
            }
        }
        .foregroundColor(foreground)
        .padding(.horizontal, L.paddingH)
        .padding(.vertical, L.paddingV)
        .frame(width: lines.rest.isEmpty ? headBox : L.fullBoxWidth(screenWidth: screenWidth), alignment: .leading)
        .background(
            ClassicTopBannerShape(headWidth: headBox, headHeight: L.paddingV + L.lineHeight, radius: L.cornerRadius)
                .fill(background)
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, L.outerInset - L.stackHorizontalPadding)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
    }
}
