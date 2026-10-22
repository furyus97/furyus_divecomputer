//
//  SyncLocalOnlyFields.swift
//  DiveComputer
//
//  2.2 통합 w1 (오케스트레이터 결정, 판단 순서 1: 안전·데이터 무결성) — iCloud 동기화 결과에 **이 기기에만 있는 값**을 되돌려 싣는다.
//
//  CloudKit의 DiveLog 사본은 이 기기 로그의 손실 있는 투영이다:
//   · cnsPercent · otu · o2ModelRangeExceeded — 매핑은 OxygenExposureCloudSync(2.2 통합 w2; 2.2 cloudon — 2026-09-28 Production
//     배포로 게이트가 열렸다). 게이트 전에 올라간 레코드와 값을 모르는 기기(구버전)가 올린 레코드에는 없으며, 출처 표지
//     ("recorded")가 없는 값은 읽을 때 버려진다. 그래서 아래 '승자에 값이 없을 때만' 규칙은 게이트가 닫혀도 열려도 그대로 맞다:
//     열린 뒤 승자가 기록값을 싣고 오면 그 값이 이긴다(같은 다이브의 워치 기록이라 이 기기 값과 같다).
//   · 프리다이브 서브 잠수의 minHR — HealthKit 파생 심박이라 iCloud 저장 금지(Models+CloudKit가 사본에서만 뺀다).
//   · 서브 잠수 depthSamples — CloudKit 필드 1 MB 한계면 1/2씩 줄이거나 빼거나, 필드 자체를 생략한다.
//   · 서브 잠수 heldSampleIndices(반복된 초의 표시) — 샘플 index를 가리키므로 샘플과 함께 다닌다. 그 키를 모르는 구버전이
//     올린 사본에는 없다.
//  (시간대 세 필드는 신뢰 순위로 고르므로 따로 DiveTimeZoneMigration.carryingLocalStamps가 맡는다.)
//
//  reconcileSyncState의 'await 동안 바뀌었나' 판정이 결정적이 되면서(syncContentDiffers) await 동안 이 기기에서 바뀌지 않은
//  로그는 병합·교체 결과의 사본(클라우드 승자)을 쓴다. 그 사본에 이 값들이 없으므로, 규칙은 mergeLogs와 같다:
//  **승자에 값이 없을 때만** 이 기기 값으로 채운다(다른 기기가 언젠가 이 값을 싣게 되면 그쪽이 이긴다). 이 기기에 없는 로그
//  (새 기기 복원)는 건드리지 않는다. 서브 잠수는 id로 짝짓는다 — 아이폰은 서브 잠수를 편집하지 않으므로 이 기기의 측정값이
//  클라우드의 줄인 사본보다 언제나 같거나 풍부하다.
//

import Foundation

nonisolated enum SyncLocalOnlyFields {

    /// `incoming`(동기화 결과)의 각 로그에, 같은 id의 이 기기 로그(`local`)에만 있는 값을 되돌려 싣는다.
    static func carrying(into incoming: [DiveLog], from local: [DiveLog]) -> [DiveLog] {
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        return incoming.map { log in
            guard let kept = localByID[log.id] else { return log }
            return carrying(into: log, from: kept)
        }
    }

    /// 2.2 cloudon: iCloud 병합에서 **이 기기 사본이 이긴**(더 새것이거나 수정 시각이 같은) 로그에, iCloud 사본만 싣고 온
    ///   워치 기록 사실을 받아들인다 — 산소 노출(기록값)은 이 기기에 없을 때만, 시간대는 더 믿을 만한 쪽(DiveTimeZoneStamp.preferred —
    ///   같은 순위면 이 기기 값). 사용자가 편집하는 필드(메모·위치·버디…)는 건드리지 않는다 — 이긴 쪽 그대로다.
    ///
    ///   왜 필요한가: 게이트가 열리기 전에 iCloud에서 복원한 사본은 산소 값이 비어 있고 시간대가 이 기기의 추정(inferredAtMigration)이다.
    ///   원래 기기가 편집 없이 기록값을 다시 올리면(수동 백업) 수정 시각이 같아 이 기기 사본이 이기고, 종전 병합은 승자를 통째로
    ///   남겨 기록값을 영영 받지 못했다. 게다가 이 기기의 수동 백업(병합 결과 전체 업로드)이 추정 시간대로 서버의 다이브 현지 기록을
    ///   덮었다. 산소 값은 조건부 쓰기라 서버에서 지워지지는 않았지만, 이 기기는 계속 '계산값'을 보였다.
    ///   iCloud 사본의 산소 값은 출처 표지 "recorded"를 통과한 기록값뿐이다(OxygenExposureCloudSync.read) — 계산값이 여기로 올 길은 없다.
    static func adoptingCloudRecordedFacts(into local: DiveLog, from cloud: DiveLog) -> DiveLog {
        var l = local
        if l.cnsPercent == nil { l.cnsPercent = cloud.cnsPercent }
        if l.otu == nil { l.otu = cloud.otu }
        if l.o2ModelRangeExceeded == nil { l.o2ModelRangeExceeded = cloud.o2ModelRangeExceeded }
        l.timeZoneStamp = .preferred(existing: local.timeZoneStamp, incoming: cloud.timeZoneStamp)
        return l
    }

    /// 한 건 — 승자(`winner`)에 없는 기기 전용 값만 `kept`에서 채운다.
    static func carrying(into winner: DiveLog, from kept: DiveLog) -> DiveLog {
        var w = winner
        if w.cnsPercent == nil { w.cnsPercent = kept.cnsPercent }
        if w.otu == nil { w.otu = kept.otu }
        if w.o2ModelRangeExceeded == nil { w.o2ModelRangeExceeded = kept.o2ModelRangeExceeded }

        guard let keptSubs = kept.freediveSubDives, !keptSubs.isEmpty else { return w }
        guard let subs = w.freediveSubDives, !subs.isEmpty else {
            // CloudKit 사본이 필드를 통째로 생략했다(요약만 남겨도 1 MB 초과 — Models+CloudKit의 3단계 강등).
            w.freediveSubDives = keptSubs
            return w
        }
        let keptByID = Dictionary(keptSubs.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        w.freediveSubDives = subs.map { sub in
            guard let k = keptByID[sub.id] else { return sub }
            var s = sub
            if s.minHR == nil { s.minHR = k.minHR }
            // 반복 표시는 샘플 index를 가리키므로 샘플과 함께 옮긴다. 샘플 수가 같은데 승자에 표시만 없으면
            // (그 키를 모르는 구버전이 올린 사본) 이 기기의 표시를 채운다.
            if (s.depthSamples?.count ?? 0) < (k.depthSamples?.count ?? 0) {
                s.depthSamples = k.depthSamples
                s.heldSampleIndices = k.heldSampleIndices
            } else if s.heldSampleIndices == nil, s.depthSamples?.count == k.depthSamples?.count {
                s.heldSampleIndices = k.heldSampleIndices
            }
            return s
        }
        return w
    }
}
