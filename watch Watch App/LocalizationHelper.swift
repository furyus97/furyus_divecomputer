import Foundation
import SwiftUI

// MARK: - Localization Helper

extension String {
    // nonisolated: NSLocalizedString / 불변 static 사전 조회만 수행하는 순수 래퍼.
    //   DEFAULT_ACTOR_ISOLATION = MainActor 하에서 nonisolated 데이터 그래프(DiveAnalytics 등)가
    //   .localized를 호출하므로 nonisolated여야 한다.
    nonisolated var localized: String {
        let localizedString = NSLocalizedString(self, comment: "")
        if localizedString == self {
            return LocalizationHelper.translations[self] ?? self
        }
        return localizedString
    }

    nonisolated var watchLocalized: String {
        return self.localized
    }

    nonisolated func localizedWithFormat(_ arguments: CVarArg...) -> String {
        String(format: self.localized, arguments)
    }
}


// MARK: - 기본 한글 번역

struct LocalizationHelper {
    // v1.1.7 (2026-09 구조 정리): 한글 폴백 사전(165항목)을 제거했다.
    //   이 사전은 NSLocalizedString이 키를 그대로 돌려줄 때 — 즉 키가 .strings에 **없을 때만** 조회된다.
    //   실측: 165항목 중 86개는 ko.lproj에 이미 있어 도달 불가였고(그중 9개는 ko.lproj와 값이 달라
    //   '언젠가 조회되면 틀린 한국어를 보여줄' 시한폭탄이었다), 나머지 79개는 ko.lproj에도 코드에도
    //   없는 완전한 사문이었다. 즉 어떤 항목도 실제로 화면에 나갈 수 없었다.
    //   폴백 자체(키 → 원문 반환)는 String.localized에 그대로 남아 있어, 키가 빠지면
    //   한글 대신 키가 보인다 — 조용히 틀린 번역보다 눈에 띄는 편이 낫다.
    nonisolated static let translations: [String: String] = [:]
}

