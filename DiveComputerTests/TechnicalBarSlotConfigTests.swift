//
//  TechnicalBarSlotConfigTests.swift
//  DiveComputerTests
//
//  2.2 (lane D) — 아이폰 쪽: 테크니컬 하단 바 3칸 선택의 저장 모양 · 설정 화면 · 문자열.
//
//   · 키가 없는 2.1 저장본(아이폰 UserDefaults `appSettings`)은 종전 바, 모르는 값은 비움, 절대 throw하지 않는다 —
//     WatchDisplayConfig는 AppSettings에 중첩돼 있어 여기서 실패하면 GF·ppO₂·단위까지 기본값이 된다.
//   · 칸을 고를 때 이미 다른 칸에 있는 값이면 맞바꾼다(한 칸이 조용히 비지 않는다).
//   · 경과시간은 정확히 한 번 — 뺄 수 없고 자리만 옮긴다(레인 D 리뷰 차단 사유: 테크니컬 다이브 페이지에서 바텀타임을
//     그리는 곳이 이 바뿐이다). 설정 화면에서 그 칸은 피커가 아니라 잠긴 줄이다.
//   · 설정 화면: 테크니컬일 때만 '하단 바' 섹션이 보이고, 저장·워치 동기화 헬퍼를 거친다.
//   · 새 문자열 12개가 14개 로케일 전부에 있다(사실과 다르던 no_time_note는 없다). CloudKit 필드는 추가하지 않는다.
//

import XCTest
@testable import DiveComputer

final class TechnicalBarSlotConfigTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }

    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - 저장 모양

    /// 2.1(151)이 저장한 appSettings 모양 — watchDisplayConfig에 technicalBarSlots 키가 없다.
    func testLegacySettingsWithoutTheKeyDecodeToTheShippedBar() throws {
        // depthUnit은 rawValue로 저장된다(피트 = "피트") — 저장본 모양 그대로 만든다.
        let json = #"{"ppO2Dive":1.3,"depthUnit":""# + DepthUnit.feet.rawValue
            + #"","watchDisplayConfig":{"version":2,"bottomCardFields":["diveTime","avgDepth","waterTemp"],"maxRingField":"maxDepth","useLegacyDiveLayout":false,"theme":"tech"}}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.watchDisplayConfig.technicalBarSlots, [.waterTemp, .diveTime, .gasMix])
        XCTAssertEqual(s.watchDisplayConfig.theme, .tech)
        XCTAssertEqual(s.ppO2Dive, 1.3)
        XCTAssertEqual(s.depthUnit, .feet, "새 키 때문에 다른 설정이 기본값으로 돌아갔다")

        let bare = try JSONDecoder().decode(WatchDisplayConfig.self, from: Data(#"{"useLegacyDiveLayout":true}"#.utf8))
        XCTAssertEqual(bare.technicalBarSlots, TechnicalBarSlot.defaultSlots)
        XCTAssertTrue(bare.useLegacyDiveLayout)
    }

    /// 더 새 워치/아이폰이 보낸 모르는 선택지, 잘못된 타입 — 그 칸만 비우고 나머지 설정은 살린다.
    func testUnknownOrMalformedSlotsNeverThrow() throws {
        let unknown = #"{"ppO2Dive":1.35,"watchDisplayConfig":{"technicalBarSlots":["futureThing","diveTime","maxDepth"],"useLegacyDiveLayout":false}}"#
        let a = try JSONDecoder().decode(AppSettings.self, from: Data(unknown.utf8))
        XCTAssertEqual(a.watchDisplayConfig.technicalBarSlots, [.none, .diveTime, .maxDepth])
        XCTAssertEqual(a.ppO2Dive, 1.35)

        let wrong = #"{"ppO2Dive":1.2,"watchDisplayConfig":{"technicalBarSlots":{"a":1}}}"#
        let b = try JSONDecoder().decode(AppSettings.self, from: Data(wrong.utf8))
        XCTAssertEqual(b.watchDisplayConfig.technicalBarSlots, TechnicalBarSlot.defaultSlots)
        XCTAssertEqual(b.ppO2Dive, 1.2)
    }

    /// 2.2 (오너 결정 2026-09-27 §2 — 마이그레이션): 2.2 TestFlight(154) 아이폰이 저장한 appSettings에 남은 "gtr" 칸 —
    ///   그 자리의 기본값으로 읽고(이미 다른 칸에 있으면 비움), 절대 throw하지 않으며 다른 설정을 지킨다.
    func testALegacyGTRSlotInTheSavedSettingsDecodesToThatPositionsDefault() throws {
        let json = #"{"ppO2Dive":1.35,"depthUnit":""# + DepthUnit.feet.rawValue
            + #"","watchDisplayConfig":{"technicalBarSlots":["maxDepth","diveTime","gtr"],"useLegacyDiveLayout":false}}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.watchDisplayConfig.technicalBarSlots, [.maxDepth, .diveTime, .gasMix], "오른쪽 옛 GTR은 가스로")
        XCTAssertEqual(s.ppO2Dive, 1.35)
        XCTAssertEqual(s.depthUnit, .feet, "옛 GTR 칸 하나 때문에 다른 설정이 기본값으로 돌아갔다")
        XCTAssertEqual(TechnicalBarSlot.decodeTolerant(["gtr", "waterTemp", "diveTime"]), [.none, .waterTemp, .diveTime],
                       "사용자가 옮겨 둔 수온을 건드렸다")
        XCTAssertEqual(TechnicalBarSlot.decodeTolerant(["gtr", "diveTime", "gasMix"]), TechnicalBarSlot.defaultSlots)
    }

    /// 인코딩은 rawValue 문자열 배열 — 워치의 같은 이름 키가 그대로 읽는다(WatchConnectivity 설정 페이로드).
    func testRoundTripAndWireShape() throws {
        var c = WatchDisplayConfig.default
        c.technicalBarSlots = [.heading, .heartRate, .diveTime]
        let data = try JSONEncoder().encode(c)
        let raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(raw["technicalBarSlots"] as? [String], ["heading", "heartRate", "diveTime"])
        XCTAssertEqual(try JSONDecoder().decode(WatchDisplayConfig.self, from: data), c)
        // 기존 교정(그릴 수 없는 클래식 필드 교체)과 섞여도 서로 건드리지 않는다.
        c.bottomCardFields = [.safetyStop, .avgDepth, .gf]
        let migrated = try JSONDecoder().decode(WatchDisplayConfig.self, from: try JSONEncoder().encode(c))
        XCTAssertEqual(migrated.technicalBarSlots, [.heading, .heartRate, .diveTime])
        XCTAssertEqual(migrated.bottomCardFields, [.diveTime, .avgDepth, .gf])
    }

    func testValidatedNormalizesTheBar() {
        var c = WatchDisplayConfig.default
        c.technicalBarSlots = [.maxDepth, .maxDepth, .maxDepth, .heading]
        XCTAssertEqual(c.validated().technicalBarSlots, [.maxDepth, .diveTime, .none], "중복을 비우고 빠진 경과시간을 가운데에")
        c.technicalBarSlots = [.heading, .heartRate, .avgDepth]
        XCTAssertEqual(c.validated().technicalBarSlots, [.heading, .diveTime, .avgDepth], "경과시간 없는 구성은 저장될 수 없다")
        c.technicalBarSlots = []
        XCTAssertEqual(c.validated().technicalBarSlots, TechnicalBarSlot.defaultSlots)
    }

    /// 로컬 설정과 워치 페이로드로만 오간다 — CloudKit 매핑에는 없다(프로덕션 스키마는 잠겨 있다).
    func testTheBarIsNotACloudKitField() throws {
        XCTAssertFalse(try source("DiveComputer/Models+CloudKit.swift").contains("technicalBarSlots"))
        XCTAssertFalse(try source("DiveComputer/CloudKitManager.swift").contains("technicalBarSlots"))
    }

    // MARK: - 칸 교체

    func testChoosingAValueAlreadyInAnotherSlotSwapsThem() {
        let start: [TechnicalBarSlot] = [.waterTemp, .diveTime, .gasMix]
        XCTAssertEqual(TechnicalBarSlot.assigning(.gasMix, at: 0, in: start), [.gasMix, .diveTime, .waterTemp],
                       "이미 있는 값을 고르면 두 칸이 자리를 바꾼다")
        XCTAssertEqual(TechnicalBarSlot.assigning(.heading, at: 0, in: start), [.heading, .diveTime, .gasMix])
        XCTAssertEqual(TechnicalBarSlot.assigning(.none, at: 2, in: start), [.waterTemp, .diveTime, .none])
        XCTAssertEqual(TechnicalBarSlot.assigning(.none, at: 0, in: [.none, .diveTime, .heading]), [.none, .diveTime, .heading], "비움은 여러 칸 가능")
        XCTAssertEqual(TechnicalBarSlot.assigning(.heading, at: 0, in: [.none, .diveTime, .heading]), [.heading, .diveTime, .none])
        XCTAssertEqual(TechnicalBarSlot.assigning(.maxDepth, at: 5, in: start), start, "범위 밖 칸은 무시")
    }

    /// 경과시간은 옮길 수만 있다: 다른 칸에서 고르면 맞바꾸고, 경과시간 칸을 다른 값·비움으로 바꾸는 요청은 무시한다.
    func testDiveTimeCanBeMovedButNeverRemoved() {
        let start: [TechnicalBarSlot] = [.waterTemp, .diveTime, .gasMix]
        XCTAssertEqual(TechnicalBarSlot.assigning(.diveTime, at: 0, in: start), [.diveTime, .waterTemp, .gasMix], "왼쪽으로 옮긴다")
        XCTAssertEqual(TechnicalBarSlot.assigning(.diveTime, at: 2, in: start), [.waterTemp, .gasMix, .diveTime], "오른쪽으로 옮긴다")
        XCTAssertEqual(TechnicalBarSlot.assigning(.heading, at: 1, in: start), start, "경과시간 칸에 바에 없는 값을 넣어 경과시간을 지웠다")
        XCTAssertEqual(TechnicalBarSlot.assigning(.none, at: 1, in: start), start, "경과시간 칸을 비웠다")
        XCTAssertEqual(TechnicalBarSlot.assigning(.gasMix, at: 1, in: start), [.waterTemp, .gasMix, .diveTime],
                       "경과시간 칸에 이미 있는 값을 고르면 맞바꿔 경과시간이 그 칸으로 간다")
        // 가운데가 아닌 경과시간 칸: 거부가 없으면 normalized가 경과시간을 빈칸으로 조용히 옮겨 '거부'가 아닌 '이동'이 된다.
        XCTAssertEqual(TechnicalBarSlot.assigning(.maxDepth, at: 0, in: [.diveTime, .heading, .none]), [.diveTime, .heading, .none],
                       "경과시간 칸을 바꾸려는 요청이 무시되지 않고 경과시간을 다른 칸으로 밀었다")
        XCTAssertEqual(TechnicalBarSlot.assigning(.heartRate, at: 2, in: [.heading, .maxDepth, .diveTime]), [.heading, .maxDepth, .diveTime],
                       "경과시간 칸을 바꾸려는 요청이 사용자가 고른 다른 값을 지웠다")

        // 전수: 저장될 수 있는 모든 구성 × 모든 선택 × 모든 칸 — 결과는 항상 정규화된 3칸이고 경과시간은 정확히 한 번.
        //   선택한 값이 그 칸에 들어가지 않은 경우는 '경과시간 칸을 지우려는 요청'뿐이고, 그때는 아무것도 바뀌지 않는다.
        let all = TechnicalBarSlot.allCases
        var starts: [[TechnicalBarSlot]] = []
        for x in all { for y in all { for z in all where TechnicalBarSlot.normalized([x, y, z]) == [x, y, z] { starts.append([x, y, z]) } } }
        XCTAssertEqual(starts.count, 129, "저장될 수 있는 구성 수가 바뀌었다")
        for from in starts {
            for slot in all {
                for i in 0..<3 {
                    let r = TechnicalBarSlot.assigning(slot, at: i, in: from)
                    XCTAssertEqual(r.count, 3)
                    XCTAssertEqual(TechnicalBarSlot.normalized(r), r, "\(from) + \(slot)@\(i)")
                    XCTAssertEqual(r.filter { $0 == .diveTime }.count, 1, "\(from) + \(slot)@\(i) → \(r): 경과시간이 사라지거나 둘이 됐다")
                    if r[i] != slot {
                        XCTAssertEqual(from[i], .diveTime, "\(from) + \(slot)@\(i) → \(r): 고른 값이 조용히 무시됐다")
                        XCTAssertEqual(r, from, "\(from) + \(slot)@\(i): 거부된 요청이 다른 칸을 바꿨다")
                    }
                    // 사용자가 고른 값(비움 제외)은 선택 뒤에도 바 어딘가에 남는다 — 맞바꿈이지 삭제가 아니다.
                    for kept in from where kept != .none && kept != from[i] {
                        XCTAssertTrue(r.contains(kept), "\(from) + \(slot)@\(i) → \(r): \(kept)가 사라졌다")
                    }
                }
            }
        }
    }

    // MARK: - 설정 화면

    func testTheBottomBarSectionShowsForTheTechnicalLayoutOnly() throws {
        let src = compact(try source("DiveComputer/WatchDisplayConfigView.swift"))
        XCTAssertTrue(src.contains("if vm.settings.watchDisplayConfig.useLegacyDiveLayout { themePresetSection accentColorSection individualColorsSection scubaSettingsSection } else { technicalBarSection }"),
                      "하단 바 섹션이 테크니컬 레이아웃에서만 보이지 않는다(또는 클래식 섹션 배치가 바뀌었다)")
        let section = try slice(src, from: "private var technicalBarSection: some View {", to: "private func technicalBarPicker(")
        XCTAssertTrue(section.contains("TechnicalBarSlot.normalized(vm.settings.watchDisplayConfig.technicalBarSlots)"))
        XCTAssertTrue(section.contains("\"display.bar.fixed_note\".localized"), "안전 격자가 고정이라는 고지가 없다")
        // 2.2 (오너 결정 §2 — 의도한 변경): GTR은 바 선택지에서 빠졌다 — 그 추정 고지도 이 섹션에서 빠졌다.
        XCTAssertFalse(section.contains("slots.contains(.gtr)") || section.contains("display.bar.gtr_note"),
                       "바에 없는 GTR의 고지가 남아 있다")
        // HDG를 고르면 무엇을 보여 주고 언제 '--'가 되는지 같은 화면에서 말한다.
        XCTAssertTrue(section.contains("if slots.contains(.heading) { technicalBarNote(icon: \"location.north.line\", text: \"display.bar.heading_note\".localized) }"),
                      "HDG를 고를 때 방위 고지가 뜨지 않는다")
        XCTAssertFalse(section.contains("slots.contains(.diveTime)"), "경과시간이 빠질 수 있다는 전제의 분기가 돌아왔다")
        XCTAssertTrue(section.contains("technicalBarNote(icon: \"stopwatch\", text: \"display.bar.time_note\".localized)"),
                      "경과시간이 항상 남고 어떻게 옮기는지 알려 주는 고지가 없다")
        XCTAssertTrue(section.contains("\"display.bar.applies_after_dive\".localized"))
        XCTAssertTrue(section.contains("ForEach(0..<TechnicalBarSlot.slotCount, id: \\.self)"))

        let picker = try slice(src, from: "private func technicalBarPicker(", to: "private func technicalBarNote(")
        // 경과시간 칸은 피커가 아니라 잠긴 줄 — 거기서는 경과시간을 없앨 방법이 아예 없다.
        let value = try slice(src, from: "private func technicalBarRowValue(", to: "private func technicalBarNote(")
        let lockedStart = try XCTUnwrap(value.range(of: "if current == TechnicalBarSlot.requiredSlot {"), "경과시간 칸이 잠긴 줄로 그려지지 않는다")
        let pickerStart = try XCTUnwrap(value.range(of: "} else { Menu { Picker(title, selection: technicalBarBinding(index: index, current: current))"),
                                        "경과시간 아닌 칸의 피커가 없다")
        let locked = String(value[lockedStart.upperBound..<pickerStart.lowerBound])
        XCTAssertTrue(locked.contains("Image(systemName: \"lock.fill\")") && locked.contains("Text(current.localizedName)"))
        XCTAssertFalse(locked.contains("Picker("), "경과시간 칸에서 값을 고를 수 있다 — 경과시간을 뺄 수 있게 된다")
        XCTAssertTrue(picker.contains("dynamicTypeSize.isAccessibilitySize"), "큰 글자에서 제목·값을 쌓지 않는다 — 긴 선택지 이름이 잘린다")
        // 메뉴 라벨은 직접 그려 이름 전체를 줄바꿈으로 보인다 — 기본 메뉴 피커 라벨은 긴 이름을 잘라 GTR의 "(est.)"를 잃었다.
        let menuLabel = try slice(value, from: "} label: {", to: ".accessibilityLabel(Text(title))")
        XCTAssertTrue(menuLabel.contains("Text(current.localizedName)") && menuLabel.contains(".fixedSize(horizontal: false, vertical: true)"),
                      "메뉴 라벨이 선택지 이름을 줄바꿈 없이 그린다 — 긴 이름(GTR·de·ru)이 잘린다")
        XCTAssertFalse(menuLabel.contains("lineLimit(1)"))
        let binding = try slice(src, from: "private func technicalBarBinding(index: Int, current: TechnicalBarSlot) -> Binding<TechnicalBarSlot> {",
                                to: "private func technicalBarNote(")
        XCTAssertTrue(binding.contains("TechnicalBarSlot.assigning( newSlot, at: index, in: vm.settings.watchDisplayConfig.technicalBarSlots)"))
        XCTAssertTrue(binding.contains("persistDisplayConfig()"), "선택이 저장·워치 동기화를 거치지 않는다")
        XCTAssertTrue(picker.contains("ForEach(TechnicalBarSlot.allCases) { slot in Text(slot.localizedName).tag(slot) }"))
        // 토큰만 쓴다(리디자인이 토큰 교체로 따라올 수 있게).
        XCTAssertFalse(section.contains("Color(red:") || picker.contains("Color(red:"), "하드코딩 색")
        XCTAssertFalse(section.contains(".font(.system(") || picker.contains(".font(.system("), "하드코딩 글꼴")
    }

    // MARK: - 문자열

    private static let newKeys = [
        "display.bar.section", "display.bar.desc", "display.bar.fixed_note",
        "display.bar.slot_left", "display.bar.slot_center", "display.bar.slot_right",
        "display.bar.option.gas_mix", "display.bar.option.heading", "display.bar.option.none",
        "display.bar.heading_note", "display.bar.time_note", "display.bar.applies_after_dive",
    ]

    private func value(_ strings: String, _ key: String) -> String? {
        for line in strings.split(separator: "\n") where line.hasPrefix("\"\(key)\" = \"") {
            guard let eq = line.range(of: "= \""), let end = line.range(of: "\";", options: .backwards) else { continue }
            return String(line[eq.upperBound..<end.lowerBound])
        }
        return nil
    }

    func testEveryNewStringExistsInEveryLocaleAndOptionNamesResolve() throws {
        let englishStrings = try source("DiveComputer/en.lproj/Localizable.strings")
        var english: [String: String] = [:]
        for key in Self.newKeys { english[key] = value(englishStrings, key) }
        for loc in Self.locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            XCTAssertTrue(strings.contains("/* 2.2 lane D */"), "\(loc): lane D 머리 주석이 없다")
            for key in Self.newKeys {
                let v = try XCTUnwrap(value(strings, key), "\(loc): \(key) 없음 — 키 이름이 화면에 찍힌다")
                XCTAssertFalse(v.isEmpty, "\(loc): \(key) 값이 비었다")
                // 번역하지 않고 영어를 복사한 흔적(짧은 낱말 제외 — 'Links'(de/nl)처럼 우연히 같을 수 있다).
                if loc != "en", v.count > 12 {
                    XCTAssertNotEqual(v, english[key], "\(loc): \(key)가 영어 그대로다")
                }
            }
            // 레인 D 첫 버전의 no_time_note는 사실과 달랐다('정보 페이지에서 볼 수 있다' — 페이지 3에 TIME 행이 없다).
            XCTAssertNil(value(strings, "display.bar.no_time_note"), "\(loc): 사실과 다른 no_time_note가 남아 있다")
            // 고정 격자 고지는 '항상 화면에 남는다'가 아니라 '숨기거나 옮길 수 없다'다(정지 카드가 격자를 대신하는 순간이 있다).
            // 선택지 이름 — 기존 필드 이름 키도 모든 로케일에 있어야 피커가 키를 찍지 않는다.
            for slot in TechnicalBarSlot.allCases {
                XCTAssertNotNil(value(strings, slot.localizationKey), "\(loc): \(slot) 선택지 이름(\(slot.localizationKey)) 없음")
            }
            // 깊이·온도·속도 리터럴을 박지 않는다(단위 계약).
            for key in Self.newKeys {
                let v = value(strings, key) ?? ""
                XCTAssertNil(v.range(of: #"\d+\s?(m|ft|°C|°F|m/min)\b"#, options: .regularExpression), "\(loc): \(key)에 단위 리터럴")
            }
        }
        XCTAssertFalse(try source("DiveComputer/WatchDisplayConfigView.swift").contains("no_time_note"))
        XCTAssertEqual(english["display.bar.fixed_note"], "Depth, NDL, TTS, STOP AT, ascent rate and alarms can't be hidden or moved.")
        XCTAssertFalse(english["display.bar.time_note"]?.contains("info page") ?? true, "경과시간이 정보 페이지에 있다는 주장이 돌아왔다")
        // 2.2 (오너 결정 §2 — 의도한 변경): GTR 선택지·고지는 사라졌다(바에 GTR이 없다). HDG 이름은 워치 표식 코드를 싣고,
        //   고지는 무효 방위의 '--'를 말한다 — 모든 언어에서.
        XCTAssertEqual(english["display.bar.option.heading"], "Heading (HDG)")
        for loc in Self.locales {
            let strings = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            XCTAssertNil(value(strings, "display.bar.option.gtr"), "\(loc): 바에 없는 GTR 선택지 이름이 남았다")
            XCTAssertNil(value(strings, "display.bar.gtr_note"), "\(loc): 바에 없는 GTR 고지가 남았다")
            XCTAssertTrue(value(strings, "display.bar.option.heading")?.contains("HDG") ?? false, "\(loc): HDG 선택지 이름에 워치 표식 코드가 없다")
            XCTAssertTrue(value(strings, "display.bar.heading_note")?.contains("--") ?? false, "\(loc): HDG 고지가 무효 방위의 '--'를 말하지 않는다")
            XCTAssertTrue(strings.contains("/* 2.2 wave1 watchui"), "\(loc): wave1 watchui 머리 주석이 없다")
        }
    }

    func testWatchVoiceOverStringsExistInEveryLocale() throws {
        for loc in Self.locales {
            let strings = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            for key in ["a11y.bar.gas_mix", "a11y.bar.avg_depth", "a11y.bar.gtr_unavailable",
                        "a11y.water_temp", "a11y.dive_time", "a11y.max_depth", "a11y.heart_rate"] {
                XCTAssertNotNil(value(strings, key), "워치 \(loc): \(key) 없음")
            }
            // GTR 분 수 낭독은 복수형 .stringsdict에만 있다(워치 TechnicalBarSlotTests가 로케일별로 렌더해 확인).
            let plurals = try source("watch Watch App/\(loc).lproj/Localizable.stringsdict")
            XCTAssertTrue(plurals.contains("<key>a11y.bar.gtr_minutes</key>"), "워치 \(loc): a11y.bar.gtr_minutes 복수형 없음")
        }
    }
}
