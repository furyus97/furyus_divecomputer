//
//  ProfileEditCommit.swift
//  DiveComputer (iPhone)
//
//  2.2 (오너 결정 §17-2, 2026-09-27): 프로필·안전 화면에서 고친 값이 Back 한 번에 사라지던 결함.
//
//  두 화면은 편집을 `@State`에만 들고 있다가 '저장' 버튼에서만 UserProfile에 썼다. 버튼은 목록 맨 아래(안전 화면은
//    의료·보험 섹션 아래)라, 이름·응급번호·보험번호를 고치고 내비게이션 Back을 누르면 아무 경고 없이 버려졌다 —
//    응급 연락처가 바뀐 줄 알고 다이빙을 떠나는 사람이 생긴다.
//
//  규칙(뷰는 이 파일의 순수 함수만 부른다):
//   1. 화면을 떠날 때(onDisappear)와 앱이 백그라운드로 갈 때 **그 화면이 소유한 필드 중 사용자가 바꾼 것만** 저장한다.
//      저장 버튼도 같은 합치기를 쓴다. 바꾸지 않은 필드는 디스크의 최신값을 둔다(열려 있는 동안 iCloud가 갱신했을 수 있다).
//      소유 필드: 프로필 = 이름·자격 등급·기관·응급 연락처 / 안전 = 응급번호·보험사·보험번호·혈액형·의료 메모.
//      다른 화면의 필드(자격증 번호·취득일은 다이버 카드, 사진은 선택 즉시 저장)는 디스크의 최신값을 그대로 둔다.
//   2. 저장 전에 앞뒤 공백을 걷는다(공백만 바꾼 것은 변경이 아니다).
//   3. **유효하지 않은 값은 쓰지 않는다** — 부분 입력이 저장·동기화되지 않게. 그 필드는 디스크의 값이 유지되고, 나머지
//      유효한 필드는 저장된다. 지금 검증이 필요한 필드는 응급번호 하나다: 비어 있거나, 숫자가 2~20개여야 한다.
//      하한은 2자리다(2.2 리뷰로 3 → 2) — 두 자리 응급번호가 실제로 쓰인다: 프랑스 SAMU 15·경찰 17·소방 18(프랑스에서
//      다이빙 사고는 SAMU 15가 표준), 모로코 15·19, 알제리 14·17, 서·중앙아프리카 여러 나라의 17·18. 3자리 하한은 이
//      번호들을 거절해, 저장 버튼까지 '15'를 빼고 저장했다(2.1.1은 그대로 저장했다 — 회귀). 한 자리 공공 응급번호는 없으므로
//      첫 글자만 친 번호('+8')는 여전히 저장되지 않는다. 화면을 열 때 디스크에 있던 번호(옛 빌드가 쓴 값)는 바꾸지 않는 한
//      검증하지 않는다 — 피커 필드와 같다. 피커 필드(자격·혈액형)는 목록에 있는 값이나 빈 값, 또는 이미 저장돼 있던 옛 값만 받는다.
//   4. 쓰기는 데이터 접근이 열려 있을 때만 — 로그아웃·계정 삭제·다른 소유자 차단 중에는 쓰지 않는다(뷰가 captureDataWorkContext로 확인).
//      계정 삭제 화면으로 넘어갈 때(프로필 화면의 onDisappear) 저장이 한 번 일어나는 것은 무해하다 — 곧 삭제가 지운다.
//

import Foundation

enum ProfileEditScreen: Equatable {
    case profile
    case safety
}

enum ProfileEditField: Hashable {
    case emergencyNumber
    case bloodType
    case certLevel
    case certAgency
}

enum ProfileEditCommit {

    // MARK: - 허용 값(피커 tag와 같은 목록)

    static let certLevelTags: Set<String> = ["", "Open Water", "Advanced Open Water", "Rescue Diver", "Divemaster", "Instructor"]
    static let certAgencyTags: Set<String> = ["", "PADI", "SSI", "NAUI", "SDI/TDI", "CMAS"]
    static let bloodTypeTags: Set<String> = ["", "A+", "A-", "B+", "B-", "AB+", "AB-", "O+", "O-"]

    /// 응급번호 숫자 개수 범위 — 가장 짧은 공공 응급번호(2자리: 프랑스 15·17·18 등)부터 E.164 15자리 + 여유.
    static let emergencyNumberDigitRange: ClosedRange<Int> = 2...20

    // MARK: - 정규화 · 검증

    static func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 응급번호가 저장 가능한가 — 빈 값(지우기)은 가능하다.
    static func isValidEmergencyNumber(_ raw: String) -> Bool {
        let t = trimmed(raw)
        if t.isEmpty { return true }
        let digits = t.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) && $0.isASCII }.count
        return emergencyNumberDigitRange.contains(digits)
    }

    /// 저장하면 안 되는 필드. `baseline`은 화면이 열릴 때 디스크에 있던 값 — 옛 빌드가 쓴 자유 문자열을 되쓰는 것은 허용한다.
    static func invalidFields(draft: UserProfile, baseline: UserProfile, screen: ProfileEditScreen) -> Set<ProfileEditField> {
        var out: Set<ProfileEditField> = []
        switch screen {
        case .profile:
            if draft.certLevel != baseline.certLevel && !certLevelTags.contains(draft.certLevel) { out.insert(.certLevel) }
            if draft.certAgency != baseline.certAgency && !certAgencyTags.contains(draft.certAgency) { out.insert(.certAgency) }
        case .safety:
            // 바꾼 번호만 검증한다 — 옛 빌드가 저장한 번호를 그대로 두면 거절도, 안내도 하지 않는다.
            if trimmed(draft.emergencyNumber) != trimmed(baseline.emergencyNumber)
                && !isValidEmergencyNumber(draft.emergencyNumber) { out.insert(.emergencyNumber) }
            if draft.bloodType != baseline.bloodType && !bloodTypeTags.contains(draft.bloodType) { out.insert(.bloodType) }
        }
        return out
    }

    // MARK: - 합치기

    /// `draft`의 소유 필드 중 **사용자가 바꿨고(정규화 후 기준선과 다름) 유효한 것만** `latest`(디스크의 최신 프로필)에 옮긴다.
    ///   바꾸지 않은 필드는 `latest`의 값을 그대로 둔다 — 화면이 열려 있는 동안 iCloud 채택이 그 필드를 갱신했다면
    ///   화면을 열 때의 옛 값으로 되돌리지 않는다. 반환값이 저장할 프로필.
    static func merged(draft: UserProfile, into latest: UserProfile, baseline: UserProfile, screen: ProfileEditScreen) -> UserProfile {
        let invalid = invalidFields(draft: draft, baseline: baseline, screen: screen)
        var out = latest
        /// 정규화한 새 값이 기준선(정규화)과 다를 때만 쓴다.
        func apply(_ new: String, _ old: String, normalize: Bool = true, _ write: (String) -> Void) {
            let n = normalize ? trimmed(new) : new
            let o = normalize ? trimmed(old) : old
            if n != o { write(n) }
        }
        switch screen {
        case .profile:
            apply(draft.diverName, baseline.diverName) { out.diverName = $0 }
            if !invalid.contains(.certLevel) {
                apply(draft.certLevel, baseline.certLevel, normalize: false) { out.certLevel = $0 }
            }
            if !invalid.contains(.certAgency) {
                apply(draft.certAgency, baseline.certAgency, normalize: false) { out.certAgency = $0 }
            }
            apply(draft.emergencyContact, baseline.emergencyContact) { out.emergencyContact = $0 }
        case .safety:
            if !invalid.contains(.emergencyNumber) {
                apply(draft.emergencyNumber, baseline.emergencyNumber) { out.emergencyNumber = $0 }
            }
            apply(draft.insuranceProvider, baseline.insuranceProvider) { out.insuranceProvider = $0 }
            apply(draft.insuranceNumber, baseline.insuranceNumber) { out.insuranceNumber = $0 }
            if !invalid.contains(.bloodType) {
                apply(draft.bloodType, baseline.bloodType, normalize: false) { out.bloodType = $0 }
            }
            apply(draft.medicalNotes, baseline.medicalNotes) { out.medicalNotes = $0 }
        }
        return out
    }

    /// 떠날 때 저장할 것이 있는가 — 소유 필드 중 유효하고, 정규화 후 기준선과 다른 것이 하나라도 있으면 true.
    static func hasCommittableChanges(draft: UserProfile, baseline: UserProfile, screen: ProfileEditScreen) -> Bool {
        let candidate = merged(draft: draft, into: baseline, baseline: baseline, screen: screen)
        return !sameOwnedFields(candidate, baseline, screen: screen)
    }

    static func sameOwnedFields(_ a: UserProfile, _ b: UserProfile, screen: ProfileEditScreen) -> Bool {
        switch screen {
        case .profile:
            return a.diverName == b.diverName && a.certLevel == b.certLevel
                && a.certAgency == b.certAgency && a.emergencyContact == b.emergencyContact
        case .safety:
            return a.emergencyNumber == b.emergencyNumber && a.insuranceProvider == b.insuranceProvider
                && a.insuranceNumber == b.insuranceNumber && a.bloodType == b.bloodType
                && a.medicalNotes == b.medicalNotes
        }
    }

    /// 떠날 때 자동 저장을 할지 — 데이터 접근이 열려 있고 저장할 변경이 있을 때만.
    static func shouldAutoCommit(dataAccessReady: Bool, draft: UserProfile, baseline: UserProfile, screen: ProfileEditScreen) -> Bool {
        dataAccessReady && hasCommittableChanges(draft: draft, baseline: baseline, screen: screen)
    }
}
