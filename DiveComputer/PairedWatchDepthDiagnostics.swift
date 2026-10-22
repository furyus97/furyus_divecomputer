//
//  PairedWatchDepthDiagnostics.swift
//  DiveComputer (iPhone)
//
//  페어링된 워치가 보낸 수심 경로 진단 스냅샷(applicationContext[contextKey], 워치 WatchDepthDiagnostics)을 보관하고,
//  피드백 첨부(divecore_diag.txt)와 개발자 화면에 'Watch' 블록으로 그린다. 어떤 판정도 이 값을 읽지 않는다.
//  워치의 타입을 옮겨 오지 않고 JSON 객체를 그대로 펼쳐 그린다 — 워치에 칸이 늘어도 아이폰 업데이트 없이 첨부에 실린다.
//  수명은 수심 능력(PairedWatchDepthCapability)과 같다: 활성화는 덮어쓰기, 같은 워치의 새 context는 키가 있을 때만,
//  워치 전환·페어링 해제·워치 앱 삭제는 지움. 계정 삭제는 저장 키를 지우고, 그 전에 찍힌 스냅샷은 다시 받지 않는다.
//

import Foundation

enum PairedWatchDepthDiagnostics {

    // 워치 WatchDepthDiagnostics.contextKey와 같은 문자열 — PairedWatchDepthDiagnosticsTests가 워치 소스와 대조한다.
    static let contextKey = "watchDepthDiag"
    // 워치의 원격 계정 삭제가 진단을 지운 시각(epoch s) — 워치 WatchDepthDiagnostics.clearedAtContextKey와 같은 문자열.
    static let clearedAtContextKey = "watchDepthDiagClearedAt"
    static let storageKey = "pairedWatchDepthDiagnostics.v1"
    // 계정 삭제가 지우는 키 목록(AuthManager.deleteAccount).
    static let allKeys = [storageKey]
    // 받아 두는 최대 크기 — 워치 상한(8 KB)의 두 배. 그보다 크면 버린다(UserDefaults·첨부를 지킨다).
    static let maxBytes = 16_384
    // 블록에 그리는 칸의 순서. 모르는 칸은 뒤에 이름순으로 붙는다.
    static let sectionOrder = ["device", "motion", "workout", "lastWorkoutEvent", "depthPath", "debugHooks"]
    static let headerKeys: Set<String> = ["schema", "capturedAt", "reason"]

    // MARK: - 받기

    // 받아도 되는 스냅샷인가 — JSON 객체이고 schema가 있고 크기 안이며, 마지막 계정 삭제 뒤에 찍혔다.
    // 삭제 뒤에 찍혔어도 그 안의 마지막 워크아웃 실패가 삭제 전 것이면 받지 않는다 — 워치는 다이브 중에 온 삭제를
    // 다이브 뒤로 미루고, 그 사이 다이브 끝 스냅샷이 지운 계정의 실패 기록을 이어 싣는다.
    static func validated(_ data: Data?, deletionEpoch: Double?) -> Data? {
        guard let data, !data.isEmpty, data.count <= maxBytes,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["schema"] is NSNumber else { return nil }
        if let epoch = deletionEpoch, epoch > 0 {
            guard let captured = (object["capturedAt"] as? NSNumber)?.doubleValue, captured >= epoch else { return nil }
            if let event = object["lastWorkoutEvent"] as? [String: Any],
               let at = (event["at"] as? NSNumber)?.doubleValue, at < epoch {
                return nil
            }
        }
        return data
    }

    static func capturedAt(_ data: Data?) -> Double? {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (object["capturedAt"] as? NSNumber)?.doubleValue
    }

    static func from(context: [String: Any], deletionEpoch: Double?) -> Data? {
        validated(context[contextKey] as? Data, deletionEpoch: deletionEpoch)
    }

    // 세션 활성화 — 지금 활성 워치가 보관한 context가 정답이다. 키가 없으면 지운다.
    static func afterActivation(receivedContext: [String: Any], deletionEpoch: Double?) -> Data? {
        from(context: receivedContext, deletionEpoch: deletionEpoch)
    }

    // 같은 워치의 새 context — 키가 없거나 읽을 수 없으면 이미 받은 것을 둔다.
    // 다만 워치가 진단을 지운 시각을 실었고 이미 받은 것이 그보다 먼저 찍혔으면 지운다(원격 계정 삭제).
    static func afterContext(_ context: [String: Any], current: Data?, deletionEpoch: Double?) -> Data? {
        if let fresh = from(context: context, deletionEpoch: deletionEpoch) { return fresh }
        if let cleared = (context[clearedAtContextKey] as? NSNumber)?.doubleValue, current != nil,
           !((capturedAt(current) ?? -Double.infinity) > cleared) {
            return nil
        }
        return current
    }

    // 활성 워치가 바뀌었거나 페어링·설치가 풀렸다 — 그 워치의 진단은 지금의 것이 아니다.
    static func afterWatchChange() -> Data? { nil }

    // 이 아이폰에서 마지막으로 계정을 삭제한 시각(초). 계정 삭제가 남기는 키를 읽기만 한다.
    static func deletionEpoch(_ defaults: UserDefaults = .standard) -> Double? {
        defaults.object(forKey: AuthManager.accountDeletionEpochKey) as? Double
    }

    // MARK: - 보관

    static func load(_ defaults: UserDefaults = .standard) -> Data? {
        validated(defaults.data(forKey: storageKey), deletionEpoch: nil)
    }

    static func save(_ data: Data?, _ defaults: UserDefaults = .standard) {
        if let data {
            defaults.set(data, forKey: storageKey)
        } else {
            defaults.removeObject(forKey: storageKey)
        }
    }

    // MARK: - 그리기

    // 피드백 첨부와 개발자 화면이 같이 쓰는 영어 블록. 스냅샷이 없으면 'Watch: unknown' 한 줄.
    static func feedbackBlock(_ data: Data?) -> String {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return "Watch: unknown"
        }
        var head: [String] = []
        if let captured = (object["capturedAt"] as? NSNumber)?.doubleValue {
            let formatter = ISO8601DateFormatter()
            head.append("captured=" + formatter.string(from: Date(timeIntervalSince1970: captured)))
        }
        if let reason = object["reason"] { head.append("reason=" + render(reason)) }
        if let schema = object["schema"] { head.append("schema=" + render(schema)) }
        var lines = ["Watch", "-----"]
        if !head.isEmpty { lines.append(head.joined(separator: " ")) }
        let sections = object.keys.filter { !headerKeys.contains($0) }
        let ordered = sectionOrder.filter(sections.contains) + sections.filter { !sectionOrder.contains($0) }.sorted()
        for key in ordered {
            lines.append("\(key): " + render(object[key] as Any))
        }
        return lines.joined(separator: "\n")
    }

    // 피드백 화면 미리보기의 워치 줄 — 'Watch' 블록이 실릴 때만 값이 있다(블록이 'Watch: unknown'이면 nil).
    // 모델과 watchOS 버전을 '·'로 잇고, 스냅샷에 기기 칸이 없으면 빈 문자열이다.
    static func previewSummary(_ data: Data?) -> String? {
        guard let data, let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        let device = object["device"] as? [String: Any]
        var parts: [String] = []
        if let model = device?["model"] as? String, !model.isEmpty { parts.append(model) }
        if let os = device?["osVersion"] as? String, !os.isEmpty { parts.append("watchOS " + os) }
        return parts.joined(separator: " · ")
    }

    // 객체는 이름순 'k=v'를 공백으로, 안쪽 객체는 'k.sub=v'로, 배열은 '|'로 잇는다. 공백이 든 문자열은 따옴표로 감싼다.
    private static func render(_ value: Any) -> String {
        if let dict = value as? [String: Any] {
            return flatten(dict, prefix: "").joined(separator: " ")
        }
        if let array = value as? [Any] {
            return array.map { render($0) }.joined(separator: "|")
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number as CFTypeRef) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        if let string = value as? String {
            let flat = string.replacingOccurrences(of: "\n", with: " ")
            return flat.contains(" ") ? "\"\(flat)\"" : flat
        }
        if value is NSNull { return "null" }
        return "\(value)"
    }

    private static func flatten(_ dict: [String: Any], prefix: String) -> [String] {
        dict.keys.sorted().flatMap { key -> [String] in
            let name = prefix.isEmpty ? key : "\(prefix).\(key)"
            if let inner = dict[key] as? [String: Any] { return flatten(inner, prefix: name) }
            return ["\(name)=\(render(dict[key] as Any))"]
        }
    }
}
