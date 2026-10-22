//
//  LogOxygenExposureTests.swift
//  DiveComputerTests
//
//  v2.2 (lane B) — 로그 상세의 CNS·OTU: 기록값과 계산값의 판정, 저장 형식, CloudKit 비노출, 병합 보존.
//
//  고정하는 것:
//   · 워치 기록(cnsPercent·otu)이 있으면 그 값이 '기록값'이다. 없으면 routeSamples + 탱크 O₂로 같은 모델을 돌려 '계산값'이다.
//     프리다이브·프로파일 없음은 nil.
//   · 계산값의 ppO₂는 워치 알람과 같은 식(주위압 × fO₂, O₂ 21~40 % 클램프) — 워치 소스와 대조한다.
//   · 새 필드는 구 JSON을 그대로 읽는다(decodeIfPresent). **CloudKit 필드가 아니다**(Production 스키마 잠김) — 매핑에 없어야 하고,
//     다른 기기 편집본이 LWW로 이겨도 로컬 워치 기록을 옮겨 싣는다.
//

import XCTest
@testable import DiveComputer

final class LogOxygenExposureTests: XCTestCase {

    private let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl",
                           "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }
    private func source(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private func value(_ key: String, _ locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        for line in strings.split(separator: "\n", omittingEmptySubsequences: false) {
            guard line.hasPrefix("\"\(key)\""), let eq = line.range(of: "= \""),
                  let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        XCTFail("\(locale): \(key) 없음"); return ""
    }

    private func log(o2: Int = 32, samples: [DiveRouteSample]? = nil, mode: DiveMode? = .scuba) -> DiveLog {
        var tank = TankConfig(tankType: o2 == 21 ? .air : .nitrox, volumeLiters: 12, startBar: 200, oxygenPercent: o2)
        tank.startBar = 200
        var l = DiveLog(date: Date(timeIntervalSince1970: 1_900_000_000), maxDepth: 30, avgDepth: 20, duration: 2400,
                        avgSAC: 15, startBar: 200, endBar: 60, tankConfig: tank, diveMode: mode)
        l.routeSamples = samples
        return l
    }

    private func flatProfile(depth: Double, seconds: Int) -> [DiveRouteSample] {
        stride(from: 0, through: seconds, by: 1).map {
            DiveRouteSample(t: $0, heading: 0, depth: depth, dx: 0, dy: 0, activity: 0)
        }
    }

    // MARK: - 판정

    func testRecordedValuesWinAndAreTaggedRecorded() {
        var l = log(samples: flatProfile(depth: 30, seconds: 600))
        l.cnsPercent = 37.5
        l.otu = 44.1
        XCTAssertEqual(LogOxygenExposure.resolve(l), .init(cnsPercent: 37.5, otu: 44.1, source: .recorded))
    }

    func testMissingRecordFallsBackToTheProfileAtTheTankMix() {
        let l = log(o2: 32, samples: flatProfile(depth: 30, seconds: 40 * 60))
        let r = LogOxygenExposure.resolve(l)
        XCTAssertEqual(r?.source, .calculated)
        XCTAssertEqual(r?.cnsPercent ?? 0, 40.0 / 186.0 * 100, accuracy: 1e-6, "EAN32 · 30 m · 40분")
        XCTAssertEqual(r?.otu ?? 0, 57.85666656230803, accuracy: 1e-6)

        let air = LogOxygenExposure.resolve(log(o2: 21, samples: flatProfile(depth: 30, seconds: 40 * 60)))
        XCTAssertEqual(air?.cnsPercent ?? 0, 40.0 / 414.0 * 100, accuracy: 1e-6, "공기 · 30 m · 40분")

        var partial = log(samples: flatProfile(depth: 30, seconds: 60))
        partial.cnsPercent = 12    // otu 없이 온 반쪽 기록은 기록값으로 보지 않는다
        XCTAssertEqual(LogOxygenExposure.resolve(partial)?.source, .calculated)
    }

    func testFreediveAndProfilelessLogsShowNothing() {
        var fd = log(samples: flatProfile(depth: 20, seconds: 60), mode: .freedive)
        fd.cnsPercent = 5; fd.otu = 5
        XCTAssertNil(LogOxygenExposure.resolve(fd), "프리다이브에는 CNS·OTU를 그리지 않는다")
        XCTAssertNil(LogOxygenExposure.resolve(log(samples: nil)))
        XCTAssertNil(LogOxygenExposure.resolve(log(samples: [DiveRouteSample(t: 0, heading: 0, depth: 30, dx: 0, dy: 0, activity: 0)])))
    }

    /// 계산값의 ppO₂는 워치 알람과 같은 식이어야 한다 — 워치 소스(DecoEngine.computePPO2 · DiveCoreEngine.alarmFO2)와 대조한다.
    func testCalculatedPpO2MirrorsTheWatchAlarmFormula() throws {
        XCTAssertEqual(LogOxygenExposure.ppO2(depthMeters: 30, oxygenPercent: 32), 1.28, accuracy: 1e-12)
        XCTAssertEqual(LogOxygenExposure.ppO2(depthMeters: 0, oxygenPercent: 21), 0.21, accuracy: 1e-12)
        XCTAssertEqual(LogOxygenExposure.ppO2(depthMeters: 10, oxygenPercent: 99), 0.80, accuracy: 1e-12, "O₂ 40 % 클램프")
        XCTAssertEqual(LogOxygenExposure.ppO2(depthMeters: 10, oxygenPercent: 5), 0.42, accuracy: 1e-12, "O₂ 21 % 클램프")
        XCTAssertEqual(LogOxygenExposure.ppO2(depthMeters: -1, oxygenPercent: 32), 0.32, accuracy: 1e-12)

        let deco = compact(try source("watch Watch App/DecoEngine.swift"))
        XCTAssertTrue(deco.contains("static func computePPO2(depth: Double, fO2: Double) -> Double { let ambientPressure = 1.0 + depth / 10.0 return ambientPressure * fO2 }"),
                      "워치 ppO₂ 식이 바뀌었다 — 아이폰 계산값(LogOxygenExposure.ppO2)도 함께 바꿀 것")
        let core = compact(try source("watch Watch App/DiveCoreEngine.swift"))
        XCTAssertTrue(core.contains("Double(min(max(tankO2Percent, 21), 40)) / 100.0"),
                      "워치 알람 fO₂ 클램프가 바뀌었다 — 아이폰 계산값도 함께 바꿀 것")
    }

    func testPercentAndOtuFormattingFollowTheLocale() {
        XCTAssertEqual(LogOxygenExposure.percentText(23.4, locale: Locale(identifier: "en_US")), "23%")
        let fr = LogOxygenExposure.percentText(23.4, locale: Locale(identifier: "fr_FR"))
        XCTAssertTrue(fr.hasPrefix("23") && fr.hasSuffix("%") && fr.count > 3, "fr는 숫자와 % 사이에 공백이 있다: \(fr)")
        XCTAssertEqual(LogOxygenExposure.otuText(57.86, locale: Locale(identifier: "en_US")), "57", "워치 계기와 같은 내림")
        XCTAssertEqual(LogOxygenExposure.percentText(79.99, locale: Locale(identifier: "en_US")), "79%",
                       "반올림하면 경고 임계(80 %)에 닿지 않은 값이 '80%'로 찍힌다")
        XCTAssertEqual(LogOxygenExposure.otuText(1234, locale: Locale(identifier: "en_US")), "1,234")
        XCTAssertEqual(LogOxygenExposure.percentText(-5, locale: Locale(identifier: "en_US")), "0%")
        for whole in [29.0, 57.0, 80.0, 100.0] {   // /100 왕복 오차로 내림이 1 %p 깎이지 않는다
            XCTAssertEqual(LogOxygenExposure.percentText(whole, locale: Locale(identifier: "en_US")), "\(Int(whole))%")
        }
    }

    // MARK: - 저장 형식

    func testDiveLogReadsLegacyJSONAndRoundTripsTheNewFields() throws {
        var l = log(samples: nil)
        l.cnsPercent = 21.5
        l.otu = 57.9
        let data = try JSONEncoder().encode(l)
        let back = try JSONDecoder().decode(DiveLog.self, from: data)
        XCTAssertEqual(back.cnsPercent, 21.5)
        XCTAssertEqual(back.otu, 57.9)

        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(dict["cnsPercent"], "워치 페이로드와 같은 키 이름이어야 한다")
        XCTAssertNotNil(dict["otu"])
        dict.removeValue(forKey: "cnsPercent")
        dict.removeValue(forKey: "otu")
        let legacy = try JSONDecoder().decode(DiveLog.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertNil(legacy.cnsPercent, "옛 로그·iCloud 복원본은 nil — 계산값으로 폴백한다")
        XCTAssertNil(legacy.otu)

        let minimal = #"{"date":780000000,"maxDepth":18,"duration":1800,"avgSAC":15,"startBar":200,"endBar":60,"tankConfig":{"volumeLiters":12}}"#
        let old = try JSONDecoder().decode(DiveLog.self, from: Data(minimal.utf8))
        XCTAssertNil(old.cnsPercent)
        XCTAssertNil(old.otu)
    }

    func testTheValuesAreNotCloudKitFieldsAndSurviveALosingLocalCopy() throws {
        let mapping = try source("DiveComputer/Models+CloudKit.swift")
        XCTAssertFalse(mapping.contains("\"cnsPercent\"") || mapping.contains("\"otu\""),
                       "CNS/OTU가 CloudKit 레코드에 쓰인다 — Production 스키마에 없는 필드는 업로드 전체를 거부당한다")

        let ck = compact(try source("DiveComputer/CloudKitManager.swift"))
        // v2.2 (cns 레인) — **의도적으로 바꾼 고정값**: 모델 범위 초과 표시(o2ModelRangeExceeded)도 같은 방식으로 옮겨 싣는다.
        XCTAssertTrue(ck.contains("var winner = cloudLog if winner.cnsPercent == nil { winner.cnsPercent = existing.cnsPercent } if winner.otu == nil { winner.otu = existing.otu } if winner.o2ModelRangeExceeded == nil { winner.o2ModelRangeExceeded = existing.o2ModelRangeExceeded } logMap[cloudLog.id] = winner"),
                      "다른 기기 편집본이 이기면 이 기기의 워치 산소 기록이 사라진다")

        let vm = compact(try source("DiveComputer/iPhoneDiveViewModel.swift"))
        XCTAssertTrue(vm.contains("if let v = log.cnsPercent { merged.cnsPercent = v } if let v = log.otu { merged.otu = v }"),
                      "워치 재전송 병합이 산소 기록을 버리거나 nil로 덮는다")
    }

    // MARK: - 화면

    func testDetailSafetyCardShowsTheRows() throws {
        let detail = compact(try source("DiveComputer/DiveLogDetailView.swift"))
        let card = try XCTUnwrap(detail.range(of: "DetailRow(title: \"log.decompression\".localized,"))
        let rows = try XCTUnwrap(detail.range(of: "LogOxygenExposureRows(log: log)"), "로그 상세에 CNS·OTU 행이 없다")
        XCTAssertLessThan(card.lowerBound, rows.lowerBound, "안전(감압) 카드 안, 감압 행 뒤에 둔다")

        let view = compact(try source("DiveComputer/LogOxygenExposure.swift"))
        XCTAssertTrue(view.contains("calculatedTag: calculated"), "계산값이 기록값과 구분되지 않는다")
        XCTAssertTrue(view.contains(".accessibilityLabel(Text(calculatedTag ?"), "태그와 VoiceOver 라벨이 같은 Bool에서 나와야 한다")
        XCTAssertFalse(view.contains(".system(size:"), "raw 폰트 크기 — 디자인 토큰을 쓸 것")
        XCTAssertEqual(LogOxygenExposure.noteKey(for: .calculated), "log.o2.calculated_note")
        XCTAssertEqual(LogOxygenExposure.noteKey(for: .recorded), "log.o2.recorded_note")
    }

    func testStringsExistInEveryLocaleAndAreTranslated() throws {
        let keys = ["log.o2.cns_end", "log.o2.otu", "log.o2.calculated_tag", "log.o2.calculated_note", "log.o2.recorded_note"]
        let english = try keys.map { try value($0, "en") }
        for loc in locales {
            for (i, key) in keys.enumerated() {
                let v = try value(key, loc)
                XCTAssertFalse(v.isEmpty, "\(loc) \(key)")
                XCTAssertFalse(v.contains("%"), "\(loc) \(key): 형식 문자열이 아닌 키에 %가 있다")
                if loc != "en" { XCTAssertNotEqual(v, english[i], "\(loc) \(key): 영어 그대로다") }
            }
        }
    }
}
