//
//  FreediveSafetyNotice.swift
//  watch Watch App
//
//  v1.1.7 (2026-09, 실기기 전 점검) — 워치에서의 프리다이빙 안전 고지 1회 동의.
//
//  아이폰의 안전 고지(disclaimer.point5_*)는 아이폰 앱을 열어야 뜬다. 그런데 프리다이브는 워치
//  설정에서 모드를 바꾸는 것만으로 시작할 수 있고, 기존 사용자는 업데이트 후 아이폰 앱을 한 번도
//  열지 않을 수 있다 — 그러면 고지 버전을 2로 올린 이유인 바로 그 항목(얕은수심 블랙아웃은 이 앱이
//  감지하지 못한다)을 보지 못한 채 프리다이빙에 들어간다.
//
//  그래서 워치에서 프리다이브 모드를 처음 고를 때 같은 문구를 보여주고 동의를 받는다. 저장은
//  버전 번호라서, 다음에 고지 내용이 바뀌면 다시 뜬다(아이폰과 같은 계약).
//

import Foundation

enum FreediveSafetyNotice {
    /// v2.0 (2026-09, 출시 전 감사): 삭제 경로가 참조할 수 있도록 공개한다.
    ///   종전에는 private이라 원격 와이프·최초 실행 퍼지 어느 목록에도 들어가지 못했고,
    ///   그 결과 계정을 지운 뒤 기기를 넘겨받은 사람이 이 고지를 다시 보지 않았다.
    ///   `DiveSessionStore.allKeyStrings` / `FreediveStateEngine.allPersistenceKeys`와 같은 규약 —
    ///   키 문자열은 소유자만 선언하고, 목록은 그것을 소비한다.
    static let persistenceKey = "FreediveSafetyNoticeAcceptedVersion"
    private static let key = persistenceKey

    /// 현재 고지 버전. **AppConfig.currentSafetyDisclaimerVersion과 같은 값이어야 한다.**
    /// AppConfig는 아이폰 타깃 전용 파일이라(워치가 가져가는 9개 목록에 없다) 여기서 미러한다.
    /// 두 값이 어긋나면 워치와 아이폰이 서로 다른 문서에 동의를 받게 되므로,
    /// DiveComputerTests의 SafetyDisclaimerVersionParityTests가 소스 수준에서 동일성을 고정한다.
    static let currentVersion = 2

    /// 이 워치에서 마지막으로 동의한 고지 버전. 한 번도 동의하지 않았으면 0.
    static var acceptedVersion: Int {
        UserDefaults.standard.integer(forKey: key)
    }

    static func accept(version: Int) {
        UserDefaults.standard.set(version, forKey: key)
    }

    // 아이폰 동의 상태를 가져오지 않는 것은 의도다. 고지 버전은 AppSettings에 실려 오지 않고,
    // 싣더라도 프리다이빙이 실제로 벌어지는 기기는 워치다 — 기기당 1회 확인은 잡음이 아니라
    // 이 문서가 말하는 위험(혼자 잠수하지 말 것, 앱은 블랙아웃을 감지하지 못함)이 놓이는 자리다.
}
