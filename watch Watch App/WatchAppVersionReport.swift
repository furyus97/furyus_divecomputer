//
//  WatchAppVersionReport.swift
//  watch Watch App
//
//  2.2.2 (160): 워치 앱이 자기 버전을 아이폰에 알린다.
//
//  배경 — 워치 앱은 아이폰 앱과 따로 업데이트된다. 아이폰이 2.2.1 (159)인데 짝 워치 앱이 2.2 (157)로 남아 있던 사용자는
//    159가 고친 옛 동작(전체 화면 '수심 센서 없음')을 계속 보았고, 아이폰은 그 사실을 알 길이 없었다(피드백 첨부는
//    'Watch: unknown'). 158 이후 진단 스냅샷이 앱 버전을 싣지만 그것은 세션이 끝난 뒤에야 생긴다.
//  그래서 CFBundleShortVersionString·CFBundleVersion을 applicationContext에 싣는다 — 활성화 때 한 번, 그리고 이후 모든
//    context 쓰기(탱크·수심 능력·진단·설정)가 같은 키를 들고 간다. 쓰기는 모두 session.applicationContext에서 시작하므로
//    키가 한 번 들어가면 유지되지만, 활성화보다 먼저 도는 쓰기가 키 없는 context를 내보내면 아이폰은 그 짧은 틈을
//    '버전을 보고하지 않는 옛 워치'로 읽는다 — 그래서 각 쓰기도 스스로 키를 싣는다(멱등).
//  키 이름은 아이폰 `PairedWatchAppVersion`과 같은 문자열이어야 한다(PairedWatchAppVersionTests가 두 소스를 대조한다).
//  워터락·런타임 세션·다이브 경로는 건드리지 않는다 — 이 파일은 순수 값 변환뿐이다.
//

import Foundation

enum WatchAppVersionReport {

    /// applicationContext 키 — 아이폰 `PairedWatchAppVersion.versionKey` / `.buildKey`와 같은 문자열.
    static let versionKey = "watchAppVersion"
    static let buildKey = "watchAppBuild"

    /// 번들의 (표시 버전, 빌드). 둘 중 하나라도 비었거나 문자열이 아니면 nil — 반쪽 보고는 하지 않는다
    ///   (아이폰은 키가 하나만 있는 context를 '읽을 수 없음'으로 보고 아무 말도 하지 않는다).
    static func current(info: [String: Any]? = Bundle.main.infoDictionary) -> (version: String, build: String)? {
        guard let info,
              let version = (info["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let build = (info["CFBundleVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !version.isEmpty, !build.isEmpty else { return nil }
        return (version, build)
    }

    /// context에 버전 키를 싣는다. 값이 이미 같으면 아무것도 하지 않고 false(= 다시 보낼 이유가 없다).
    ///   번들에서 읽을 수 없으면 context를 건드리지 않고 false — 기존 키를 지우지도 않는다.
    @discardableResult
    static func stamp(_ context: inout [String: Any], info: [String: Any]? = Bundle.main.infoDictionary) -> Bool {
        guard let current = current(info: info) else { return false }
        let same = (context[versionKey] as? String) == current.version && (context[buildKey] as? String) == current.build
        context[versionKey] = current.version
        context[buildKey] = current.build
        return !same
    }
}
