//
//  DiveSessionStore.swift
//  watch Watch App
//
//  다이브 세션 영속 키의 **단일 소스** — 조직 분압·비행금지·감압 락아웃·세션 스냅샷.
//
//  v1.1.7 (2026-09 구조 정리): 두 가지 문제를 한 번에 푼다.
//
//  1) 키 문자열이 네 파일에 흩어져 있었다 — DiveMainView(@AppStorage), NoFlyEngine(원시 UserDefaults),
//     WatchConnectivityManager(원격 초기화 목록), WatchSettingsManager(최초 실행 퍼지 목록).
//     이번 세션에만 그 불일치로 두 개의 실제 버그가 나왔다:
//       · 퍼지 목록이 "tissuesPN2"를 지웠는데 실제 키는 "tissuesPN2JSON"이었다 → 조직이 안 지워짐
//       · 퍼지 목록의 No-Fly 키 3개가 전부 존재하지 않는 이름이었다 → 남의 기기 비행금지 이력이
//         살아남아 48h 반복 판정을 오염시킴
//     키를 여기 한 곳에만 두고, 목록들이 이 정의를 참조하게 하면 그 부류가 재발하지 않는다.
//
//  2) @AppStorage는 DynamicProperty라 뷰 밖으로 못 옮긴다 — tick1s를 코디네이터로 추출할 때
//     차단 요인이었다. 그런데 실측 결과 이 4개 키는 **어떤 뷰 코드에서도 읽히지 않는다**
//     (body/ViewBuilder 참조 0건). 즉 잃을 뷰 갱신이 없다. 원시 UserDefaults 접근으로 바꾸면
//     값·키·기본값이 모두 동일하면서 차단 요인만 사라진다.
//     ⚠️ 이 키들 중 하나라도 화면에 표시하게 되면 그때는 vm의 @Published로 미러링할 것.
//

import Foundation

#if os(watchOS)

enum DiveSessionStore {

    /// 영속 키의 유일한 정의. 문자열은 **절대 바꾸지 말 것** — 바꾸면 기존 사용자의
    /// 조직 분압·비행금지 시간이 유실되고, 그 방향은 비보수(no-fly 소실)다.
    enum Key: String, CaseIterable {
        case decoViolationUntilTimestamp
        case lastSessionJSON
        case noFlyUntilTimestamp
        case tissuesPN2JSON
        /// 조직 스냅샷 저장 시각 — 표면 off-gassing 경과 계산의 기준.
        case tissuesPN2SavedAt
        /// 감압 의무 발생 래치 (크래시 복구 finalize가 무감압으로 과소 청구하지 않도록)
        case decoWasRequired = "diveSession.decoWasRequired"
        /// 래치된 GF-Low 앵커
        case gfAnchorDepthM = "diveSession.gfAnchorDepthM"
        /// 다이브 시작 시 스냅샷한 수면 기압
        case surfacePressureBar = "diveSession.surfacePressureBar"
        /// v2.0.1 (감사): 위 수면 기압이 **측정 없이** 1.0으로 폴백한 '미확정' 값인가.
        ///   수중 재부팅 재개가 이 표시를 물려받지 못하면, 고도 다이브가 재부팅 이후 내내
        ///   pAtm 1.0으로 굳는다 — 천장이 얕아지고 NDL이 길어지는 비보수 방향이다.
        case surfacePressureProvisional = "diveSession.surfacePressureProvisional"
        /// 감압 의무를 **진 채 수면에 도달**했는가 — 요약 DECO 판정(순간값 아님)
        case surfacedWithDecoObligation = "diveSession.surfacedWithDecoObligation"
        /// v2.0.1 (감사 3라운드 F057/F079): 스쿠버 로그 누적값(평균 수심 샘플·추정 가스) 스냅샷 —
        ///   복구 finalize가 avgDepth 0.0 / avgSAC 0.0 / 수면압 기준 endBar를 쓰지 않도록.
        case scubaLogAccumulatorsJSON = "diveSession.scubaLogAccumulatorsJSON"
        /// v2.2 (lane B): 산소 노출 장부(OxygenExposureLedger) — 잔류 CNS와 24시간 OTU 목록.
        ///   다이브 사이에 살아 있어야 하므로 `diveSession.` 접두어를 쓰지 않는다(tissuesPN2JSON·noFlyUntilTimestamp와 같은 부류).
        ///   allKeyStrings에 들어가므로 최초 실행 퍼지와 원격 초기화가 함께 지운다 — 남의 기기 잔류 CNS가 살아남지 않는다.
        case oxygenExposureLedgerJSON
        /// 2.2 (lane timezone, 오너 결정 §8): 다이브 시작 시의 시간대(DiveTimeZoneStamp JSON) — 복구 finalize가 로그에
        ///   '다이브 당시' 시간대를 적게 한다(재실행이 귀국 뒤라도 현지 시각이 보존된다). 다이브 단위라 finalize가 지운다.
        case diveStartTimeZoneJSON = "diveSession.startTimeZoneJSON"
        /// 이번 다이브에 수심을 오래 잃어 NDL·TTS를 끝까지 '--'로 그리는 래치 (DecoReadingsValidity, 오너 결정 2026-10-09).
        ///   수중 재부팅 뒤에도 같은 화면이어야 하므로 영속한다. 다이브 단위라 새 다이브 시작과 다이브 종료가 지운다.
        case decoReadingsInvalid = "diveSession.decoReadingsInvalid"
    }

    private static var defaults: UserDefaults { .standard }

    // MARK: - 타입 지정 접근자 (기본값은 @AppStorage 시절과 동일)

    static var decoViolationUntilTimestamp: Double {
        get { defaults.double(forKey: Key.decoViolationUntilTimestamp.rawValue) }
        set { defaults.set(newValue, forKey: Key.decoViolationUntilTimestamp.rawValue) }
    }

    static var lastSessionJSON: String {
        get { defaults.string(forKey: Key.lastSessionJSON.rawValue) ?? "" }
        set { defaults.set(newValue, forKey: Key.lastSessionJSON.rawValue) }
    }

    static var noFlyUntilTimestamp: Double {
        get { defaults.double(forKey: Key.noFlyUntilTimestamp.rawValue) }
        set { defaults.set(newValue, forKey: Key.noFlyUntilTimestamp.rawValue) }
    }

    static var tissuesPN2JSON: String {
        get { defaults.string(forKey: Key.tissuesPN2JSON.rawValue) ?? "" }
        set { defaults.set(newValue, forKey: Key.tissuesPN2JSON.rawValue) }
    }

    /// v2.0.1 (감사 P1): 감압 의무를 진 채 수면에 도달했는지 — 다이브 단위 래치의 영속본.
    ///   크래시 후 finalize에서도 요약·경보가 같은 판정을 쓰도록 한다.
    static var surfacedWithDecoObligation: Bool {
        get { defaults.bool(forKey: Key.surfacedWithDecoObligation.rawValue) }
        set { defaults.set(newValue, forKey: Key.surfacedWithDecoObligation.rawValue) }
    }

    /// 수심 상실로 이번 다이브의 NDL·TTS가 무효인가 — vm.decoReadingsInvalidThisDive의 영속본. 없으면 false(유효).
    static var decoReadingsInvalid: Bool {
        get { defaults.bool(forKey: Key.decoReadingsInvalid.rawValue) }
        set {
            if newValue { defaults.set(true, forKey: Key.decoReadingsInvalid.rawValue) }
            else { defaults.removeObject(forKey: Key.decoReadingsInvalid.rawValue) }
        }
    }

    /// v2.0.1 (감사): 시작 스냅샷의 수면 기압이 미확정(측정 없이 1.0 폴백)인가 —
    ///   수중 재부팅 재개(onDiveResume)가 그대로 물려받아, 첫 유효 측정을 1회·보수 방향으로만 채택한다.
    static var surfacePressureProvisional: Bool {
        get { defaults.bool(forKey: Key.surfacePressureProvisional.rawValue) }
        set { defaults.set(newValue, forKey: Key.surfacePressureProvisional.rawValue) }
    }

    /// v2.0.1 (감사 3라운드 F057/F079): 스쿠버 로그 누적값 스냅샷. nil을 대입하면 키를 지운다.
    ///   디코드 실패(손상·구 포맷)는 nil — 복구 finalize는 그때 값을 지어내지 않고 '미기록'을 저장한다.
    static var scubaLogAccumulators: ScubaLogAccumulators? {
        get {
            guard let json = defaults.string(forKey: Key.scubaLogAccumulatorsJSON.rawValue),
                  let data = json.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(ScubaLogAccumulators.self, from: data)
        }
        set {
            guard let newValue,
                  let data = try? JSONEncoder().encode(newValue),
                  let json = String(data: data, encoding: .utf8) else {
                defaults.removeObject(forKey: Key.scubaLogAccumulatorsJSON.rawValue)
                return
            }
            defaults.set(json, forKey: Key.scubaLogAccumulatorsJSON.rawValue)
        }
    }

    /// 2.2 (lane timezone): 다이브 시작 시의 시간대. nil을 대입하면 키를 지운다. 디코드 실패는 nil —
    ///   복구 finalize는 그때 지금 시간대를 추정으로 적는다(inferredAtMigration, 2.2 이전 빌드에서 시작한 다이브와 같다).
    static var diveStartTimeZone: DiveTimeZoneStamp? {
        get {
            guard let json = defaults.string(forKey: Key.diveStartTimeZoneJSON.rawValue),
                  let data = json.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(DiveTimeZoneStamp.self, from: data)
        }
        set {
            guard let newValue,
                  let data = try? JSONEncoder().encode(newValue),
                  let json = String(data: data, encoding: .utf8) else {
                defaults.removeObject(forKey: Key.diveStartTimeZoneJSON.rawValue)
                return
            }
            defaults.set(json, forKey: Key.diveStartTimeZoneJSON.rawValue)
        }
    }

    /// v2.2 (lane B): 산소 노출 장부.
    ///   v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 없거나 디코드 실패면 **복원 전 장부**(OxygenExposureLedger.unrestored — 잔류·24시간
    ///   OTU를 모름)다. 종전에는 빈 장부(잔류 0)로 읽어, 2.1.x에서 올라온 워치가 직전 다이브의 CNS를 0으로 시작했다 — 0이라 가정한
    ///   허위 정확도다. DiveLogStore.restoreOxygenLedgerIfNeeded가 최근 로그로 다시 계산해 키를 쓴다(값을 지어내지 않는다).
    static var oxygenExposureLedger: OxygenExposureLedger {
        get {
            guard let json = defaults.string(forKey: Key.oxygenExposureLedgerJSON.rawValue),
                  let data = json.data(using: .utf8),
                  let ledger = try? JSONDecoder().decode(OxygenExposureLedger.self, from: data) else {
                return .unrestored
            }
            return ledger
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue),
                  let json = String(data: data, encoding: .utf8) else { return }
            defaults.set(json, forKey: Key.oxygenExposureLedgerJSON.rawValue)
        }
    }

    /// v2.2 (cns 레인): 장부를 최근 로그로 다시 계산해야 하는가 — 키가 없거나(2.1.x에서 올라온 첫 실행·퍼지·원격 초기화 뒤) 손상됐다.
    static var oxygenExposureLedgerNeedsRestore: Bool {
        guard let json = defaults.string(forKey: Key.oxygenExposureLedgerJSON.rawValue),
              let data = json.data(using: .utf8) else { return true }
        return (try? JSONDecoder().decode(OxygenExposureLedger.self, from: data)) == nil
    }

    /// 초기화 목록(원격 wipe·최초 실행 퍼지)이 참조할 전체 키 문자열.
    /// 새 키를 Key에 추가하면 자동으로 두 목록에 포함된다 — 이것이 이 타입의 존재 이유다.
    static var allKeyStrings: [String] { Key.allCases.map(\.rawValue) }
}

#endif
