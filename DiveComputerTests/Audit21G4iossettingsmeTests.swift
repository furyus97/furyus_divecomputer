//
//  Audit21G4iossettingsmeTests.swift
//  DiveComputerTests
//
//  v2.1 (2026-09-22, 전체 점검) — G4: 아이폰 설정·Me 화면 묶음.
//
//   63  'PPO₂ 감압' 설명이 '감압 정지 중 한계 · 감압이 빨라진다'라고 했다 — 실제로는 모든 단계의 치명 경보 한계다.
//       (같은 시트의 'PPO₂ 다이빙' 설명도 'NDL이 늘어난다'고 했다 — 실제로는 경고 한계 + MOD.)
//   64  클래식 카드·MAX 링에 '조직 포화도'/'안전 정지'를 고를 수 있었지만 워치는 항상 "--"를 그린다.
//   66  안전 칩(가스·PPO₂·수질·모드·종목·GF·워치 레이아웃/테마/색)의 선택이 색으로만 전달됐다(VoiceOver).
//   67  GF 프리셋 설명이 2줄 말줄임으로 잘렸다.
//   68  응급 전화 행 제목(끝의 지역 코드)이 한 줄 말줄임으로 잘렸다.
//   69  Me 배지가 자격 등급을 영문 저장값으로 찍고, Pro 배지 옆에서 잘랐다.
//   70  클래식 테마 이름이 84pt 고정 폭 한 줄에서 9개 로케일 잘렸다.
//   71  하드코딩 영어: 액센트 색 이름 · 'Apple Account' · 피드백 화면의 구독 상태.
//   72  개발자 모드의 유일한 '끄기' 행이 한국어 하드코딩이었다(되돌릴 수 있어야 한다는 규약).
//   73  응급번호 입력칸 자리표시자가 앱 언어의 번호(en '911')였다.
//   74  고급 설정 행의 ⓘ 버튼 두 개가 스타일 없이 List 행에 있어 행 어디를 탭해도 함께 발화했다.
//   75  프로필 사진을 지워도 Me 탭이 옛 사진을 계속 그렸다.
//   76  메일 앱이 없으면 mailto:로 넘어가며 화면이 나열한 첨부를 조용히 버렸다.
//   80  무료 프로모 사용자에게 Me 탭이 '활성 · 구독 관리'라고 말했다.
//   111 프로필 아바타 버튼에 이름이 없었다.
//
//  글자 폭은 런타임 UIFont로 잰다(em 근사 모델 금지 — CLAUDE.md).
//

import XCTest
import UIKit
@testable import DiveComputer

final class Audit21G4iossettingsmeTests: XCTestCase {

    // MARK: - 헬퍼 (#filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다)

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

    /// 원본에서 `from`부터 그 뒤 처음 나오는 `to`까지 자른다(주석 앵커를 쓰려면 compact 전에 자른다).
    private func slice(_ s: String, from: String, to: String) throws -> String {
        let start = try XCTUnwrap(s.range(of: from), "앵커 없음: \(from)")
        let end = try XCTUnwrap(s.range(of: to, range: start.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[start.lowerBound..<end.lowerBound])
    }

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func value(_ key: String, locale: String) throws -> String {
        let strings = try source("DiveComputer/\(locale).lproj/Localizable.strings")
        let prefix = "\"\(key)\" = \""
        let lines = strings.split(separator: "\n").filter { $0.hasPrefix(prefix) }
        XCTAssertEqual(lines.count, 1, "\(locale): \(key)가 \(lines.count)번 있다")
        let line = try XCTUnwrap(lines.first, "\(locale): \(key) 없음")
        return String(line.dropFirst(prefix.count).dropLast(2))
    }

    private func width(_ s: String, _ font: UIFont) -> CGFloat {
        (s as NSString).size(withAttributes: [.font: font]).width
    }

    /// 단어 경계 기준 탐욕적 줄바꿈의 줄 수.
    private func lineCount(_ text: String, width limit: CGFloat, font: UIFont) -> Int {
        var lines = 0
        var current = ""
        for word in text.split(separator: " ").map(String.init) {
            let candidate = current.isEmpty ? word : current + " " + word
            if width(candidate, font) <= limit { current = candidate } else { lines += 1; current = word }
        }
        return lines + (current.isEmpty ? 0 : 1)
    }

    // MARK: - 63 · PPO₂ 설명

    func testF63_decoInfoDescribesTheCriticalAlarmAtEveryPhaseInEveryLocale() throws {
        // 옛 문구의 '감압을 빠르게 한다' 주장 — 어떤 설정도 DecoEngine에 닿지 않는다.
        let oldDecoClaim: [String: String] = [
            "de": "beschleunigen die Entsättigung", "en": "accelerate off-gassing", "es": "aceleran la eliminación",
            "fr": "accélèrent le dégazage", "it": "accelerano l'eliminazione", "ja": "脱ガスが速まります",
            "ko": "감압이 빨라지지만", "nl": "versnellen het ontgassen", "pl": "przyspieszają odsycanie",
            "pt-BR": "aceleram a eliminação", "ru": "ускоряют рассыщение", "tr": "gaz atımını hızlandırır",
            "zh-Hans": "加速排氮", "zh-Hant": "加速排氮",
        ]
        for loc in Self.locales {
            let deco = try value("ppo2.deco_info", locale: loc)
            let diveLabel = try value("conservative.ppo2_dive", locale: loc)
            XCTAssertFalse(deco.contains(try XCTUnwrap(oldDecoClaim[loc])), "\(loc): '감압이 빨라진다'는 옛 주장이 남아 있다 — \(deco)")
            // 경고 단계와의 관계를 화면의 실제 설정 이름으로 말해야 한다(같게 두면 사전 경고가 사라진다).
            XCTAssertTrue(deco.contains(diveLabel), "\(loc): 설명이 이전 경고 단계(\(diveLabel))를 언급하지 않는다 — \(deco)")
            XCTAssertTrue(deco.contains("NDL"), "\(loc): NDL·감압 일정이 바뀌지 않는다는 문장이 없다 — \(deco)")
            XCTAssertFalse(deco.contains("%"), "\(loc): 형식 지정자가 섞였다")
        }
        let en = try value("ppo2.deco_info", locale: "en")
        XCTAssertTrue(en.contains("critical"), en)
        XCTAssertTrue(en.contains("every phase of the dive"), en)
        XCTAssertTrue(en.contains("not only during decompression stops"), en)
        XCTAssertTrue(try value("ppo2.deco_info", locale: "ko").contains("치명"))
    }

    func testF63_workingInfoNoLongerClaimsItExtendsTheNDL() throws {
        let oldWorkingClaim: [String: String] = [
            "de": "verlängern die Nullzeitgrenzen", "en": "extend no-decompression limits", "es": "amplían los límites",
            "fr": "prolongent les limites", "it": "estendono i limiti", "ja": "無減圧潜水時間が延びます",
            "ko": "무감압 한계가 늘어나지만", "nl": "verlengen de nuldecompressielimieten", "pl": "wydłużają limity",
            "pt-BR": "estendem os limites", "ru": "увеличивают бездекомпрессионные пределы", "tr": "limitleri uzatır",
            "zh-Hans": "会延长免减压极限", "zh-Hant": "會延長免減壓極限",
        ]
        for loc in Self.locales {
            let working = try value("ppo2.working_info", locale: loc)
            XCTAssertFalse(working.contains(try XCTUnwrap(oldWorkingClaim[loc])), "\(loc): 'NDL이 늘어난다'는 옛 주장 — \(working)")
            // ppO2Dive의 실제 소비처: 경고 한계 + MOD(SettingsView.calculateMOD · 워치 GasSelectionView).
            XCTAssertTrue(working.contains("MOD"), "\(loc): MOD를 정한다는 설명이 없다 — \(working)")
            XCTAssertTrue(working.contains("NDL"), "\(loc): NDL이 바뀌지 않는다는 설명이 없다 — \(working)")
        }
        // 전제: MOD는 정말 ppO2Dive로 계산된다(문구가 사실이어야 한다).
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(settings.contains("GasPhysics.maxOperatingDepth(fO2: fo2, ppO2Max: vm.settings.ppO2Dive)"))
    }

    /// 전제: 워치에서 ppO2Deco의 유일한 소비처는 모든 단계에 적용되는 CRITICAL 규칙이다. 이게 바뀌면 문구도 바꿔야 한다.
    func testF63_premiseTheWatchUsesPpO2DecoOnlyAsTheCriticalLimit() throws {
        let alarm = compact(try source("watch Watch App/AlarmEngine.swift"))
        // v2.2 (cns 레인, 오너 결정 2026-09-27 §3) — **의도적으로 바꾼 고정값**: 임계는 여전히 ppO2Deco 하나지만 CNS 모델 상한 1.6 bar를
        //   넘지 않게 고정한다(ppO2CriticalLimit). 설정 화면이 고를 수 있는 값은 1.50·1.60뿐이라 둘 다 그대로 임계가 되고,
        //   ppo2.deco_info('이 값에 닿으면 치명 알람')는 계속 참이다 — 1.6을 넘는 값은 손상·미래 빌드 페이로드에서만 온다.
        XCTAssertTrue(alarm.contains("level: .critical, triggerCondition: { input in input.currentPPO2 >= AlarmEngine.ppO2CriticalLimit(setting: input.ppO2DecoLimit) }"),
                      "워치의 ppO2Deco 치명 규칙이 바뀌었다 — ppo2.deco_info 14개 로케일을 다시 쓸 것")
        XCTAssertTrue(alarm.contains("guard setting.isFinite, setting > 0, setting < ceiling else { return ceiling } return setting"),
                      "고를 수 있는 설정(1.50·1.60)이 그대로 임계가 되지 않는다 — ppo2.deco_info가 거짓이 된다")
        let deco = try source("watch Watch App/DecoEngine.swift")
        XCTAssertFalse(deco.contains("ppO2Deco"), "DecoEngine이 ppO2Deco를 읽기 시작했다 — '감압에 영향 없음' 문구가 거짓이 된다")
    }

    // MARK: - 64 · 워치가 그리지 못하는 카드 필드

    func testF64_pickersOfferOnlyFieldsTheWatchCanDraw() {
        let available = DiveDataField.bottomCardAvailable
        XCTAssertFalse(available.contains(.tissueLoad), "워치가 항상 '--'로 그리는 조직 포화도를 아직 고를 수 있다")
        XCTAssertFalse(available.contains(.safetyStop), "워치가 항상 '--'로 그리는 안전 정지를 아직 고를 수 있다")
        XCTAssertEqual(Set(available), [.maxDepth, .avgDepth, .diveTime, .waterTemp, .heartRate, .gf],
                       "그릴 수 있는 필드까지 빠졌거나 고정 영역 필드가 섞였다")
        // Codable 호환: 케이스 자체는 남아 있어야 옛 설정·워치 페이로드가 디코딩된다.
        XCTAssertEqual(DiveDataField(rawValue: "safetyStop"), .safetyStop)
        XCTAssertEqual(DiveDataField(rawValue: "tissueLoad"), .tissueLoad)
    }

    func testF64_replacementKeepsEverySlotInPlace() {
        var c = WatchDisplayConfig.default
        c.bottomCardFields = [.diveTime, .safetyStop, .waterTemp]
        c.maxRingField = .tissueLoad
        let r = c.replacingUnrenderedFields()
        XCTAssertEqual(r.bottomCardFields, [.diveTime, .avgDepth, .waterTemp], "슬롯이 밀리거나 이미 있는 필드가 중복됐다")
        XCTAssertEqual(r.maxRingField, .maxDepth)

        c.bottomCardFields = [.tissueLoad, .safetyStop, .gf]
        c.maxRingField = .heartRate
        let r2 = c.replacingUnrenderedFields()
        XCTAssertEqual(r2.bottomCardFields, [.diveTime, .avgDepth, .gf])
        XCTAssertEqual(r2.maxRingField, .heartRate, "그릴 수 있는 링 필드는 건드리지 않는다")

        // 이미 올바른 구성은 그대로다.
        var ok = WatchDisplayConfig.default
        ok.bottomCardFields = [.heartRate, .maxDepth, .gf]
        ok.maxRingField = .waterTemp
        XCTAssertEqual(ok.replacingUnrenderedFields(), ok)

        // validated()도 filter 전에 제자리 교체한다(뒤 슬롯이 앞으로 밀리지 않는다).
        XCTAssertEqual(c.validated().bottomCardFields, [.diveTime, .avgDepth, .gf])
    }

    /// 예전 빌드가 저장한 JSON(아이폰 UserDefaults·워치 페이로드와 같은 모양)을 읽는 즉시 교정한다.
    func testF64_legacyStoredSelectionIsMigratedOnDecode() throws {
        let json = #"{"version":2,"bottomCardFields":["safetyStop","avgDepth","tissueLoad"],"maxRingField":"safetyStop","useLegacyDiveLayout":true}"#
        let decoded = try JSONDecoder().decode(WatchDisplayConfig.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.bottomCardFields, [.diveTime, .avgDepth, .waterTemp])
        XCTAssertEqual(decoded.maxRingField, .maxDepth)
        XCTAssertTrue(decoded.useLegacyDiveLayout, "마이그레이션이 다른 필드를 건드렸다")

        // AppSettings에 중첩돼 있을 때도(설정 로드 → $settings 발행 → 워치로 동기화되는 경로).
        let settingsJSON = #"{"ppO2Dive":1.3,"watchDisplayConfig":{"bottomCardFields":["diveTime","tissueLoad","gf"],"maxRingField":"tissueLoad"}}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(settingsJSON.utf8))
        XCTAssertEqual(settings.watchDisplayConfig.bottomCardFields, [.diveTime, .avgDepth, .gf])
        XCTAssertEqual(settings.watchDisplayConfig.maxRingField, .maxDepth)
        XCTAssertEqual(settings.ppO2Dive, 1.3, "다른 설정이 기본값으로 초기화됐다")

        // 교정된 구성은 다시 인코딩해 워치로 보내도 두 필드를 싣지 않는다.
        let resent = String(data: try JSONEncoder().encode(settings.watchDisplayConfig), encoding: .utf8) ?? ""
        let cards = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(resent.utf8)) as? [String: Any])
        XCTAssertEqual(cards["bottomCardFields"] as? [String], ["diveTime", "avgDepth", "gf"])
        XCTAssertEqual(cards["maxRingField"] as? String, "maxDepth")
    }

    func testF64_previewNeverDrawsADashForAMigratedConfig() {
        var c = WatchDisplayConfig.default
        c.useLegacyDiveLayout = true
        c.bottomCardFields = [.safetyStop, .tissueLoad, .heartRate]
        c.maxRingField = .safetyStop
        let m = WatchDisplayPreviewModel(config: c, depthUnit: .meters, temperatureUnit: .celsius)
        XCTAssertEqual(m.cards.map(\.field), [.diveTime, .avgDepth, .heartRate])
        XCTAssertFalse(m.cards.contains { $0.value == "--" }, "미리보기 카드가 여전히 '--'를 그린다")
        XCTAssertEqual(m.ring.field, .maxDepth)
        XCTAssertNotEqual(m.ring.value, "--")
    }

    func testF64_configScreenPickersUseTheFilteredList() throws {
        let src = compact(try source("DiveComputer/WatchDisplayConfigView.swift"))
        XCTAssertTrue(src.contains("ForEach(DiveDataField.bottomCardAvailable) { field in"), "MAX 링 피커가 필터된 목록을 쓰지 않는다")
        XCTAssertTrue(src.contains("availableFields: [DiveDataField] = DiveDataField.bottomCardAvailable"))
        XCTAssertFalse(src.contains("DiveDataField.allCases"), "피커가 전체 케이스를 내놓는다")
    }

    /// 전제: 워치 valueFor는 두 필드를 여전히 "--"로 그린다. 워치가 값을 그리기 시작하면 선택지를 되살릴 것.
    func testF64_premiseTheWatchStillHasNoDataSourceForBothFields() throws {
        let watch = try source("watch Watch App/ScubaMainScreenV2.swift")
        XCTAssertTrue(watch.contains("case .tissueLoad: return \"--\""), "워치가 조직 포화도를 그리기 시작했다 — unrenderedOnWatch를 다시 볼 것")
        XCTAssertTrue(watch.contains("case .safetyStop: return \"--\""), "워치가 안전 정지를 그리기 시작했다 — unrenderedOnWatch를 다시 볼 것")
    }

    // MARK: - 66 · 선택 상태의 VoiceOver 특성

    func testF66_everySafetyChipAndCardExposesItsSelectedTrait() throws {
        let settings = try source("DiveComputer/SettingsView.swift")
        let display = try source("DiveComputer/WatchDisplayConfigView.swift")
        let trait = ".accessibilityAddTraits(isSelected ? .isSelected : [])"
        let bodies: [(String, String)] = [
            ("gasChipButton", try slice(settings, from: "private func gasChipButton(", to: "private func ppo2ChipButton(")),
            ("ppo2ChipButton", try slice(settings, from: "private func ppo2ChipButton(", to: "private func alarmStepper")),
            ("disciplineChip", try slice(settings, from: "private func disciplineChip(", to: "// MARK: - Freedive 목표")),
            ("gfPresetCard", try slice(settings, from: "private func gfPresetCard(level: ConservativeLevel)", to: "// MARK: - PPO₂ Working Section")),
            ("layoutVariantCard", try slice(display, from: "private func layoutVariantCard(", to: "// MARK: - Theme Preset Section")),
            ("themeCard", try slice(display, from: "private func themeCard(", to: "// MARK: - Scuba Settings")),
            ("presetColorButton", try slice(display, from: "private func presetColorButton(", to: "// MARK: - Individual Colors Section")),
        ]
        for (name, body) in bodies {
            XCTAssertTrue(compact(body).contains(trait), "\(name): 선택 상태가 색으로만 전달된다 — VoiceOver가 선택 여부를 읽지 못한다")
        }
        // 가스·수질·모드 칩이 모두 같은 헬퍼(gasChipButton)를 지나는지 — 우회하는 사본이 생기면 특성이 빠진다.
        let s = compact(settings)
        for label in ["\"gas.air\".localized", "\"gas.nitrox\".localized", "\"water_type.saltwater\".localized",
                      "\"water_type.freshwater\".localized", "\"dive_mode.scuba\".localized", "\"dive_mode.freedive\".localized"] {
            XCTAssertTrue(s.contains("gasChipButton( label: \(label)"), "\(label) 칩이 공용 헬퍼를 지나지 않는다")
        }
    }

    // MARK: - 67 · GF 설명

    func testF67_gfDescriptionHasItsOwnLineWithoutALineLimit() throws {
        let card = compact(try slice(try source("DiveComputer/SettingsView.swift"),
                                     from: "private func gfPresetCard(level: ConservativeLevel)", to: "// MARK: - PPO₂ Working Section"))
        XCTAssertFalse(card.contains(".lineLimit("), "GF 설명에 줄 수 제한이 남아 있다 — 대부분의 로케일에서 말줄임으로 잘린다")
        XCTAssertFalse(card.contains("Text(\"·\")"), "설명이 여전히 'GF xx/yy ·' 옆 좁은 폭을 나눠 쓴다")
        XCTAssertTrue(card.contains("Text(level.localizedDescription) .font(DiveTypography.Phone.caption) .foregroundColor(DiveColors.iphoneLabelTertiary) .fixedSize(horizontal: false, vertical: true)"))
    }

    // MARK: - 68 · 응급 전화 행 제목

    func testF68_emergencyRowTitleWrapsInsteadOfCuttingTheRegionCode() throws {
        let label = compact(try slice(try source("DiveComputer/SettingsView.swift"),
                                      from: "private func emergencyCallLabel(", to: "struct SafetySettingsView"))
        let title = try slice(label, from: "Text(title)", to: "Text(number)")
        XCTAssertFalse(title.contains(".lineLimit("), "응급 전화 제목이 한 줄로 잘린다 — 끝의 지역 코드가 사라진다")
        XCTAssertTrue(title.contains(".fixedSize(horizontal: false, vertical: true)"))
        // 전제: 제목 끝에 지역 코드가 붙는다(잘리던 바로 그 부분).
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(settings.contains("\"\\(\"settings.safety_local_emergency\".localized) (\\($0))\""))
    }

    // MARK: - 69 · Me 자격 배지

    func testF69_certBadgeShowsTheTranslatedLevelNotTheStoredTag() throws {
        XCTAssertEqual(MeView.certBadgeText(agency: "PADI", storedLevel: "Advanced Open Water"),
                       "PADI · " + "cert.advanced".localized)
        XCTAssertEqual(MeView.certBadgeText(agency: "", storedLevel: "Instructor"), "cert.instructor".localized)
        XCTAssertEqual(MeView.certBadgeText(agency: "SSI", storedLevel: ""), "SSI")
        XCTAssertNil(MeView.certBadgeText(agency: "", storedLevel: ""), "빈 프로필에 배지가 뜬다")
        XCTAssertEqual(MeView.certBadgeText(agency: "", storedLevel: "Cave Diver"), "Cave Diver", "표에 없는 값은 그대로 보여야 한다")
        // 전제: 저장값과 번역이 실제로 다른 로케일이 있다(ko/ja/zh 전 등급, pt-BR 강사).
        XCTAssertNotEqual(try value("cert.advanced", locale: "ko"), "Advanced Open Water")
        XCTAssertNotEqual(try value("cert.instructor", locale: "pt-BR"), "Instructor")
    }

    /// 표시 표와 피커의 (라벨 키, 저장값) 쌍이 같아야 한다 — 한쪽에만 등급이 추가되면 영문이 다시 샌다.
    func testF69_displayTableMatchesTheProfilePickerTags() throws {
        let settings = try source("DiveComputer/SettingsView.swift")
        let picker = try slice(settings, from: "Picker(\"\", selection: $profile.certLevel)", to: ".labelsHidden()")
        let regex = try NSRegularExpression(pattern: #"Text\("(cert\.[a-z_]+)"\.localized\)\.tag\("([^"]+)"\)"#)
        var pairs: [String: String] = [:]
        for m in regex.matches(in: picker, range: NSRange(picker.startIndex..., in: picker)) {
            let key = String(picker[Range(m.range(at: 1), in: picker)!])
            let tag = String(picker[Range(m.range(at: 2), in: picker)!])
            pairs[tag] = key
        }
        XCTAssertEqual(pairs.count, 5, "피커 파싱 실패: \(pairs)")
        XCTAssertEqual(pairs, UserProfile.certLevelKeysByStoredTag)
    }

    func testF69_badgeRowWrapsInsteadOfTruncating() throws {
        let me = compact(try source("DiveComputer/MeView.swift"))
        let badge = try slice(me, from: "private func certBadge(_ profile: UserProfile)", to: "private var proBadge")
        XCTAssertFalse(badge.contains(".lineLimit("), "자격 배지가 한 줄로 잘린다")
        XCTAssertTrue(badge.contains("Self.certBadgeText(agency: profile.certAgency, storedLevel: profile.certLevel)"))
        XCTAssertTrue(me.contains("ViewThatFits(in: .horizontal) { HStack(spacing: DiveSpacing.xs) { certBadge(profile) proBadge } VStack(alignment: .leading, spacing: DiveSpacing.xs) { certBadge(profile) proBadge } }"),
                      "한 줄에 안 맞을 때 배지를 쌓는 대안 배치가 없다")
        // 전제: 402pt 화면에서 Pro 배지 옆에 남는 폭(약 135pt)으로는 가장 흔한 자격이 한 줄에 들어가지 않았다.
        let font = UIFont.systemFont(ofSize: 12, weight: .medium)
        XCTAssertGreaterThan(width("PADI · Advanced Open Water", font), 135)
    }

    // MARK: - 70 · 테마 이름

    func testF70_everyThemeNameFitsWithoutTruncationInEveryLocale() throws {
        let font = UIFont.systemFont(ofSize: 12, weight: .medium)   // DiveTypography.Phone.microLabel 기본 크기
        let keys = WatchDisplayTheme.allCases.map(\.localizationKey)
        for loc in Self.locales {
            let names = try keys.map { try value($0, locale: loc) }
            let cardWidth = WatchDisplayConfigView.themeCardWidth(names: names, font: font)
            XCTAssertGreaterThanOrEqual(cardWidth, 84)
            for name in names {
                for word in name.split(separator: " ") {
                    XCTAssertLessThanOrEqual(width(String(word), font), cardWidth,
                                             "\(loc): '\(word)'가 카드 폭(\(cardWidth))보다 넓다 — 단어 중간에서 끊긴다")
                }
                XCTAssertLessThanOrEqual(lineCount(name, width: cardWidth, font: font), 2,
                                         "\(loc): '\(name)'가 두 줄을 넘는다 — 카드 높이가 들쭉날쭉해진다")
            }
        }
        // 전제: 종전 84pt 한 줄에서는 실제로 잘렸다(de 'Benutzerdefiniert', ru 'Классический тёмный').
        XCTAssertGreaterThan(width(try value("display.theme.custom", locale: "de"), font), 84)
        XCTAssertGreaterThan(width(try value("display.theme.classic_dark", locale: "ru"), font), 84)
    }

    func testF70_themeCardNoLongerForcesOneLineInAFixedWidth() throws {
        let card = compact(try slice(try source("DiveComputer/WatchDisplayConfigView.swift"),
                                     from: "private func themeCard(", to: "// MARK: - Scuba Settings"))
        XCTAssertFalse(card.contains(".lineLimit("), "테마 이름이 다시 한 줄로 제한됐다")
        XCTAssertFalse(card.contains(".frame(width: 84)"), "카드 폭이 다시 84pt 고정이다")
        XCTAssertTrue(card.contains(".frame(width: width)"))
        XCTAssertTrue(card.contains(".fixedSize(horizontal: false, vertical: true)"))
    }

    // MARK: - 71 · 하드코딩 영어

    func testF71_accentColourNamesAreLocalizedAndFitOnTheSmallestPhone() throws {
        let src = compact(try source("DiveComputer/WatchDisplayConfigView.swift"))
        for english in ["(\"Cyan\",", "(\"Blue\",", "(\"Green\",", "(\"Orange\",", "(\"White\","] {
            XCTAssertFalse(src.contains(english), "영어 색 이름 리터럴 \(english)이 남아 있다")
        }
        XCTAssertTrue(src.contains("Text(preset.0.localized)"), "색 이름이 번역 키로 그려지지 않는다")
        XCTAssertEqual(WatchDisplayConfigView.presetColorNameKeys.count, 5)
        // 측정 대상 키 목록과 실제로 그리는 프리셋 표가 같아야 한다(한쪽만 바뀌면 이 테스트가 엉뚱한 글자를 잰다).
        for key in WatchDisplayConfigView.presetColorNameKeys {
            XCTAssertTrue(src.contains("(\"\(key)\", Color("), "프리셋 표에 \(key)가 없다")
        }

        // 이름은 자기 폭 그대로 그린다(잘림 없음). 375pt 화면에서도 가로 스크롤 없이 한 줄에 들어가는지 잰다:
        //   가용 폭 = 375 − 스크롤 여백 2×24 − 행 여백 2×4 = 319pt, 칸 = max(44, 이름 폭), 칸 사이 최소 4pt.
        let font = UIFont.systemFont(ofSize: 12, weight: .medium)
        for loc in Self.locales {
            let names = try WatchDisplayConfigView.presetColorNameKeys.map { try value($0, locale: loc) }
            XCTAssertEqual(Set(names).count, 5, "\(loc): 두 색이 같은 이름이다 — \(names)")
            let row = names.map { max(44, ceil(width($0, font))) }.reduce(0, +) + 4 * 4
            XCTAssertLessThanOrEqual(row, 319, "\(loc): 색 이름 줄이 375pt 화면에 한 줄로 들어가지 않는다 — \(names)")
        }
        XCTAssertTrue(src.contains("Text(preset.0.localized) .font(DiveTypography.Phone.microLabel) .foregroundColor(isSelected ? DiveColors.iphoneLabelPrimary : DiveColors.iphoneLabelTertiary) .fixedSize()"))
        XCTAssertTrue(src.contains("ViewThatFits(in: .horizontal)"), "한 줄에 안 맞을 때(큰 글자) 가로 스크롤 대안이 없다")
    }

    func testF71_signedInFallbackIsLocalized() throws {
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertFalse(settings.contains("?? \"Apple Account\""), "'Apple Account' 대체값이 영어 하드코딩이다")
        // 병합 후(2026-09-22): G5가 같은 대체값을 AuthManager.signedInAccountLabel(키 cloud.signed_in_apple_account)로 만들었다 —
        //   두 키가 생긴 것을 하나로 합쳐 설정 화면도 그 접근자를 쓴다. 대체값의 번역은 Audit21G5 테스트가 14개 언어로 잰다.
        XCTAssertTrue(settings.contains("value: authManager.signedInAccountLabel)"))
    }

    func testF71_feedbackPreviewShowsATranslatedSubscriptionState() throws {
        XCTAssertEqual(FeedbackView.localizedSubscriptionState(.active), "feedback.diag_sub_active".localized)
        XCTAssertEqual(FeedbackView.localizedSubscriptionState(.notSubscribed), "feedback.diag_sub_none".localized)
        XCTAssertEqual(FeedbackView.localizedSubscriptionState(.expired), "feedback.diag_sub_expired".localized)
        XCTAssertEqual(FeedbackView.localizedSubscriptionState(.loading), "subscription.status_loading".localized)
        XCTAssertEqual(FeedbackView.localizedSubscriptionState(.inTrial(daysRemaining: 3)),
                       String(format: "settings.subscription_trial_subtitle".localized, locale: .current, 3))
        for key in ["feedback.diag_sub_active", "feedback.diag_sub_none", "feedback.diag_sub_expired"] {
            XCTAssertNotEqual(try value(key, locale: "ko"), try value(key, locale: "en"), "\(key): ko가 영어 그대로다")
        }
        let src = compact(try source("DiveComputer/FeedbackView.swift"))
        XCTAssertTrue(src.contains("\"feedback.diag_subscription\".localized + \": \" + Self.localizedSubscriptionState(subscriptionManager.status)"),
                      "화면 미리보기가 번역된 상태를 쓰지 않는다")
        // 지원팀이 읽는 본문·첨부는 영어 그대로다.
        XCTAssertTrue(src.contains("body += \"Subscription: \\(subscriptionStateLabel)\\n\""))
    }

    // MARK: - 72 · 개발자 모드

    func testF72_developerModeControlsAreLocalizedAndStillReversible() throws {
        let settings = try source("DiveComputer/SettingsView.swift")
        let code = compact(settings)
        for literal in ["\"개발자 모드 끄기\"", "\"워치 진단 기록(10Hz CSV)도 함께 중지\"", "\"개발/테스트 도구\"",
                        "\"Developer Mode Activated\"", "\"Debug logs, mock data, and test utilities\"",
                        "Text(\"Developer Options\")", ".navigationTitle(\"Developer\")"] {
            XCTAssertFalse(code.contains(literal), "하드코딩 문자열 \(literal)이 남아 있다")
        }
        let debugView = compact(try slice(settings, from: "struct DeveloperDebugView: View", to: "struct DebugNoFlyTestView"))
        XCTAssertTrue(debugView.contains("label: \"settings.dev_mode_off\".localized, subtitle: \"settings.dev_mode_off_desc\".localized"),
                      "끄기 행이 번역 키를 쓰지 않는다")
        // 되돌릴 수 있어야 한다(CLAUDE.md): 플래그 해제 + 워치 동기화.
        XCTAssertTrue(debugView.contains("developerModeUnlocked = false"))
        XCTAssertTrue(debugView.contains("WatchConnectivityManager.shared.syncDeveloperMode()"))
        // Release에 없는 '모의 데이터'를 약속하지 않는다(모의 로그 도구는 #if DEBUG 전용).
        XCTAssertFalse(try value("settings.dev_options_desc", locale: "en").lowercased().contains("mock"))
    }

    // MARK: - 73 · 응급번호 자리표시자

    func testF73_emergencyNumberPlaceholderSuggestsNoNumber() throws {
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertFalse(settings.contains("TextField(\"settings.safety_local_emergency_number\".localized"),
                       "자리표시자가 여전히 앱 언어의 번호(en '911')다 — 지역 행과 모순된다")
        XCTAssertTrue(settings.contains("TextField(\"settings.profile_emergency_placeholder\".localized, text: $profile.emergencyNumber)"))
        for loc in Self.locales {
            let placeholder = try value("settings.profile_emergency_placeholder", locale: loc)
            XCTAssertFalse(placeholder.contains { $0.isNumber }, "\(loc): 자리표시자에 숫자가 있다 — 저장된 번호로 오인된다: \(placeholder)")
        }
    }

    // MARK: - 74 · ⓘ 버튼 스타일

    func testF74_bothInfoButtonsDeclareABorderlessStyle() throws {
        let settings = try source("DiveComputer/SettingsView.swift")
        let working = compact(try slice(settings, from: "showPPO2WorkingInfo = true",
                                        to: ".accessibilityLabel(Text(\"conservative.ppo2_dive\".localized))"))
        let deco = compact(try slice(settings, from: "showPPO2DecoInfo = true",
                                     to: ".accessibilityLabel(Text(\"conservative.ppo2_deco\".localized))"))
        XCTAssertTrue(working.contains(".buttonStyle(.borderless)"), "PPO₂ 다이빙 ⓘ가 행 전체 탭으로 발화한다")
        XCTAssertTrue(deco.contains(".buttonStyle(.borderless)"), "PPO₂ 감압 ⓘ가 행 전체 탭으로 발화한다")
    }

    // MARK: - 75 · 프로필 사진 삭제

    func testF75_meTabClearsThePhotoWhenItWasDeleted() throws {
        let me = compact(try source("DiveComputer/MeView.swift"))
        XCTAssertTrue(me.contains("profilePhoto = UserProfile.loadProfilePhoto().flatMap(UIImage.init(data:))"),
                      "사진이 없을 때 nil을 대입하지 않는다 — 지운 사진이 재시작 전까지 남는다")
        XCTAssertFalse(me.contains("if let data = UserProfile.loadProfilePhoto(), let img = UIImage(data: data) { profilePhoto = img }"))
    }

    // MARK: - 76 · 메일 앱 없을 때의 첨부

    func testF76_sendRouteNeverDropsAttachmentsSilently() {
        XCTAssertEqual(FeedbackView.sendRoute(canSendMail: true, includeDiagnostics: true), .composer)
        XCTAssertEqual(FeedbackView.sendRoute(canSendMail: true, includeDiagnostics: false), .composer)
        XCTAssertEqual(FeedbackView.sendRoute(canSendMail: false, includeDiagnostics: true), .noticeBeforeMailto,
                       "메일 앱이 없는데 진단 포함이 켜져 있으면 mailto: 전에 첨부 불가를 알려야 한다")
        XCTAssertEqual(FeedbackView.sendRoute(canSendMail: false, includeDiagnostics: false), .mailto)

        XCTAssertTrue(FeedbackView.diagnosticHeader(attachmentsIncluded: true).contains("auto-attached"))
        XCTAssertFalse(FeedbackView.diagnosticHeader(attachmentsIncluded: false).contains("auto-attached"),
                       "파일이 따라가지 않는 본문이 '자동 첨부'라고 쓴다")
    }

    func testF76_mailtoAndClipboardBodiesDoNotClaimAttachments() throws {
        let src = compact(try source("DiveComputer/FeedbackView.swift"))
        XCTAssertTrue(src.contains("URLQueryItem(name: \"body\", value: emailBody(attachmentsIncluded: false))"))
        XCTAssertTrue(src.contains("UIPasteboard.general.string = \"\\(emailSubject())\\n\\n\\(emailBody(attachmentsIncluded: false))\""))
        XCTAssertTrue(src.contains("body: emailBody(attachmentsIncluded: true),"))
        XCTAssertTrue(src.contains("case .noticeBeforeMailto: showAttachmentsUnavailableAlert = true"))
        // 공유 경로의 파일은 메일 작성기와 같은 정제 경로(collectDiagnosticAttachments)에서 온다.
        XCTAssertTrue(src.contains("let files = Self.writeShareFiles(collectDiagnosticAttachments())"))
    }

    func testF76_shareFilesAreWrittenFreshEachTime() throws {
        let first = FeedbackView.writeShareFiles([
            MailComposeView.Attachment(data: Data("a".utf8), mimeType: "text/plain", filename: "old.txt"),
        ])
        XCTAssertEqual(first.map(\.lastPathComponent), ["old.txt"])
        let urls = FeedbackView.writeShareFiles([
            MailComposeView.Attachment(data: Data("diag".utf8), mimeType: "text/plain", filename: "divecore_diag.txt"),
            MailComposeView.Attachment(data: Data("[]".utf8), mimeType: "application/json", filename: "dive_logs.json"),
        ])
        XCTAssertEqual(urls.map(\.lastPathComponent), ["divecore_diag.txt", "dive_logs.json"])
        XCTAssertEqual(try Data(contentsOf: urls[0]), Data("diag".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first[0].path), "이전 전송분 파일이 남아 새 공유에 섞인다")
    }

    // MARK: - 80 · Me 탭 구독 행

    func testF80_promoUsersAreNotToldTheyHaveASubscriptionToManage() {
        typealias Me = MeView
        XCTAssertEqual(Me.subscriptionMenuSubtitleKey(status: .active, promoActive: true, hasPaidPlan: false),
                       "subscription.status_promo_desc", "구매 기록 없는 프로모 사용자에게 '구독 관리'를 약속한다")
        XCTAssertEqual(Me.subscriptionMenuIcon(status: .active, promoActive: true, hasPaidPlan: false), "gift.fill")
        // 실제 결제자(오프라인 유예 포함)는 그대로다.
        XCTAssertEqual(Me.subscriptionMenuSubtitleKey(status: .active, promoActive: true, hasPaidPlan: true),
                       "settings.subscription_active_subtitle")
        XCTAssertEqual(Me.subscriptionMenuIcon(status: .active, promoActive: true, hasPaidPlan: true), "checkmark.seal.fill")
        // 프로모가 끝나면 status가 실제 값이다.
        XCTAssertEqual(Me.subscriptionMenuSubtitleKey(status: .active, promoActive: false, hasPaidPlan: false),
                       "settings.subscription_active_subtitle")
        XCTAssertEqual(Me.subscriptionMenuSubtitleKey(status: .expired, promoActive: false, hasPaidPlan: false),
                       "settings.subscription_expired_subtitle")
        XCTAssertEqual(Me.subscriptionMenuSubtitleKey(status: .notSubscribed, promoActive: false, hasPaidPlan: false),
                       "settings.subscription_none_subtitle")
        XCTAssertEqual(Me.subscriptionMenuSubtitleKey(status: .loading, promoActive: false, hasPaidPlan: false),
                       "settings.subscription_loading")
        XCTAssertEqual(Me.subscriptionMenuSubtitleKey(status: .inTrial(daysRemaining: 3), promoActive: false, hasPaidPlan: true),
                       "settings.subscription_trial_subtitle")
    }

    /// 목적지 화면(SubscriptionView)과 같은 게이트·같은 문구를 써야 두 화면이 서로 모순되지 않는다.
    func testF80_meRowAndSubscriptionScreenShareTheGateAndTheWording() throws {
        let sub = compact(try source("DiveComputer/SubscriptionView.swift"))
        XCTAssertTrue(sub.contains("if PromoConfig.isFreeActive && !subscriptionManager.hasPaidPlan { return \"subscription.status_promo_desc\".localized }"),
                      "SubscriptionView의 프로모 게이트가 바뀌었다 — Me 행도 같이 맞출 것")
        let me = compact(try source("DiveComputer/MeView.swift"))
        XCTAssertTrue(me.contains("promoActive: PromoConfig.isFreeActive, hasPaidPlan: subscriptionManager.hasPaidPlan"))
        // 부제는 줄 수 제한 없이 줄바꿈한다(프로모 문구가 긴 로케일·큰 글자에서 잘리지 않게).
        let row = try slice(me, from: "private func settingsRow(_ item: ProfileMenuItem)", to: "private var safetyWarningBanner")
        XCTAssertFalse(row.contains(".lineLimit("))
    }

    // MARK: - 111 · 아바타 버튼 이름

    func testF111_profileAvatarButtonHasAnAccessibleName() throws {
        let settings = compact(try source("DiveComputer/SettingsView.swift"))
        XCTAssertTrue(settings.contains(".frame(width: 100, height: 100) } } .buttonStyle(.plain) .accessibilityLabel(Text(\"profile.photo_dialog_title\".localized))"),
                      "프로필 사진 버튼에 VoiceOver 이름이 없다")
    }

    // MARK: - 새 키: 14개 로케일

    func testNewKeysExistInEveryLocaleWithoutFormatSpecifiers() throws {
        let keys = WatchDisplayConfigView.presetColorNameKeys + [
            "feedback.diag_sub_active", "feedback.diag_sub_none", "feedback.diag_sub_expired",
            "feedback.attachments_unavailable_title", "feedback.attachments_unavailable_message",
            "feedback.share_diagnostics", "feedback.send_text_only",
            "settings.dev_options", "settings.dev_options_desc", "settings.dev_mode_activated",
            "settings.dev_tools_subtitle", "settings.dev_mode_off", "settings.dev_mode_off_desc",
        ]
        for loc in Self.locales {
            for key in keys {
                let v = try value(key, locale: loc)
                XCTAssertFalse(v.isEmpty, "\(loc): \(key)가 비어 있다")
                XCTAssertFalse(v.contains("%"), "\(loc): \(key)에 형식 지정자가 섞였다 — \(v)")
            }
            XCTAssertTrue(try value("feedback.attachments_unavailable_message", locale: loc).contains("support@furyus.dev"),
                          "\(loc): 공유한 파일을 어디로 보낼지 말하지 않는다")
        }
    }
}
