//
//  PairedWatchAppVersion.swift
//  DiveComputer (iPhone)
//
//  2.2.2 (160): 아이폰이 짝 워치 앱의 버전을 안다 — 그래서 워치 앱이 현재 버전을 아직 보고하지 않았거나 낮은 빌드를 마지막으로 보고했으면 말해 줄 수 있다(옛 버전이라고 단정하지는 않는다).
//
//  배경 — 워치 앱은 아이폰 앱과 따로 업데이트된다. 아이폰이 2.2.1 (159)인데 워치 앱이 2.2 (157)에 남은 사용자는 159가 고친
//    옛 동작(전체 화면 '수심 센서 없음')을 계속 보았고, 피드백 첨부는 'Watch: unknown'이었다(158 이후 진단 스냅샷이 버전을
//    싣지만 세션이 끝난 뒤에야 생긴다). 워치는 이제 활성화 때와 이후 모든 context 쓰기에 버전 키를 싣는다
//    (`watch Watch App/WatchAppVersionReport.swift`).
//
//  세 상태 — 아이폰이 아는 것은 '워치 앱이 **마지막으로 돌았을 때** 쓴 context'뿐이다(2.2.2 리뷰: 이 상태들은 지금 설치된 버전이 아니라 마지막 보고의 스냅샷이다):
//   · reported(version, build) — 워치가 버전 키를 실어 보냈다. 그 뒤 워치 앱이 업데이트됐어도 앱이 다시 돌기 전까지 아이폰은 옛 값을 든다.
//   · noVersionReported — 워치가 보낸 context는 비어 있지 않은데(워치가 쓰는 키가 있다) 버전 키가 없다. 뜻은 '2.2.2 이상 워치 앱이 돈 뒤로 쓴 context가 없다'이다:
//     (a) 정말 2.2.2보다 옛 워치 앱이거나, (b) 2.2.2 이상으로 업데이트됐지만 그 뒤 한 번도 열리지 않았다(워치 앱은 자기 프로세스가 돌 때만, WCSession을 활성화하며
//     버전을 쓴다 — 워치 타깃에 WatchConnectivity 백그라운드 처리가 없다). 둘을 가를 수 없으므로 '옛 버전이다'라고 단정하지 않는다(카드 문구가 '열어 보세요, 업데이트가
//     있으면 설치하세요'인 이유). 이전 이름은 olderThanReporting이었는데 (a)만 뜻하는 것처럼 읽혀 바꿨다.
//   · unknown — 받은 context가 없다·페어링 안 됨·워치 앱 미설치. 아무 말도 하지 않는다. (2.2보다 옛 워치 앱 가운데 설정·탱크를 워치에서 한 번도 보내지 않은 것도 context가 비어
//     있어 여기에 든다 — 카드가 없다.)
//  '안내 필요' = noVersionReported, 또는 보고된 빌드(Int) < 이 아이폰 앱의 CFBundleVersion(Int). 보고된 빌드가 낮은 경우도 같은 스냅샷 문제가 있다(워치 앱이 업데이트됐지만 아직 안
//    열렸을 수 있다) — 같은 카드 문구를 쓴다. 워치 빌드가 같거나 새로우면 필요하지 않고, 숫자로 읽을 수 없으면 주장하지 않는다(어느 쪽이 새것인지 모르는 채 업데이트하라고 하지 않는다).
//
//  수명은 수심 능력(PairedWatchDepthCapability)과 똑같다 — 활성화는 보관 context로 덮어쓰고, 같은 워치의 새 context는
//    버전 키가 있을 때만 바꾸고, 워치 전환(sessionDidDeactivate)·페어링 해제·워치 앱 삭제는 모름으로 돌린다.
//    WatchConnectivityManager.setPairedWatchAppVersion이 유일한 쓰는 곳이다. 영속하지 않는다 — WCSession이 받은
//    context를 기기에 보관하고(receivedApplicationContext), 이 값은 계정 데이터가 아니라 기기 상태라 계정 삭제 목록에도
//    넣지 않는다(수심 능력과 같다. PairedWatchDepthDiagnostics는 사용자의 실패 기록을 담아 영속·삭제 대상이다).
//  이 값은 안내와 진단에만 쓴다 — 어떤 안전 판정도 읽지 않는다.
//

import Foundation

enum PairedWatchAppVersion: Equatable {
    case unknown
    case noVersionReported
    case reported(version: String, build: String)

    /// 워치가 applicationContext에 쓰는 키 — 워치 `WatchAppVersionReport.versionKey` / `.buildKey`와 같은 문자열.
    static let versionKey = "watchAppVersion"
    static let buildKey = "watchAppBuild"

    /// 워치 앱이 버전을 보고하기 시작한 첫 버전 — 보고가 없는 워치를 '이 버전보다 옛 것'으로 말할 때 쓴다.
    static let firstReportingVersion = "2.2.2"

    // MARK: - 읽기

    /// context의 버전 키가 어떤 모양인가.
    private enum Reading {
        case valid(version: String, build: String)
        /// 키가 하나라도 있는데 둘 다 비어 있지 않은 문자열이 아니다 — 읽을 수 없다(주장하지 않는다).
        case malformed
        case absent
    }

    private static func reading(of context: [String: Any]) -> Reading {
        let rawVersion = context[versionKey]
        let rawBuild = context[buildKey]
        if rawVersion == nil, rawBuild == nil { return .absent }
        guard let version = (rawVersion as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let build = (rawBuild as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty, !build.isEmpty else { return .malformed }
        return .valid(version: version, build: build)
    }

    // MARK: - 수신 상태의 수명 (PairedWatchDepthCapability와 같은 표)

    /// 세션이 활성화될 때 — 지금 활성 워치가 보관한 context가 정답이다(이전 워치의 값을 들고 있지 않는다).
    ///   · 버전 키가 있으면 보고된 버전
    ///   · 키 없이 context가 비어 있지 않으면 버전을 보고하지 않은 워치 앱(2.2.2 미만이거나, 업데이트 뒤 아직 안 열린 것 — 위 설명)
    ///   · context가 비었거나 키를 읽을 수 없으면 모름
    static func afterActivation(receivedContext: [String: Any]) -> PairedWatchAppVersion {
        switch reading(of: receivedContext) {
        case .valid(let version, let build): return .reported(version: version, build: build)
        case .malformed: return .unknown
        case .absent: return receivedContext.isEmpty ? .unknown : .noVersionReported
        }
    }

    /// 같은 워치에서 새 context가 올 때.
    ///   · 버전 키가 있으면 바꾼다(워치 앱이 업데이트됐다).
    ///   · 읽을 수 없는 키 · 빈 context는 이미 받은 값을 그대로 둔다.
    ///   · 키 없는 비지 않은 context(2.2.2 미만 워치 앱의 설정·탱크 전송 등)는 이미 보고된 값을 지우지 않는다 — 새 워치 앱은 모든
    ///     context에 버전을 실으므로 보고한 적 있는 워치가 키 없이 쓰는 일은 없고, 지우면 안내가 깜박인다.
    ///     보고된 적 없으면(모름·보고 없음) 보고 없음이다.
    static func afterContext(_ context: [String: Any], current: PairedWatchAppVersion) -> PairedWatchAppVersion {
        switch reading(of: context) {
        case .valid(let version, let build): return .reported(version: version, build: build)
        case .malformed: return current
        case .absent:
            guard !context.isEmpty else { return current }
            if case .reported = current { return current }
            return .noVersionReported
        }
    }

    /// 활성 워치가 바뀌거나(세션 비활성화) 페어링·설치가 풀렸을 때 — 모름으로 돌아간다.
    static func afterWatchChange() -> PairedWatchAppVersion { .unknown }

    // MARK: - 업데이트 필요 판정

    /// 이 아이폰 앱의 빌드 번호(CFBundleVersion).
    static var phoneBuild: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    /// 안내 카드를 보일 만한가(함수 이름은 historical). 마지막 보고의 워치 앱 빌드가 이 아이폰 앱보다 낮을 때, 또는 버전을 보고하지 않을 때만 true — 둘 다 '지금 설치된 버전'이
    ///   아니라 마지막 보고의 스냅샷이라, 카드는 '워치에서 한 번 열어 보고, App Store가 업데이트를 권하면 설치하라'고 말한다(워치가 옛 버전이라고 단정하지 않는다).
    ///   같거나 새로운 빌드, 모름, 숫자로 읽을 수 없는 빌드는 false(주장하지 않는다).
    static func needsUpdate(_ state: PairedWatchAppVersion, phoneBuild: String? = PairedWatchAppVersion.phoneBuild) -> Bool {
        switch state {
        case .unknown: return false
        case .noVersionReported: return true
        case .reported(_, let build):
            guard let watch = Int(build.trimmingCharacters(in: .whitespaces)),
                  let phone = phoneBuild.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) else { return false }
            return watch < phone
        }
    }

    /// Today의 안내 카드를 보이는가 — 워치가 페어링돼 있고 앱이 설치돼 있으며 업데이트가 필요할 때만.
    ///   현재 버전이 보고되면(또는 페어링·설치가 풀리면) 스스로 사라진다.
    static func showsUpdateNotice(isPaired: Bool, isWatchAppInstalled: Bool, state: PairedWatchAppVersion,
                                  phoneBuild: String? = PairedWatchAppVersion.phoneBuild) -> Bool {
        isPaired && isWatchAppInstalled && needsUpdate(state, phoneBuild: phoneBuild)
    }

    // MARK: - 그리기

    /// 피드백 첨부(divecore_diag.txt)와 개발자 화면이 쓰는 영어 한 줄. 'Watch' 진단 블록 바로 앞에 실린다.
    ///   워치 앱 이름과 버전은 '워치 모델·watchOS·앱 버전' 고지(feedback.diagnostics_explainer, 개인정보처리방침 1.7) 안이다.
    static func attachmentLine(_ state: PairedWatchAppVersion) -> String {
        switch state {
        case .reported(let version, let build): return "Watch app: \(version) (\(build))"
        case .noVersionReported: return "Watch app: no version reported (older than \(firstReportingVersion), or not opened since updating)"
        case .unknown: return "Watch app: unknown"
        }
    }

    /// 화면(피드백 미리보기·워치 설정)에 그리는 값. 모름은 nil — 호출부가 '아직 없음' 문구를 고르거나 줄을 숨긴다.
    ///   `olderFormat`은 `%@` 하나를 받는 현지화 문자열(firstReportingVersion이 들어간다).
    static func displayValue(_ state: PairedWatchAppVersion, olderFormat: String) -> String? {
        switch state {
        case .reported(let version, let build): return "\(version) (\(build))"
        case .noVersionReported: return String(format: olderFormat, firstReportingVersion)
        case .unknown: return nil
        }
    }
}
