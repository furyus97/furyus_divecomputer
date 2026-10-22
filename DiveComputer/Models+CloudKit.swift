//
//  Models+CloudKit.swift
//  DiveComputer
//
//  CKRecord ↔ Model 변환 Extension (iOS 전용)
//

#if os(iOS)
import Foundation
import CloudKit

// MARK: - CloudKit Record Type 상수

enum CloudKitRecordType {
    static let diveLog = "DiveLog"
    static let diveLogDeletion = "DiveLogDeletion"
    static let diveReport = "DiveReport"
    static let diveReportDeletion = "DiveReportDeletion"   // AI 리포트 삭제 툼스톤(크로스기기 부활 방지)
    static let userProfile = "UserProfile"
}

// MARK: - DiveLog ↔ CKRecord

extension DiveLog {

    /// DiveLog → CKRecord
    func toCKRecord() -> CKRecord {
        let recordID = CKRecord.ID(recordName: id.uuidString)
        let record = CKRecord(recordType: CloudKitRecordType.diveLog, recordID: recordID)

        record["date"] = date as NSDate
        record["maxDepth"] = maxDepth as NSNumber
        record["avgDepth"] = avgDepth as NSNumber
        record["duration"] = duration as NSNumber
        record["avgSAC"] = avgSAC as NSNumber
        record["startBar"] = startBar as NSNumber
        record["endBar"] = endBar as NSNumber
        record["totalDives"] = totalDives as NSNumber
        record["modifiedDate"] = modifiedDate as NSDate

        // TankConfig → JSON String
        if let data = try? JSONEncoder().encode(tankConfig), let json = String(data: data, encoding: .utf8) {
            record["tankConfigJSON"] = json as NSString
        }

        // v1.1.5 (2026-07): location은 nil이어도 **항상** 기록한다(빈 문자열 = 지움 마커).
        //   기존 `location as? NSString`은 nil일 때 키 자체가 새 CKRecord에서 빠지고, 업로드가
        //   savePolicy:.changedKeys라 서버의 옛 위치명이 그대로 남았다 → 사용자가 잘못 지오코딩된
        //   위치명을 지워도 재설치/2번째 기기에서 부활. note/buddy(항상 기록)·photoIDs("[]" 마커)와 동일 패턴으로 정렬.
        record["location"] = (location ?? "") as NSString

        // GPS 좌표
        if let entry = entryPoint {
            record["entryPointLat"] = entry.latitude as NSNumber
            record["entryPointLng"] = entry.longitude as NSNumber
        }
        if let exit = exitPoint {
            record["exitPointLat"] = exit.latitude as NSNumber
            record["exitPointLng"] = exit.longitude as NSNumber
        }

        // 수온
        record["waterTempMin"] = waterTempMin as? NSNumber
        record["waterTempMax"] = waterTempMax as? NSNumber
        record["waterTempAvg"] = waterTempAvg as? NSNumber

        // 비행금지 시간
        record["noFlyUntil"] = noFlyUntil as? NSDate

        // 다이빙 모드
        record["diveMode"] = diveMode?.rawValue as? NSString

        // v1.2 (2026-06 audit, 완전성 점검): 항상 기록 — 마지막 사진 연결 해제(photoIDs=nil) 시
        //   키를 생략하면 .changedKeys 정책상 서버의 stale ID 목록이 영영 안 지워져
        //   재설치/타 기기에서 유령 사진 참조가 부활한다. nil이면 "[]"를 명시 기록해 서버를 클리어.
        if let photoIDs,
           let data = try? JSONEncoder().encode(photoIDs),
           let json = String(data: data, encoding: .utf8) {
            record["photoIDsJSON"] = json as NSString
        } else {
            record["photoIDsJSON"] = "[]" as NSString
        }

        // Estimated Dive Route — JSON 문자열로 인코딩 (CloudKit 동기화 보존)
        if let samples = routeSamples, !samples.isEmpty,
           let data = try? JSONEncoder().encode(samples),
           let json = String(data: data, encoding: .utf8) {
            record["routeSamplesJSON"] = json as NSString
        }
        if let metrics = routeMetrics,
           let data = try? JSONEncoder().encode(metrics),
           let json = String(data: data, encoding: .utf8) {
            record["routeMetricsJSON"] = json as NSString
        }

        // v1.2: 프리다이브 서브잠수 배열 — JSON 문자열로 인코딩 (routeSamplesJSON 패턴, 하위호환)
        //   CloudKit 필드 1MB 한계 가드: 인코딩이 너무 크면 각 잠수의 수심 프로파일을 1/2씩
        //   다운샘플(요약·시간·거리·최대수심은 보존)해 업로드 실패를 방지.
        if let subDives = freediveSubDives, !subDives.isEmpty {
            // v1.2 (2026-06 audit V3-hr-residue): minHR(HealthKit 파생 심박)은 iCloud 저장 금지(F1 원칙).
            //   CloudKit 사본에서만 제거 — 옵셔널이라 인코딩 시 키 생략, 수신측 synthesized Codable이 nil 복원.
            //   로컬 로그·기기 내 표시는 그대로. 서버 잔존분 제거는 prepareCloudSync의 '최초 1회 전체
            //   업로드(baseline, cloudDeltaUploadBaselineDone.v1)' 또는 수동 백업(전체 업로드 유지)이 보장 —
            //   v1.2 (2026-06 실사용 점검)부터 자동 sync는 델타 업로드라 변경된 로그만 재업로드된다.
            var subs = subDives.map { sub -> FreediveSubDive in
                var s = sub
                s.minHR = nil
                return s
            }
            let limit = 900_000  // 안전 마진(1MB 직전)
            var data = (try? JSONEncoder().encode(subs)) ?? Data()
            var guardLoops = 0
            while data.count > limit, guardLoops < 8 {
                subs = subs.map { sub in
                    guard let samples = sub.depthSamples, samples.count > 60 else { return sub }
                    var s = sub
                    s.depthSamples = stride(from: 0, to: samples.count, by: 2).map { samples[$0] }
                    // 남긴 샘플(짝수 index)의 반복 표시만 새 index로 옮긴다.
                    s.heldSampleIndices = sub.heldSampleIndices.map { $0.filter { $0 % 2 == 0 }.map { $0 / 2 } }
                    return s
                }
                data = (try? JSONEncoder().encode(subs)) ?? Data()
                guardLoops += 1
            }
            // audit: 다운샘플 반복 후에도 한계 초과면 그냥 쓰지 말고 단계적으로 강등한다
            //   (초과 필드를 그대로 쓰면 배치 업로드 전체가 실패).
            //   1) 크기 OK → 그대로 저장.
            //   2) 여전히 초과 → 각 잠수의 depthSamples를 nil로 제거해 요약만 재인코딩.
            //   3) 그래도 초과 → 필드 자체를 생략(서브잠수 동기화 포기, 본문 업로드는 성공).
            if data.count <= limit, let json = String(data: data, encoding: .utf8) {
                record["freediveSubDivesJSON"] = json as NSString
            } else {
                let stripped = subDives.map { sub -> FreediveSubDive in
                    var s = sub
                    s.depthSamples = nil
                    s.heldSampleIndices = nil
                    s.minHR = nil  // v1.2 (2026-06 audit V3): 크기 강등 경로(원본 subDives 기준)에서도 심박 제거 유지
                    return s
                }
                let strippedData = (try? JSONEncoder().encode(stripped)) ?? Data()
                if strippedData.count <= limit, let json = String(data: strippedData, encoding: .utf8) {
                    record["freediveSubDivesJSON"] = json as NSString
                }
                // else: 요약만 남겨도 초과 → 필드 생략(graceful degrade).
            }
        }

        // v2.0 (오너 결정): 다이버가 SPG에서 직접 읽어 입력한 압력이라는 표시.
        //   이 플래그가 동기화되지 않으면 두 번째 기기에서 같은 로그가 다시 '추정'으로 보인다 —
        //   값은 맞는데 출처 표기만 틀리는, 사용자가 고칠 수 없는 상태가 된다.
        //   조건부 기록: 입력하지 않은 로그는 키 자체를 쓰지 않는다.
        if pressureUserEntered == true { record["pressureUserEntered"] = 1 as NSNumber }

        // v2.0 (오너 결정): 액션 버튼 지점 표시 — 조건부 기록(freediveSubDivesJSON과 같은 패턴).
        //   지점이 없으면 키 자체를 쓰지 않으므로 스키마 미배포 환경에서도 기존 동기화 무영향.
        //   프로덕션 스키마 배포 완료(2026-09-05): markersJSON(String) / pressureUserEntered(Int64),
        //   그리고 2차로 dataOwnerToken(String)을 다섯 레코드타입 전부에.
        //   배포 전에 저장된 레코드에는 이 키들이 없으므로 읽기 쪽은 항상 optional 처리를 유지할 것.
        //   크기: 지점 하나당 ~80바이트, 상한 200개 → 최대 ~16KB로 1MB 한계와 무관하다.
        if let marks = markers, !marks.isEmpty,
           let data = try? JSONEncoder().encode(marks),
           let json = String(data: data, encoding: .utf8) {
            record["markersJSON"] = json as NSString
        }

        // v2.0: 프리다이브 세션 메타 — 조건부 기록(gfLow 패턴). 스쿠버 로그는 키 자체를 안 쓰므로
        //   스키마 미배포 환경에서도 스쿠버 동기화 무영향. freediveDiscipline(String)/
        //   freediveSurfaceRestTime(Double)/freediveSubDivesJSON(String)은 프로덕션에 배포 완료.
        if let v = freediveDiscipline { record["freediveDiscipline"] = v as NSString }
        if let v = freediveSurfaceRestTime { record["freediveSurfaceRestTime"] = v as NSNumber }

        // v1.2: 다이브 시점 GF/감압 (옵셔널 — 옛 로그는 미저장)
        if let v = gfLow { record["gfLow"] = v as NSNumber }
        if let v = gfHigh { record["gfHigh"] = v as NSNumber }
        if let v = decoRequired { record["decoRequired"] = (v ? 1 : 0) as NSNumber }

        // v1.1.2 (2026-06): 다이브 후 편집 필드(메모/버디) 라운드트립. (재활성화)
        //   ⚠️ 전제: DiveLog 레코드 타입에 note(String)/buddy(String) 필드가 프로덕션 CloudKit 스키마에
        //      Deploy되어 있어야 한다. 미배포 환경에서 이 쓰기는 레코드를 거부당해 백업 전체가 실패한다
        //      (gfLow/gfHigh/decoRequired = Int(64)도 동일 — 5필드 모두 DiveLog에 배포 필요).
        //   항상 기록 — 사용자가 값을 ""로 지우면 .changedKeys 정책상 서버의 옛 값도 비워야
        //   타 기기/재설치에서 stale 텍스트가 부활하지 않음.
        record["note"] = note as NSString
        record["buddy"] = buddy as NSString

        // 2.2 (lane timezone): 다이브 시간대 — 2.2 cloudon(오너 추가 결정 3, 2026-09-28 Production 배포)부터 게이트가 열려 있다
        //   (DiveTimeZoneCloudSync.fieldsDeployed). 아는 기록만, 있는 값만 쓴다 — 명시적 nil로 다른 기기의 기록을 지우지 않는다
        //   (DiveTimeZoneDataModelTests의 testOpenGateWritesTheZone… · testGateCannotOpenWithoutTheParityList…가 고정).
        DiveTimeZoneCloudSync.write(self, to: record)

        // 2.2 통합 w2 (오너 추가 결정 2026-09-27): 워치가 기록한 산소 노출(CNS·OTU·모델 범위 초과) — 2.2 cloudon(오너 추가 결정 3,
        //   2026-09-28 Production 배포)부터 게이트가 열려 있다(OxygenExposureCloudSync.fieldsDeployed). 저장된 기록값만, 있을 때만,
        //   출처 표지와 함께 쓴다 — 폰의 계산값은 저장되지 않으므로 여기로 올 길이 없다(OxygenExposureCloudSyncTests가 고정).
        OxygenExposureCloudSync.write(self, to: record)

        // v1.2 계정 소유권: raw Apple ID 대신 앱 전용 owner token을 기록.
        //   ⚠️ 이 한 줄이 다섯 인코더 전부에서 dataOwnerToken(String)을 **무조건** 쓴다.
        //   2026-09-03(43b4d3e)에 추가됐으나 프로덕션 스키마에는 09-05까지 배포되지 않았다.
        //   CloudKit Development는 첫 write 때 필드를 자동 생성하지만 Production은 스키마가 잠겨 있어
        //   미정의 필드가 든 레코드를 거부한다 → 디버그 빌드는 멀쩡하고 출시 빌드만 업로드가 전량 실패,
        //   사용자에겐 로컬이 정상으로 보이는데 백업은 0건. 2026-09-05에 다섯 타입 전부 배포 완료.
        //   DiveComputerTests/CloudKitSchemaParityTests가 이 관계를 고정한다(뮤테이션 검증됨).
        AccountDataOwnership.stamp(record)

        return record
    }

    /// CKRecord → DiveLog
    static func from(record: CKRecord) -> DiveLog? {
        guard AccountDataOwnership.canDecode(record) else { return nil }
        guard let date = record["date"] as? Date,
              let maxDepth = record["maxDepth"] as? Double,
              let duration = record["duration"] as? Double
        else { return nil }

        let id = UUID(uuidString: record.recordID.recordName) ?? UUID()
        let avgDepth = record["avgDepth"] as? Double ?? 0
        let avgSAC = record["avgSAC"] as? Double ?? 0
        let startBar = record["startBar"] as? Double ?? 200
        let endBar = record["endBar"] as? Double ?? 50
        let totalDives = record["totalDives"] as? Int ?? 1
        let modifiedDate = record["modifiedDate"] as? Date ?? record.modificationDate ?? Date()

        // TankConfig
        var tankConfig = TankConfig()
        if let json = record["tankConfigJSON"] as? String,
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(TankConfig.self, from: data) {
            tankConfig = decoded
        }

        // v1.1.5 (2026-07): 빈 문자열은 '지움' 마커이므로 nil로 정규화(toCKRecord의 항상-기록과 대칭).
        let location = (record["location"] as? String).flatMap { $0.isEmpty ? nil : $0 }

        // GPS 좌표
        var entryPoint: DiveCoordinate? = nil
        if let lat = record["entryPointLat"] as? Double,
           let lng = record["entryPointLng"] as? Double {
            entryPoint = DiveCoordinate(latitude: lat, longitude: lng)
        }

        var exitPoint: DiveCoordinate? = nil
        if let lat = record["exitPointLat"] as? Double,
           let lng = record["exitPointLng"] as? Double {
            exitPoint = DiveCoordinate(latitude: lat, longitude: lng)
        }

        // 수온
        let waterTempMin = record["waterTempMin"] as? Double
        let waterTempMax = record["waterTempMax"] as? Double
        let waterTempAvg = record["waterTempAvg"] as? Double

        // 비행금지
        let noFlyUntil = record["noFlyUntil"] as? Date

        // 다이빙 모드
        var diveMode: DiveMode? = nil
        if let modeStr = record["diveMode"] as? String {
            diveMode = DiveMode(rawValue: modeStr)
        }

        var photoIDs: [UUID]? = nil
        if let json = record["photoIDsJSON"] as? String,
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([UUID].self, from: data),
           !decoded.isEmpty {
            // v1.2 (2026-06 audit): "[]"(서버 클리어 마커)는 nil로 — 기존 photoIDs=nil 의미 보존.
            photoIDs = decoded
        }

        var log = DiveLog(
            id: id,
            date: date,
            maxDepth: maxDepth,
            avgDepth: avgDepth,
            duration: duration,
            avgSAC: avgSAC,
            startBar: startBar,
            endBar: endBar,
            tankConfig: tankConfig,
            location: location,
            totalDives: totalDives,
            entryPoint: entryPoint,
            exitPoint: exitPoint,
            waterTempMin: waterTempMin,
            waterTempMax: waterTempMax,
            waterTempAvg: waterTempAvg,
            noFlyUntil: noFlyUntil,
            diveMode: diveMode,
            modifiedDate: modifiedDate,
            photoIDs: photoIDs
        )

        // Estimated Dive Route 복원
        if let json = record["routeSamplesJSON"] as? String,
           let data = json.data(using: .utf8),
           let samples = try? JSONDecoder().decode([DiveRouteSample].self, from: data) {
            log.routeSamples = samples
        }
        if let json = record["routeMetricsJSON"] as? String,
           let data = json.data(using: .utf8),
           let metrics = try? JSONDecoder().decode(DiveRouteMetrics.self, from: data) {
            log.routeMetrics = metrics
        }

        // v1.2: 프리다이브 서브잠수 배열 복원
        if let json = record["freediveSubDivesJSON"] as? String,
           let data = json.data(using: .utf8),
           let subDives = try? JSONDecoder().decode([FreediveSubDive].self, from: data) {
            log.freediveSubDives = subDives
        }
        // v2.0: 사용자 입력 압력 표시 — 키가 없으면(구 레코드·스키마 미배포) nil로 남아 추정치 취급.
        if let flag = record["pressureUserEntered"] as? Int64 {
            log.pressureUserEntered = flag != 0
        } else if let flag = record["pressureUserEntered"] as? Int {
            log.pressureUserEntered = flag != 0
        }
        // v2.0: 액션 버튼 지점 표시 — 키가 없으면(구 레코드·스키마 미배포) 조용히 건너뛴다.
        if let json = record["markersJSON"] as? String,
           let data = json.data(using: .utf8),
           let marks = try? JSONDecoder().decode([DiveMarker].self, from: data) {
            log.markers = marks
        }

        // v2.0: 프리다이브 세션 메타 복원 (옛 레코드엔 키 없음 → nil 유지)
        if let v = record["freediveDiscipline"] as? String { log.freediveDiscipline = v }
        if let v = record["freediveSurfaceRestTime"] as? Double { log.freediveSurfaceRestTime = v }

        // v1.2: 다이브 시점 GF/감압 복원
        if let v = record["gfLow"] as? Int { log.gfLow = v }
        if let v = record["gfHigh"] as? Int { log.gfHigh = v }
        if let v = record["decoRequired"] as? Int { log.decoRequired = (v != 0) }

        // v1.1.2 (2026-06): 다이브 후 편집 필드 복원 (옛 레코드엔 키 없음 → 기본 "" 유지)
        if let v = record["note"] as? String { log.note = v }
        if let v = record["buddy"] as? String { log.buddy = v }

        // 2.2 (lane timezone): 읽기는 무해하다(배포 전 레코드엔 키가 없다 → 모름 → 이 기기 규칙이 처리).
        DiveTimeZoneCloudSync.read(from: record, into: &log)

        // 2.2 통합 w2: 산소 노출 — 출처 표지가 "recorded"인 값만 기록값으로 받는다(표지 없는 값은 버린다 → 폰이 다시 계산하고
        //   '계산값'으로 표시한다). 배포 전 레코드에는 키가 없어 아무것도 바뀌지 않는다.
        OxygenExposureCloudSync.read(from: record, into: &log)

        return log
    }
}

extension DiveLogDeletionMarker {
    func toCKRecord() -> CKRecord {
        let recordID = CKRecord.ID(recordName: id.uuidString)
        let record = CKRecord(recordType: CloudKitRecordType.diveLogDeletion, recordID: recordID)
        record["deletedAt"] = deletedAt as NSDate
        AccountDataOwnership.stamp(record)
        return record
    }

    static func from(record: CKRecord) -> DiveLogDeletionMarker? {
        guard AccountDataOwnership.canDecode(record) else { return nil }
        let id = UUID(uuidString: record.recordID.recordName) ?? UUID()
        let deletedAt = record["deletedAt"] as? Date ?? record.modificationDate ?? Date()
        return DiveLogDeletionMarker(id: id, deletedAt: deletedAt)
    }

    /// 리포트 삭제 툼스톤용 CKRecord — 로그 마커와 동일 구조, 별도 레코드타입(diveReportDeletion)이라
    /// 로그/리포트 툼스톤이 섞이지 않는다. from(record:)는 레코드타입 무관(id+deletedAt만 파싱)이라 재사용.
    func toReportDeletionCKRecord() -> CKRecord {
        let recordID = CKRecord.ID(recordName: id.uuidString)
        let record = CKRecord(recordType: CloudKitRecordType.diveReportDeletion, recordID: recordID)
        record["deletedAt"] = deletedAt as NSDate
        AccountDataOwnership.stamp(record)
        return record
    }
}

// MARK: - DiveReport ↔ CKRecord

extension DiveReport {

    /// DiveReport → CKRecord
    func toCKRecord() -> CKRecord {
        let recordID = CKRecord.ID(recordName: id.uuidString)
        let record = CKRecord(recordType: CloudKitRecordType.diveReport, recordID: recordID)

        record["diveDate"] = diveDate as NSDate
        record["diveScore"] = diveScore as NSNumber
        record["summary"] = summary as NSString
        record["maxDepth"] = maxDepth as NSNumber
        record["duration"] = duration as NSNumber
        // Apple HealthKit 지침(2026-06 audit F1 → v1.2 (2026-06 audit V3-hr-residue)): 심박수는
        //   HealthKit 파생 건강 데이터 → iCloud(개인 DB 포함) 저장 금지.
        //   F1: 스칼라 avgHR/maxHR 쓰기 제거. V3 추가 2건:
        //   1) 과거 버전이 이미 올린 서버 레코드의 avgHR/maxHR 잔존값 스크럽 — fresh CKRecord에
        //      nil 대입은 changedKeys에 포함되어 .changedKeys 저장 시 서버 필드가 삭제된다
        //      (키를 단순 생략하면 기존 서버 값이 그대로 남음). prepareCloudSync가 매 성공 사이클마다
        //      전체 리포트를 재업로드하므로 별도 마이그레이션 플래그 불필요.
        //   2) JSON 블롭 내 HR 잔존 제거 — stressZones.peakHR / sacProfiles.avgHR /
        //      comparison.hrVsAvg / depthProfile[].hr 을 CloudKit 사본에서만 0/nil 처리.
        //   로컬 모델·로컬 저장·기기 내 표시는 그대로(F1과 동일 원칙). 수신측은 from(record:) 0 폴백과
        //   UI `> 0` 가드로 "--" 표시(하위호환, 의도된 동작).
        record["avgHR"] = nil
        record["maxHR"] = nil

        // 복잡한 중첩 타입 → JSON String (CloudKit 사본은 HR 필드 제거본으로 인코딩 — id는 원본 보존)
        // v1.2 (2026-06 audit N5, P1): HR '파생' 정보도 제거 — 숫자(peakHR 등)만이 아니라
        //   심박 급상승 '사실'(hrSpike 존/점수항목/추천문구)과 HR 가중 위험 타임라인도
        //   건강 정보다. 로컬 모델·기기 내 표시는 그대로(F1 원칙).
        let ckStressZones = stressZones
            .filter { $0.trigger != .hrSpike }   // 존의 존재 자체가 심박 급상승 기록
            .map {
                StressZone(id: $0.id, startTime: $0.startTime, endTime: $0.endTime,
                           avgDepth: $0.avgDepth, peakHR: 0,
                           avgRiskIndex: $0.avgRiskIndex, trigger: $0.trigger)
            }
        if let data = try? JSONEncoder().encode(ckStressZones), let json = String(data: data, encoding: .utf8) {
            record["stressZonesJSON"] = json as NSString
        }
        let ckSACProfiles = sacProfiles.map {
            SACProfile(id: $0.id, depthBand: $0.depthBand, estimatedSAC: $0.estimatedSAC,
                       sampleCount: $0.sampleCount, avgHR: 0, confidence: $0.confidence)
        }
        if let data = try? JSONEncoder().encode(ckSACProfiles), let json = String(data: data, encoding: .utf8) {
            record["sacProfilesJSON"] = json as NSString
        }
        // v1.2 (2026-06 audit N5): 심박 급상승 추천 문구 제거 — recommendations는 생성 당시
        //   로케일의 문자열이므로, 앱의 모든 로컬라이제이션에서 해당 키의 번역값을 만들어 매칭.
        let hrRecVariants: Set<String> = Set(Bundle.main.localizations.compactMap { loc in
            guard let path = Bundle.main.path(forResource: loc, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { return nil }
            let s = bundle.localizedString(forKey: "analysis.rec.hr_spike", value: "", table: nil)
            return s.isEmpty ? nil : s
        })
        let ckRecommendations = recommendations.filter { !hrRecVariants.contains($0) }
        if let data = try? JSONEncoder().encode(ckRecommendations), let json = String(data: data, encoding: .utf8) {
            record["recommendationsJSON"] = json as NSString
        }
        let ckComparison = DiveComparison(sacVsAvg: comparison.sacVsAvg, hrVsAvg: 0,
                                          maxDepthVsAvg: comparison.maxDepthVsAvg,
                                          durationVsAvg: comparison.durationVsAvg)
        if let data = try? JSONEncoder().encode(ckComparison), let json = String(data: data, encoding: .utf8) {
            record["comparisonJSON"] = json as NSString
        }

        // v1.2 (2026-06 audit N5): riskTimeline은 HR-스트레스 30% 가중 합성 지표(DiveAnalytics)
        //   → 건강 파생 데이터로 보고 CloudKit에서 제외. nil 대입은 과거 버전이 올린 서버
        //   잔존값도 스크럽(.changedKeys에 포함). 수신측 from(record:)는 [] 폴백 — 타 기기에선
        //   타임라인 차트가 비어 보이는 것이 의도된 동작(로컬 생성 기기에선 그대로 표시).
        record["riskTimelineJSON"] = nil

        // v3.4 R3: scoreBreakdown → JSON String
        // v1.2 (2026-06 audit N5): HR 기반 점수 항목(심박 급상승 감점·심박 안정 보너스) 제거 —
        //   항목의 존재/횟수가 곧 심박 기록. 합계가 diveScore와 어긋날 수 있으나 표시용 목록이라 무해.
        let ckScoreBreakdown = scoreBreakdown.filter {
            $0.labelKey != "breakdown.hr_spike" && $0.labelKey != "breakdown.stable_hr"
        }
        if let data = try? JSONEncoder().encode(ckScoreBreakdown), let json = String(data: data, encoding: .utf8) {
            record["scoreBreakdownJSON"] = json as NSString
        }

        // v3.4 R3: depthProfile → JSON String (최대 ~12KB at 500 pts, CKRecord 1MB 제한 이내)
        // 이전: CloudKit round-trip 시 depthProfile 소실 → 다른 기기에서 차트 fallback
        // 수정: JSON 문자열로 저장 → 모든 기기에서 실제 프로필 유지
        // v1.2 (2026-06 audit V3-hr-residue): 포인트별 hr(심박)은 제거본으로 인코딩 — hr은 옵셔널이라
        //   nil이면 JSON에서 키 자체가 생략되고, 수신측 synthesized Codable(decodeIfPresent)이 nil로
        //   복원(하위호환). 차트 렌더에 필요한 t/depth/temp는 그대로 보존.
        if let profile = depthProfile {
            let ckProfile = profile.map { DepthProfilePoint(t: $0.t, depth: $0.depth, temp: $0.temp, hr: nil) }
            if let data = try? JSONEncoder().encode(ckProfile),
               let json = String(data: data, encoding: .utf8) {
                record["depthProfileJSON"] = json as NSString
            }
        }

        AccountDataOwnership.stamp(record)

        return record
    }

    /// CKRecord → DiveReport
    static func from(record: CKRecord) -> DiveReport? {
        guard AccountDataOwnership.canDecode(record) else { return nil }
        guard let diveDate = record["diveDate"] as? Date,
              let diveScore = record["diveScore"] as? Int,
              let summary = record["summary"] as? String,
              let maxDepth = record["maxDepth"] as? Double,
              let duration = record["duration"] as? Double
        else { return nil }

        let avgHR = record["avgHR"] as? Double ?? 0
        let maxHR = record["maxHR"] as? Int ?? 0

        // JSON 디코딩
        let stressZones: [StressZone] = Self.decodeJSON(record["stressZonesJSON"] as? String) ?? []
        let sacProfiles: [SACProfile] = Self.decodeJSON(record["sacProfilesJSON"] as? String) ?? []
        let recommendations: [String] = Self.decodeJSON(record["recommendationsJSON"] as? String) ?? []
        let comparison: DiveComparison = Self.decodeJSON(record["comparisonJSON"] as? String) ?? DiveComparison(sacVsAvg: 0, hrVsAvg: 0, maxDepthVsAvg: 0, durationVsAvg: 0)
        let riskTimeline: [Int] = Self.decodeJSON(record["riskTimelineJSON"] as? String) ?? []
        // v3.4 R3: scoreBreakdown + depthProfile 복원 (backward-compat: 없으면 nil/빈배열)
        let scoreBreakdown: [ScoreBreakdownItem] = Self.decodeJSON(record["scoreBreakdownJSON"] as? String) ?? []
        let depthProfile: [DepthProfilePoint]? = Self.decodeJSON(record["depthProfileJSON"] as? String)

        // v1.2 (audit4): recordName == 리포트의 안정 id (toCKRecord에서 그렇게 저장).
        //                반드시 복원해야 재업로드 시 같은 레코드 덮어쓰기·삭제·머지 dedup이 동작.
        //                DiveLog.from(record:)와 동일 패턴.
        let id = UUID(uuidString: record.recordID.recordName) ?? UUID()

        return DiveReport(
            id: id,
            diveDate: diveDate,
            diveScore: diveScore,
            summary: summary,
            stressZones: stressZones,
            sacProfiles: sacProfiles,
            riskTimeline: riskTimeline,
            recommendations: recommendations,
            comparison: comparison,
            maxDepth: maxDepth,
            duration: duration,
            avgHR: avgHR,
            maxHR: maxHR,
            scoreBreakdown: scoreBreakdown,
            depthProfile: depthProfile
        )
    }

    /// JSON String → Decodable 타입 변환 헬퍼
    private static func decodeJSON<T: Decodable>(_ jsonString: String?) -> T? {
        guard let str = jsonString, let data = str.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

// MARK: - UserProfile ↔ CKRecord

extension UserProfile {

    /// UserProfile → CKRecord
    func toCKRecord() -> CKRecord {
        // UserProfile은 사용자당 1개 — 고정 ID 사용
        let recordID = CKRecord.ID(recordName: "currentUserProfile")
        let record = CKRecord(recordType: CloudKitRecordType.userProfile, recordID: recordID)

        record["diverName"] = diverName as NSString
        record["certLevel"] = certLevel as NSString
        record["certAgency"] = certAgency as NSString
        record["emergencyContact"] = emergencyContact as NSString
        record["emergencyNumber"] = emergencyNumber as NSString
        record["insuranceProvider"] = insuranceProvider as NSString
        record["insuranceNumber"] = insuranceNumber as NSString
        // v1.2 (2026-06 audit N5, P1): Apple 5.1.3(ii) — 개인 건강정보(혈액형·의료메모)는
        //   iCloud(개인 DB 포함)에 저장하지 않는다. 기기 로컬(UserDefaults)에만 보관 — 기기 간
        //   동기화 안 됨(의도). nil 대입은 신규 레코드 생성 시 changedKeys에 포함돼 과거 버전이
        //   올린 서버 잔존값을 스크럽하고, 기존 레코드 갱신(serverRecordChanged 충돌 경로)은
        //   CloudKitManager.saveUserProfileThrowing이 별도로 nil을 명시 전파한다(profilePhoto와 동일).
        record["bloodType"] = nil
        record["medicalNotes"] = nil
        // v4.1.0 (audit fix F5): last-writer-wins 비교용 타임스탬프 전파.
        record["updatedAt"] = updatedAt as NSDate

        // 프로필 사진 → CKAsset
        if UserProfile.hasProfilePhoto, let photoData = UserProfile.loadProfilePhoto() {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("profile_upload.jpg")
            try? photoData.write(to: tempURL)
            record["profilePhoto"] = CKAsset(fileURL: tempURL)
        } else {
            // v1.2 (2026-06 audit V9): 로컬에 사진 없음 = 서버 자산도 제거(삭제 전파).
            //   주의: 신규 CKRecord에 nil 대입은 allKeys()에 포함되지 않으므로,
            //   기존 서버 레코드 갱신(serverRecordChanged 충돌 경로)에서는
            //   CloudKitManager.saveUserProfileThrowing이 별도로 nil을 명시 전파한다.
            record["profilePhoto"] = nil
        }

        AccountDataOwnership.stamp(record)

        return record
    }

    /// CKRecord → UserProfile
    static func from(record: CKRecord) -> UserProfile? {
        guard AccountDataOwnership.canDecode(record) else { return nil }
        var profile = UserProfile()

        profile.diverName = record["diverName"] as? String ?? ""
        // v2.0.1 (감사 P2): fetch 기본값도 비운다 — 필드가 없는 구버전 레코드를 읽을 때
        //   조작된 자격이 되살아나지 않도록(사용자가 'None'을 고른 경우는 ""가 그대로 왕복한다).
        profile.certLevel = record["certLevel"] as? String ?? ""
        profile.certAgency = record["certAgency"] as? String ?? ""
        profile.emergencyContact = record["emergencyContact"] as? String ?? ""
        profile.emergencyNumber = record["emergencyNumber"] as? String ?? ""
        profile.insuranceProvider = record["insuranceProvider"] as? String ?? ""
        profile.insuranceNumber = record["insuranceNumber"] as? String ?? ""
        // v1.2 (2026-06 audit N5): 건강 필드는 CloudKit에서 읽지 않는다(저장도 안 함).
        //   로컬 값으로 시드 — 더 최신 클라우드 프로필을 채택(save)해도 이 기기에 저장된
        //   혈액형/의료메모가 비워지지 않도록(기기 로컬 데이터 보존).
        let localForHealth = UserProfile.load()
        profile.bloodType = localForHealth.bloodType
        profile.medicalNotes = localForHealth.medicalNotes
        // 2.2 (다이버 카드): 자격증 번호·취득일도 기기 로컬 전용이라 레코드에 없다 — 같은 방식으로 로컬 값을 시드해,
        //   더 최신 클라우드 프로필을 채택(save)해도 이 기기의 카드 정보가 지워지지 않게 한다. toCKRecord는 두 필드를 쓰지 않는다.
        profile.certNumber = localForHealth.certNumber
        profile.certDate = localForHealth.certDate
        // v4.1.0 (audit fix F5): 타임스탬프 복원. 이 필드가 없던 구버전 클라우드 레코드는
        //   .distantPast로 읽어, 방금 수정한 로컬을 부당하게 이기지 않게 한다.
        // v1.2 (2026-06 실사용 점검): updatedAt은 기기 벽시계(Date()) 스탬프 — 시계가 미래로
        //   틀어진 기기(RTC 드리프트·수동 시계 변경)가 한 번 올린 미래 스탬프가 이후 모든 정당한
        //   수정을 LWW에서 영구히 이기는 것을 차단한다. 서버 할당 record.modificationDate
        //   (+5분 스큐 허용)를 상한으로 클램프: 정상 시계에선 updatedAt이 로컬 save 시점이라
        //   서버 기록 시각보다 항상 과거(오프라인 편집 후 지연 업로드 포함)이므로 동작 불변,
        //   미래 스탬프만 실제 업로드 시각으로 끌어내린다. LWW 규칙 자체는 유지.
        var cloudUpdatedAt = (record["updatedAt"] as? Date) ?? .distantPast
        if let serverWriteTime = record.modificationDate {
            let ceiling = serverWriteTime.addingTimeInterval(300)
            if cloudUpdatedAt > ceiling { cloudUpdatedAt = ceiling }
        }
        profile.updatedAt = cloudUpdatedAt

        // v1.2 (2026-06 audit V9): 사진 디스크 직접 쓰기 부작용 제거 — 단순 fetch(미채택)가
        //   로컬 사진을 stale 클라우드 사진으로 덮어쓰며, 방금 삭제한 사진까지 부활시키던 원인.
        //   사진은 임시 필드로만 전달하고, 실제 디스크 반영(저장/삭제)은 last-writer-wins로
        //   클라우드 프로필을 채택하는 경로(iPhoneDiveViewModel.prepareCloudSync)에서만 수행한다.
        if let asset = record["profilePhoto"] as? CKAsset {
            profile.cloudRecordHasPhoto = true
            if let fileURL = asset.fileURL,
               let data = try? Data(contentsOf: fileURL) {
                profile.cloudPhotoData = data
            }
        }

        return profile
    }
}
#endif
