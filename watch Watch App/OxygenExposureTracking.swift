//
//  OxygenExposureTracking.swift
//  watch Watch App
//
//  v2.2 (lane B): 산소 노출(CNS%·OTU)의 **다이브 단위 상태와 다이브 사이 장부** — 순수 타입만 둔다.
//  산식은 OxygenToxicity(두 타깃 미러)가, 적산은 DiveCoreEngine.tick이 ppO₂ 알람과 **같은 ppO₂**로 한다.
//  이 파일은 '무엇을 이어받고, 언제 무엇을 영속하는가'만 정한다(OxygenExposureTrackingTests가 표로 고정).
//
//  수명 주기:
//    다이브 시작(performDiveStartInitialization) — 장부의 잔류 CNS를 시작 시각까지 반감기 90분으로 배출해 이어받는다.
//    다이브 중(tick1s)                            — 가스 적분과 같은 diveSeconds 델타로 적산. 갭 보정 틱은 조직·가스와
//                                                   같은 보수 수심을 ppO₂ 하한으로 쓴다. 다이브 중에는 배출하지 않는다.
//    다이브 종료(finalizeScubaDiveEnd)            — 종료 CNS를 장부에 남기고, 이번 다이브 OTU를 24 h 목록에 더한다.
//    수중 재부팅 재개(onDiveResume)               — 10 s 스냅샷(ScubaLogAccumulators)이 같은 다이브면 그 값과 적산 초를
//                                                   이어받는다. 없으면 잔류에서 다시 시작해 다이브 전체를 보수 수심으로 적산한다.
//    복구 finalize(스냅샷 없음)                   — 값을 지어내지 않는다: 로그는 '미기록'(nil), 장부의 잔류는 **'알 수 없음(데이터
//                                                   부족)'**이 된다(v2.2 cns 레인, 오너 결정 2026-09-27 §3 — 0이나 하한을 정확한 값처럼
//                                                   쓰지 않는다). 하한은 시작 시점 잔류를 크레딧 없이 붙잡은 값이다. '알 수 없음'은 **그 다이브**
//                                                   종료 24시간 뒤 풀린다(cnsUnknownUntil) — 뒤 다이브들이 연장하지 않는다.
//    업데이트 후 첫 실행(장부 없음)               — 최근 24시간의 워치 로그(수심 프로파일 + 탱크 O₂)로 다시 계산한다
//                                                   (OxygenExposureRestore). 데이터가 부족한 로그가 있으면 '알 수 없음'.
//
//  영속: 장부는 DiveSessionStore.oxygenExposureLedger(키가 allKeyStrings에 들어가 최초 실행 퍼지·원격 초기화가 함께 지운다).
//        키가 없거나 손상됐으면 '복원 전'(알 수 없음)으로 읽고, DiveLogStore가 로그로 복원해 키를 쓴다.
//        다이브 중 값은 CloudKit 필드가 아니다 — 워치 로그 레코드와 WatchConnectivity 페이로드에만 실린다.
//

import Foundation

// MARK: - 다이브 한 번의 라이브 상태

/// 다이브 한 번의 라이브 산소 노출.
nonisolated struct OxygenExposureState: Equatable {
    /// 다이브 시작 때 이어받은 잔류 CNS(%) — 이전 다이브 몫.
    var startCNSPercent: Double
    /// 현재 CNS(%) — 잔류 포함. 다이브 중에는 줄지 않는다.
    var cnsPercent: Double
    /// 이번 다이브의 OTU.
    var otu: Double
    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 이어받은 잔류를 **아는가**. false면 `startCNSPercent`·`cnsPercent`는
    ///   하한(아는 부분)일 뿐이다 — 이전 다이브의 데이터가 부족했다(복원 불가·스냅샷 없는 복구). 계기는 숫자 대신 '—'를,
    ///   로그는 종료 CNS 대신 nil을 쓴다(loggableEndCNSPercent). 알람은 하한으로 판정한다(하한이 100 %면 실제도 100 % 이상).
    var residualKnown: Bool
    /// v2.2 (cns 레인, 오너 결정 §3): 이번 다이브에 ppO₂가 CNS 모델 범위(1.6 bar)를 **넘은 적이 있는가**. 넘은 구간의 CNS는
    ///   1.6 bar 줄의 속도로만 누적했다(외삽 금지) — 이 표시가 그 값이 하한이라는 사실을 로그와 화면에 남긴다.
    var exceededModelRange: Bool

    init(startCNSPercent: Double, cnsPercent: Double? = nil, otu: Double = 0,
         residualKnown: Bool = true, exceededModelRange: Bool = false) {
        let start = (startCNSPercent.isFinite && startCNSPercent > 0) ? startCNSPercent : 0
        self.startCNSPercent = start
        if let cnsPercent, cnsPercent.isFinite {
            self.cnsPercent = max(start, cnsPercent)   // 다이브 중 CNS는 시작 잔류 아래로 내려가지 않는다
        } else {
            self.cnsPercent = start
        }
        self.otu = (otu.isFinite && otu > 0) ? otu : 0
        self.residualKnown = residualKnown
        self.exceededModelRange = exceededModelRange
    }

    /// 로그(SwiftData 레코드·아이폰 페이로드)에 적을 종료 CNS — 잔류를 모르면 nil(허위 정확도 금지). 아이폰은 nil이면
    ///   프로파일로 '계산값'(이번 다이브 몫, 잔류 제외라고 밝힘)을 보인다.
    var loggableEndCNSPercent: Double? {
        residualKnown ? cnsPercent : nil
    }

    /// `seconds` 동안 `ppO2`에 노출된 뒤의 상태.
    ///   v2.2 (cns 레인, 오너 결정 §3): ppO₂ > 1.6 bar 구간은 1.6 bar 줄의 속도로만 누적하고 `exceededModelRange`를 세운다
    ///   (다이브 단위 래치 — 다이브 중 다시 내려가지 않는다).
    func advanced(ppO2: Double, seconds: Double) -> OxygenExposureState {
        var next = self
        next.cnsPercent += OxygenToxicity.cnsIncrement(ppO2: ppO2, seconds: seconds)
        next.otu += OxygenToxicity.otuIncrement(ppO2: ppO2, seconds: seconds)
        if seconds.isFinite, seconds > 0, OxygenToxicity.isOutsideCNSModel(ppO2: ppO2) {
            next.exceededModelRange = true
        }
        return next
    }
}

// MARK: - 다이브 사이 장부 (영속)

/// 끝난 다이브들의 산소 노출 장부 — 잔류 CNS와 24시간 OTU 목록.
///
/// 저장 형식에 필드를 더할 때는 아래 `init(from:)`에 `decodeIfPresent ?? 기본값`으로 넣고 구 JSON 디코드 테스트를
/// 같은 변경에 추가할 것(CLAUDE.md — 기본값이 있어도 합성 디코더는 키를 요구한다).
nonisolated struct OxygenExposureLedger: Codable, Equatable {
    /// `cnsAsOf` 시점의 CNS(%) — 마지막 다이브 종료 시 값.
    var cnsPercent: Double = 0
    /// 그 값이 유효했던 시각(마지막 다이브 종료). nil이면 장부가 비어 있다.
    var cnsAsOf: Date? = nil
    /// 끝난 다이브들의 OTU(24시간 밖은 기록할 때 잘라낸다).
    var otuEntries: [OxygenToxicity.OTUEntry] = []
    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 잔류가 '알 수 없음(데이터 부족)'인 동안의 끝 — 그 전까지 `cnsPercent`는 **하한**이다.
    ///   nil = 앎. 값을 모르는 다이브(복원 불가 로그·스냅샷 없는 복구)의 **종료 + 24시간**(모델의 초기화 규칙)으로 한 번 정해지고,
    ///   뒤 다이브의 기록은 이 시각을 옮겨 실을 뿐 **연장하지 않는다**(otuUnknownUntil과 같은 규칙).
    ///   리뷰(2026-09-27): 종전에는 Bool + `cnsAsOf`(마지막 다이브 종료)부터 24시간이라, 24시간 안에 다이브를 이어 가는 리브어보드에서는
    ///   다이브마다 만료가 하루씩 밀려 여행 내내 가스 페이지가 '—', 모든 로그의 종료 CNS가 nil이었다. 그 다이브의 기여는 종료 24시간
    ///   뒤 모델상 이미 0이다: 사이 다이브 동안은 배출이 없지만, 하루 다이브 시간을 5시간으로 잡아도 수면 시간이 19시간(12.7 반감기,
    ///   기여 × 1.5e-4)이라 표시 정밀도(정수 내림) 아래다 — 연장해도 안전상 얻는 것이 없고 기록만 잃는다.
    ///   `.distantFuture`는 복원 전 장부(기준 없음)다 — 첫 기록이 그 기록 시점 + 24시간으로 잘라 낸다.
    var cnsUnknownUntil: Date? = nil
    /// v2.2 (cns 레인): 값을 모르는 다이브의 OTU가 24시간 창을 벗어나는 시각. 그 전까지 24시간 OTU는 '알 수 없음'이다. nil = 모두 앎.
    var otuUnknownUntil: Date? = nil

    init(cnsPercent: Double = 0, cnsAsOf: Date? = nil, otuEntries: [OxygenToxicity.OTUEntry] = [],
         cnsUnknownUntil: Date? = nil, otuUnknownUntil: Date? = nil) {
        self.cnsPercent = cnsPercent
        self.cnsAsOf = cnsAsOf
        self.otuEntries = otuEntries
        self.cnsUnknownUntil = cnsUnknownUntil
        self.otuUnknownUntil = otuUnknownUntil
    }

    private enum CodingKeys: String, CodingKey { case cnsPercent, cnsAsOf, otuEntries, cnsUnknownUntil, otuUnknownUntil }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        cnsPercent = try c.decodeIfPresent(Double.self, forKey: .cnsPercent) ?? 0
        cnsAsOf = try c.decodeIfPresent(Date.self, forKey: .cnsAsOf)
        otuEntries = try c.decodeIfPresent([OxygenToxicity.OTUEntry].self, forKey: .otuEntries) ?? []
        // v2.2 (cns 레인): 2.2(154)가 쓴 장부에는 두 키가 없다 → 앎(그 빌드의 의미 그대로). decodeIfPresent(CLAUDE.md 규칙).
        cnsUnknownUntil = try c.decodeIfPresent(Date.self, forKey: .cnsUnknownUntil)
        otuUnknownUntil = try c.decodeIfPresent(Date.self, forKey: .otuUnknownUntil)
    }

    /// `now` 시점의 잔류 CNS(%) — `isResidualKnown(at:)`이 거짓이면 **하한**(아는 부분)이다.
    func residualCNS(at now: Date) -> Double {
        guard let asOf = cnsAsOf else { return 0 }
        return OxygenToxicity.cnsAfterSurfaceInterval(cnsPercent, seconds: now.timeIntervalSince(asOf))
    }

    /// v2.2 (cns 레인): `now` 시점의 잔류를 아는가. 모르던 잔류도 **값을 모르는 다이브**의 종료 24시간 뒤에는 모델상 0이다(초기화
    ///   규칙) — 마지막 다이브가 아니라 그 다이브가 기준이다(cnsUnknownUntil 주석).
    func isResidualKnown(at now: Date) -> Bool {
        guard let until = cnsUnknownUntil else { return true }
        return now >= until
    }

    /// `now` 기준 24시간 OTU — 끝난 다이브들 + 진행 중 다이브의 OTU. `isDailyOTUKnown(at:)`이 거짓이면 하한이다.
    func dailyOTU(at now: Date, liveDiveOTU: Double = 0) -> Double {
        OxygenToxicity.dailyOTU(entries: otuEntries, now: now) + ((liveDiveOTU.isFinite && liveDiveOTU > 0) ? liveDiveOTU : 0)
    }

    /// v2.2 (cns 레인): `now` 기준 24시간 OTU를 아는가.
    func isDailyOTUKnown(at now: Date) -> Bool {
        guard let until = otuUnknownUntil else { return true }
        return now >= until
    }

    /// 새 다이브의 시작 상태 — 잔류를 시작 시각까지 배출해 이어받는다(모르면 하한 + residualKnown false).
    func startingDive(at start: Date) -> OxygenExposureState {
        OxygenExposureState(startCNSPercent: residualCNS(at: start), residualKnown: isResidualKnown(at: start))
    }

    /// 다이브 종료를 기록한 새 장부. 종료 CNS가 다음 잔류의 출발점이 되고, 24시간 밖 OTU는 잘라낸다.
    ///   v2.2 (cns 레인): 다이브가 모르는 잔류에서 시작했으면 종료 CNS도 하한이다 — 그 사실을 장부가 이어받는다. 단 '모름'의 끝은
    ///   **옮겨 싣기만** 한다(cnsUnknownUntil 주석 — 리뷰 2026-09-27: 종전에는 이 기록이 만료를 이 종료 + 24시간으로 밀었다).
    func recordingDiveEnd(at end: Date, state: OxygenExposureState) -> OxygenExposureLedger {
        var next = self
        next.cnsPercent = state.cnsPercent.isFinite ? max(0, state.cnsPercent) : 0
        next.cnsAsOf = end
        next.cnsUnknownUntil = Self.carriedCNSUnknownUntil(cnsUnknownUntil, residualKnown: state.residualKnown, end: end)
        var entries = otuEntries.filter { end.timeIntervalSince($0.endedAt) < OxygenToxicity.dailyOTUWindowSeconds }
        if state.otu.isFinite, state.otu > 0 {
            entries.append(OxygenToxicity.OTUEntry(endedAt: end, otu: state.otu))
        }
        next.otuEntries = entries
        next.otuUnknownUntil = Self.clampedUnknownUntil(otuUnknownUntil, end: end, window: OxygenToxicity.dailyOTUWindowSeconds)
        return next
    }

    /// '모름'의 만료 시각을 다음 기록에 옮긴다 — 이미 지났으면 지우고, 기록 시점 + 24시간을 넘기지 않는다
    ///   (복원 전 장부의 '끝까지 모름'이 다이브 종료 뒤 영구히 남지 않게: 그 전의 어떤 다이브도 이 종료보다 먼저 끝났다).
    ///   `window`는 그 '모름'이 풀리는 규칙의 길이다 — OTU는 24시간 창(dailyOTUWindowSeconds), CNS는 24시간 초기화 규칙(cnsResetAfterSeconds).
    static func clampedUnknownUntil(_ until: Date?, end: Date, window: TimeInterval) -> Date? {
        guard let until, until > end else { return nil }
        return min(until, end.addingTimeInterval(window))
    }

    /// 다이브 종료 기록의 CNS '모름' 만료 — **연장하지 않는다.**
    ///   · 잔류를 알고 시작한 다이브 → 앎(nil). 그 시작 시점에 이전 '모름'은 이미 끝나 있었다.
    ///   · 모르고 시작했고 장부에 만료가 있다 → 그 시각을 옮겨 싣는다(clampedUnknownUntil). 다이브 중에 지났으면 앎이다.
    ///   · 모르고 시작했는데 장부에 만료가 없다(방어 — 스냅샷이 '모름'을 들고 왔는데 장부는 모를 때) → 이 종료 + 24시간. 모르는
    ///     몫은 이 다이브 시작 전에 끝난 다이브에서 왔으므로 이보다 늦게 끝날 수 없다.
    static func carriedCNSUnknownUntil(_ until: Date?, residualKnown: Bool, end: Date) -> Date? {
        guard !residualKnown else { return nil }
        guard let until else { return end.addingTimeInterval(OxygenToxicity.cnsResetAfterSeconds) }
        return clampedUnknownUntil(until, end: end, window: OxygenToxicity.cnsResetAfterSeconds)
    }

    /// 값을 모르는 다이브(스냅샷 없는 복구 finalize · 업데이트 복원에서 데이터가 부족한 로그)의 종료.
    ///   v2.2 (cns 레인, 오너 결정 2026-09-27 §3): 그 다이브의 노출을 **0으로 가정하지 않는다** — 잔류는 '알 수 없음(데이터 부족)'이
    ///   되고, 이 종료부터 24시간(모델의 초기화 규칙) 뒤 다시 앎이 된다. 그 다이브의 OTU도 24시간 창을 벗어날 때까지 모른다.
    ///   하한(`cnsPercent`)은 종전 규칙 그대로다: 다이브 시작 이후 구간에 배출 크레딧을 주지 않고 시작 시각 값을 붙잡는다 —
    ///   알람은 다음 다이브에서 이 하한으로 판정한다(하한이 100 %면 실제도 100 % 이상).
    func recordingUnknownDive(start: Date?, end: Date) -> OxygenExposureLedger {
        var next = self
        next.cnsPercent = residualCNS(at: min(start ?? end, end))
        next.cnsAsOf = end
        // 이 다이브의 기여가 모델상 0이 되는 시각. 그 전의 '모름'은 모두 이보다 먼저 끝난다(복원 전의 '끝까지 모름'도 여기서 정해진다).
        next.cnsUnknownUntil = end.addingTimeInterval(OxygenToxicity.cnsResetAfterSeconds)
        next.otuEntries = otuEntries.filter { end.timeIntervalSince($0.endedAt) < OxygenToxicity.dailyOTUWindowSeconds }
        // 이 다이브의 OTU가 창을 벗어나는 시각. 그 전의 '모름'은 모두 이보다 먼저 끝난다(복원 전의 '끝까지 모름'도 여기서 끝이 정해진다).
        next.otuUnknownUntil = end.addingTimeInterval(OxygenToxicity.dailyOTUWindowSeconds)
        return next
    }

    /// v2.2 (cns 레인): 복원 전 장부 — 키가 없거나 손상됐다. 잔류·24시간 OTU 모두 '알 수 없음'(기준 시각 없음 → 끝까지).
    ///   DiveLogStore.restoreOxygenLedgerIfNeeded가 최근 로그로 다시 계산해 이 상태를 벗긴다.
    static let unrestored = OxygenExposureLedger(cnsUnknownUntil: .distantFuture, otuUnknownUntil: .distantFuture)
}

// MARK: - 틱 입력 (tick1s가 DiveCoreEngine에 넘기는 값)

/// 이번 틱에 적산할 구간 — 가스 적분(`diveSeconds − lastGasDiveSeconds`)과 같은 규칙이라 AOD 서스펜드 갭 보정과
///   자동으로 정합한다. 판정만 여기 두고, ppO₂는 DiveCoreEngine이 알람과 같은 값으로 계산한다.
nonisolated enum OxygenExposureTick {
    /// 적산할 초. 다이브 중이 아니면 0(Ready·센서 상실 hold·복구 대기 — 모두 isDiving == false).
    static func seconds(isDiving: Bool, diveSeconds: Int, lastIntegratedDiveSeconds: Int) -> Double {
        guard isDiving else { return 0 }
        return Double(max(0, diveSeconds - lastIntegratedDiveSeconds))
    }

    /// 갭 보정 틱의 ppO₂ 하한 수심 — 조직 로딩·가스 적분이 쓰는 보수 수심(pendingLoadDepthMax)과 같다.
    ///   정상 틱은 0(하한 없음 → 알람의 ppO₂ 그대로).
    static func floorDepth(didCompensateGap: Bool, gapLoadDepth: Double) -> Double {
        guard didCompensateGap, gapLoadDepth.isFinite else { return 0 }
        return max(0, gapLoadDepth)
    }
}

// MARK: - 수중 재부팅 재개

/// 뷰(DiveMainView.onDiveResume)에서만 부르므로 기본 격리(MainActor) — ScubaLogAccumulators가 MainActor 타입이다.
enum OxygenExposureResume {
    struct Seed: Equatable {
        let state: OxygenExposureState
        /// 이미 적산된 diveSeconds — 이 값부터의 델타를 다음 틱이 보수 수심으로 적산한다.
        let integratedDiveSeconds: Int
    }

    /// 재개 시드. 같은 다이브(시작 시각 일치)의 10 s 스냅샷이 산소 값을 들고 있으면 그대로 잇고,
    ///   아니면 장부의 잔류에서 시작해 다이브 전체(0초부터)를 다시 적산하게 한다 — 그 적산은 갭 보정 틱의 보수 수심(재부팅 전
    ///   최대 수심 이상)을 쓰므로 과대 방향이다.
    static func seed(snapshot: ScubaLogAccumulators?,
                     recoveredDiveStartEpoch: Double?,
                     seededDiveSeconds: Int,
                     ledger: OxygenExposureLedger,
                     now: Date) -> Seed {
        if let snap = snapshot,
           let start = recoveredDiveStartEpoch, start > 0,
           snap.diveStartEpoch > 0,
           abs(snap.diveStartEpoch - start) <= ScubaLogAccumulators.diveStartMatchTolerance,
           let cns = snap.o2CNSPercent, let otu = snap.o2OTU, let integrated = snap.o2IntegratedSeconds {
            return Seed(state: snap.oxygenExposureState(cns: cns, otu: otu),
                        integratedDiveSeconds: max(0, min(integrated, seededDiveSeconds)))
        }
        let startDate = recoveredDiveStartEpoch.flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil } ?? now
        return Seed(state: ledger.startingDive(at: min(startDate, now)), integratedDiveSeconds: 0)
    }
}

// MARK: - 로그 없이 정리되는 크래시 다이브 (프리다이브 진입 finalize)

/// 크래시로 남은 스쿠버 세션을 **로그 없이** 정리하는 경로(DiveSessionController.restoreFromPersistence(enteringFreedive:))의 장부.
///
/// v2.2 (lane B 리뷰): 그 경로는 비행금지만 등록하고 산소 장부를 건드리지 않아, 크래시한 다이브의 CNS가 사라지고 이전 잔류는
///   그 다이브 구간 내내 배출 크레딧을 받았다 — '값이 없으면 크레딧도 없다'는 이 레인의 규약과 반대였다.
///   · 같은 다이브(시작 시각 일치)의 10 s 스냅샷이 산소 값을 들고 있으면 그 CNS·OTU로 **지금** 끝난 것으로 기록한다 —
///     마지막 스냅샷 이후 앱이 죽어 있던 구간에는 배출 크레딧이 없다(보수).
///   · 없으면(스냅샷 없음·다른 다이브·2.1.x 스냅샷) 값을 모르는 다이브로 기록한다 — 잔류를 다이브 시작 값으로 붙잡는다.
///   stale(12 h 초과) 분기는 여기를 쓰지 않는다: 그 다이브의 노출을 '지금' 기록하면 이미 배출됐을 CNS·24 h 밖 OTU를 되살린다.
/// ScubaLogAccumulators가 MainActor 타입이라 기본 격리(MainActor) — 호출부(DiveSessionController)도 @MainActor다.
enum OxygenExposureUnfinalizedDive {
    static func ledger(_ ledger: OxygenExposureLedger,
                       snapshot: ScubaLogAccumulators?,
                       savedDiveStartEpoch: Double,
                       now: Date) -> OxygenExposureLedger {
        if savedDiveStartEpoch > 0,
           let snap = snapshot, snap.diveStartEpoch > 0,
           abs(snap.diveStartEpoch - savedDiveStartEpoch) <= ScubaLogAccumulators.diveStartMatchTolerance,
           let cns = snap.o2CNSPercent, let otu = snap.o2OTU {
            return ledger.recordingDiveEnd(at: now, state: snap.oxygenExposureState(cns: cns, otu: otu))
        }
        let start = savedDiveStartEpoch > 0 ? Date(timeIntervalSince1970: savedDiveStartEpoch) : nil
        return ledger.recordingUnknownDive(start: start, end: now)
    }
}

// MARK: - 계기 표시 (page 4)

/// 가스·탱크 페이지의 CNS·OTU 칸 — 문자열과 상태색 판정. 색은 상태 술어 뒤에서만 쓴다(CLAUDE.md).
nonisolated enum OxygenExposureDisplay {
    /// 칸 폭을 값과 무관하게 고정하려고 3자리에서 포화한다(GTR의 GasDisplay와 같은 관용).
    static let saturationValue = 999

    /// v2.2 (cns 레인, 오너 결정 2026-09-27 §3): '알 수 없음(데이터 부족)'의 표기 — 이전 다이브의 데이터가 부족해 잔류를 복원하지
    ///   못했다. '--'(추적하지 않음·센서 상실 hold)와 다른 상태라 다른 글자다(U+2014 EM DASH). 0으로 가정한 숫자를 찍지 않는다.
    static let insufficientDataText = "\u{2014}"

    /// nil(추적 안 함) → "--". **내림**이다 — 반올림하면 79.5 %가 흰색 '80'으로 찍혀, 80 %에서 켜지는 주황색·알람(caution)과
    ///   화면 숫자가 어긋난다. 내림이면 '80'이 보이는 순간과 주의(≥ 80 %)가 정확히 같다(아이폰 로그 표시도 같은 규칙).
    ///   v2.2 (cns 레인): `known`이 거짓이면(값이 하한일 뿐) 숫자 대신 '—'.
    static func valueText(_ value: Double?, known: Bool = true) -> String {
        guard let value, value.isFinite else { return "--" }
        guard known else { return insufficientDataText }
        let floored = value < 0 ? 0 : Int(min(value, Double(saturationValue)).rounded(.down))
        return String(min(max(floored, 0), saturationValue))
    }

    /// v2.2 (cns 레인): '—'를 탭하면 설명을 띄울 것인가 — 다이브 밖, Ready 밖에서만(다이브 중·워터락에는 탭이 닿지 않고, 계기 위에
    ///   시트를 띄우지 않는다).
    ///   리뷰(2026-09-27): **탭 대상과 알림의 표시 조건이 모두 이 술어다.** 종전에는 탭 대상이 조건 없이 늘 붙어 있어 그 영역에서
    ///   루트의 더블탭(Idle의 Ready 토글·종료 확인)이 먹히지 않았고, 다이브 밖에서 띄운 알림은 Action Button으로 Ready에 들어가도
    ///   닫히지 않았다 — Ready가 워터락을 켜면 OK를 누를 수 없고, 크라운으로 풀면 readyUnlock이 Ready를 끝낸다. 이제 Ready·다이브
    ///   진입과 같은 렌더에서 알림이 내려간다(ScubaMainScreenV2+V5SwipeCards).
    static func offersInsufficientDataExplanation(isDiving: Bool, isReadyMode: Bool, cnsKnown: Bool, otuKnown: Bool) -> Bool {
        !isDiving && !isReadyMode && (!cnsKnown || !otuKnown)
    }

    /// v2.2 (cns 레인): 80 %는 `.caution`이다(종전 이름 `.warning`) — 알람 레벨과 같은 말을 쓴다. 80 %는 DiveCore의 보수적 사전
    ///   경고 임계이지 독성 경계가 아니다(OxygenToxicity.cnsCautionPercent).
    enum Level: Equatable { case normal, caution, critical, unknown }

    /// CNS 칸의 상태 — 알람 임계와 같은 값.
    static func cnsLevel(_ cnsPercent: Double?) -> Level {
        guard let cnsPercent, cnsPercent.isFinite else { return .unknown }
        if cnsPercent >= OxygenToxicity.cnsCriticalPercent { return .critical }
        if cnsPercent >= OxygenToxicity.cnsCautionPercent { return .caution }
        return .normal
    }
}
