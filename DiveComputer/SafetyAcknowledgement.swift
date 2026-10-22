//
//  SafetyAcknowledgement.swift
//  DiveComputer (iPhone)
//
//  v2.0 (2026-09, 출시 전 감사) — 안전 고지 동의는 '기기에 한 번 찍힌 도장'이 아니다.
//
//  종전에는 `@AppStorage("acceptedSafetyDisclaimerVersion")` 정수 하나가 전부였고,
//  저장소 어디에서도 지워지지 않았다. 계정 삭제·원격 와이프·다른 Apple ID 로그인 —
//  세 경우 모두 이전 사용자가 남긴 동의 기록이 그대로 살아남아, **다음 사람이 안전·면책
//  문서를 한 번도 보지 않은 채** 앱 전체에 들어갔다. 고지 버전이 오르면 다시 묻는다는
//  계약은 지켜지고 있었지만, 기기가 주인을 바꿀 때 지워진다는 계약은 아예 없었다.
//
//  이제 동의는 (사용자, 고지 버전, 동의 시각) 세 값을 함께 보관하고, '동의됨' 판정은
//    저장 버전 >= 현재 버전  AND  저장 사용자 == 현재 사용자
//  두 조건을 모두 만족할 때만 참이다.
//
//  ⚠️ 안전 고지는 로그인·페이월보다 **앞선** 첫 게이트다(ContentView 주석 참조). 그래서
//     동의 시점에는 사용자가 아직 없을 수 있고, 그때 userID는 nil로 기록한다. 그 기록은
//     '아직 주인이 없는 동의'이며 첫 로그인에서 그 사용자에게 귀속된다(`bind`). 다른 계정이
//     들어오면 귀속이 어긋나므로 기록을 지우고 다시 묻는다.
//
//  단순 로그아웃에서는 지우지 않는다 — 기존 제품 정책(로그아웃은 로컬 자료를 보존한다)과
//  일치하고, 같은 사람이 다시 로그인할 때 불필요하게 다시 묻지 않기 위해서다. 다른 계정의
//  상속은 위의 사용자 비교가 막는다.
//

import Foundation

/// 저장되는 동의 기록. `userID`가 nil이면 아직 어떤 계정에도 귀속되지 않은 동의다.
struct SafetyAcknowledgement: Codable, Equatable {
    var userID: String?
    var noticeVersion: Int
    var acceptedAt: Date
}

enum SafetyAcknowledgementStore {
    /// 현재 형식의 저장 키.
    static let key = "safetyAcknowledgement.v1"
    /// v1.2~v1.1.7의 정수 키. 마이그레이션에서만 읽고, 이후에는 지우기 위해서만 참조한다.
    static let legacyVersionKey = "acceptedSafetyDisclaimerVersion"
    /// v1.1 이하의 Bool 키. 어느 버전에서도 쓰이지 않고 읽히기만 한다.
    static let legacyBoolKey = "hasAcceptedDisclaimer"

    /// 동의 상태를 담는 **모든** 키의 단일 소스. 삭제 경로는 손으로 나열하지 말고 이것을 소비한다
    /// (이 저장소는 손으로 적은 키 목록에서 이미 세 건의 실제 결함이 나왔다).
    static let allKeys: [String] = [key, legacyVersionKey, legacyBoolKey]

    // MARK: - 읽기

    static func load(defaults: UserDefaults = .standard) -> SafetyAcknowledgement? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(SafetyAcknowledgement.self, from: data)
    }

    /// '동의됨' 판정. 버전과 사용자를 **함께** 본다.
    ///
    /// - Parameter userID: 지금 로그인한 사용자. 로그아웃 상태면 nil —
    ///   그때는 기기에 남은 기록으로 통과시킨다(다시 로그인할 때 사용자 비교가 다시 걸린다).
    static func isAccepted(userID: String?,
                           currentVersion: Int,
                           defaults: UserDefaults = .standard) -> Bool {
        guard let ack = load(defaults: defaults) else { return false }
        guard ack.noticeVersion >= currentVersion else { return false }
        guard let owner = ack.userID else { return true }   // 아직 귀속 전
        guard let userID else { return true }               // 로그아웃 상태
        return owner == userID
    }

    // MARK: - 쓰기

    static func record(userID: String?,
                       version: Int,
                       at date: Date = Date(),
                       defaults: UserDefaults = .standard) {
        let ack = SafetyAcknowledgement(userID: userID, noticeVersion: version, acceptedAt: date)
        guard let data = try? JSONEncoder().encode(ack) else { return }
        defaults.set(data, forKey: key)
        // 레거시 키는 더 이상 쓰지 않는다. 남아 있으면 마이그레이션이 다시 돌 수 있으므로 정리한다.
        defaults.removeObject(forKey: legacyVersionKey)
        defaults.removeObject(forKey: legacyBoolKey)
    }

    /// 로그인 성공 시 호출. 주인 없는 동의를 이 사용자에게 귀속하고,
    /// **다른 사용자의 동의였다면 지운다**(그 시점부터 미동의 = 재고지).
    /// - Returns: 기록을 지웠으면 true(호출부가 게이트를 다시 평가해야 한다).
    @discardableResult
    static func reconcile(withUserID userID: String,
                          defaults: UserDefaults = .standard) -> Bool {
        guard let ack = load(defaults: defaults) else { return false }
        guard let owner = ack.userID else {
            record(userID: userID, version: ack.noticeVersion, at: ack.acceptedAt, defaults: defaults)
            return false
        }
        guard owner != userID else { return false }
        clear(defaults: defaults)
        return true
    }

    /// 계정 삭제·원격 와이프·로컬 자료 초기화에서 호출. 모든 형식의 기록을 지운다.
    static func clear(defaults: UserDefaults = .standard) {
        allKeys.forEach { defaults.removeObject(forKey: $0) }
    }

    // MARK: - 마이그레이션

    /// 구 형식(정수 키 / 레거시 Bool)을 새 기록으로 1회 승격한다. 이미 새 기록이 있으면 아무것도 하지 않는다.
    /// 승격된 기록은 `userID == nil`(주인 없음)이라, 기존 사용자는 다시 묻지 않고 첫 로그인에서 귀속된다.
    static func migrateLegacyIfNeeded(defaults: UserDefaults = .standard) {
        guard load(defaults: defaults) == nil else { return }
        var version = defaults.integer(forKey: legacyVersionKey)
        // v1.1 이하 Bool 동의자 → 버전 1(기존 ContentView 마이그레이션과 같은 규칙).
        if version == 0, defaults.bool(forKey: legacyBoolKey) { version = 1 }
        guard version > 0 else { return }
        record(userID: nil, version: version, defaults: defaults)
    }
}
