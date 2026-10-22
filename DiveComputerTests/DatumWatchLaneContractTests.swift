//
//  DatumWatchLaneContractTests.swift
//  DiveComputerTests
//
//  2.3 Datum (오너 결정 2026-09-27 §1.6·§1.10) — 워치 Datum 레인의 아이폰 쪽 계약.
//
//   · UIRenewal.datumClassic(2.2 on/final — 화면별 플래그, 오너 추가 결정 3·5): Release ON, DEBUG 기본값도 ON — 아이폰·워치 두 선언이
//     같은 모양이다(아이폰의 것은 워치 클래식의 짝). (Release 분기는 테스트에서 실행할 수 없으므로 소스로 고정한다 —
//     UIRenewalFlagContractTests와 같은 방식.)
//   · '다이빙 디스플레이' 설정: 플래그가 켜지면 클래식의 테마·액센트·수심 색 선택이 사라지고 값(하단 3칸 · MAX 링 항목)과 MAX 링 색을
//     고른다(2.2 오너 추가 결정 5 — 링은 종전 그대로). 꺼져 있으면 종전 분기 그대로(TechnicalBarSlotConfigTests가 그 문장을 고정한다).
//   · 미리보기: 플래그가 켜지면 클래식은 워치 DatumClassicScreen과 같은 기하의 DatumClassicHeroPreview — 사용자 색은 MAX 링(종전 링과
//     같은 ClassicRingPreview)만 읽는다.
//   · 2.2 오너 추가 결정 5로 의도적으로 바꾼 기대값: '보조 칸' 섹션과 그 문자열 두 개(display.section.side_field · display.side_field_desc)를
//     지웠다(링이 돌아와 쓰이지 않는다) — 이제 없어야 한다. 링 색 선택(ColorPicker · maxRingColor · markCustomIfNeeded)은 Datum 섹션의 금지
//     목록에서 빠지고 공용 행(maxRingColorPickerRow)으로 들어온다. 기하 대조 목록에서 sideValueSize를 빼고 링·아래 줄 상수를 더했다.
//   · 새 문자열 키는 14개 로케일에 있다.
//   · 2.2 리뷰(2026-09-28): '하단 항목' 설명(display.classic_fields_desc)은 아래 줄 세 칸의 색만 고정이라고 말한다 — 바로 아래 링 색
//     선택과 모순되던 범위 없는 종전 문장은 14개 언어 어디에도 돌아오지 않는다.
//   2.2 (오너 결정 2026-09-28 추가 결정 5 — 롤백 경로) — 이 파일의 기대값을 **의도적으로** 바꿨다:
//    · 클래식 분기·클래식 설명·미리보기의 판정은 UIRenewal.phase8Datum 직접 읽기에서 DatumClassicGate.isOn(한 곳)으로
//      — DatumClassicGateTests가 도우미 본문을 고정한다.
//    · '은퇴한 경쟁사 테마 이름(display.theme.garmin · display.theme.mk3i)이 없다'는 단언을 지웠다 — 플래그를 끈 롤백 경로를
//      2.2(154)와 같게 되돌리면서 두 키가 154 값으로 돌아왔다(DatumClassicGateTests가 있음을 고정한다).
//

import XCTest
@testable import DiveComputer

final class DatumWatchLaneContractTests: XCTestCase {

    private static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    // #filePath는 헬퍼에만 — test 메서드가 인자를 받으면 XCTest가 발견하지 못한다.
    private func source(_ relativePath: String, file: StaticString = #filePath) throws -> String {
        let root = URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
    }
    /// 주석(줄 전체·줄 끝)을 지우고 공백을 하나로 접는다.
    private func compact(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("//") { return "" }
                if let r = line.range(of: " //") { return String(line[line.startIndex..<r.lowerBound]) }
                return String(line)
            }
            .joined(separator: " ")
            .components(separatedBy: .whitespaces).filter { !$0.isEmpty }.joined(separator: " ")
    }
    private func slice(_ s: String, from: String, to: String) throws -> String {
        let a = try XCTUnwrap(s.range(of: from), "시작 앵커 없음: \(from)")
        let b = try XCTUnwrap(s.range(of: to, range: a.upperBound..<s.endIndex), "끝 앵커 없음: \(to)")
        return String(s[a.upperBound..<b.lowerBound])
    }

    // MARK: - 플래그

    /// `static var datumClassic: Bool { … #endif }` 본문(`#endif` 앞까지, 양끝 공백 제거).
    private func datumFlagBody(_ compacted: String) throws -> String {
        try slice(compacted, from: "static var datumClassic: Bool {", to: "#endif }").trimmingCharacters(in: .whitespaces)
    }

    /// 아이폰·워치 클래식 플래그는 한 쌍이다 — 같은 본문(Release ON, DEBUG datumDebugValue(.classic))이어야 아이폰 '다이빙 디스플레이'
    ///   미리보기와 워치 클래식이 어긋나지 않는다. 두 타깃 모두 -uirLegacy와 -uirDatumOff classic을 같은 규칙으로 읽는다
    ///   (UIRenewalFlagContractTests가 규칙 본문을 두 타깃에서 고정한다).
    ///   2.2 on/final에서 의도적으로 바꾼 기대값: 'phase8Datum — 아이폰 Release OFF · -uirDatum opt-in · -uirLegacy 우선, 워치 -uirDatum만'
    ///   → '두 타깃의 datumClassic이 Release ON · datumDebugValue(.classic)'.
    ///   리뷰 반영(2026-09-28): 테스트 이름을 계약에 맞게 바꿨다(종전 testPhase8DatumShipsOffAndIsOptInOnBothTargets — 없어진 플래그 이름·반대 계약).
    func testClassicFlagShipsOnAndIsOnePairAcrossBothTargets() throws {
        let phone = try datumFlagBody(compact(try source("DiveComputer/UIRenewal.swift")))
        let watch = try datumFlagBody(compact(try source("watch Watch App/UIRenewal.swift")))
        XCTAssertEqual(phone, "#if DEBUG return datumDebugValue(.classic) #else return true",
                       "아이폰 datumClassic이 Release ON · DEBUG datumDebugValue(.classic)가 아니다 — \(phone)")
        XCTAssertEqual(watch, phone, "워치 datumClassic이 아이폰 짝과 다르다 — 설정 미리보기와 워치 화면이 어긋난다")
        let args = ProcessInfo.processInfo.arguments
        guard !args.contains("-uirLegacy"), !args.contains("-uirDatumOff") else { return }
        XCTAssertTrue(UIRenewal.datumClassic, "검증 도구(DEBUG)의 기본값이 출시본(ON)과 다르다")
        XCTAssertTrue(DatumClassicGate.isOn)
    }

    // MARK: - 설정 화면

    func testTheClassicColourPickersRetireBehindTheFlag() throws {
        let src = compact(try source("DiveComputer/WatchDisplayConfigView.swift"))
        XCTAssertTrue(src.contains("if DatumClassicGate.isOn && vm.settings.watchDisplayConfig.useLegacyDiveLayout { datumClassicFieldsSection } else if vm.settings.watchDisplayConfig.useLegacyDiveLayout { themePresetSection accentColorSection individualColorsSection scubaSettingsSection } else { technicalBarSection }"),
                      "클래식 테마·색 섹션이 플래그 하나로 은퇴하지 않는다(또는 종전 분기가 바뀌었다)")
        let datum = try slice(src, from: "private var datumClassicFieldsSection: some View {", to: "static let presetColorNameKeys")
        for forbidden in ["themePresetSection", "applyTheme", "accentColorSection", "individualColorsSection", "accentRed", "depthColorR",
                          "datumSideFieldSection", "display.section.side_field"] {
            XCTAssertFalse(datum.contains(forbidden), "Datum 클래식 설정에 테마·액센트·수심 색 선택(또는 지운 보조 칸)이 남았다: \(forbidden)")
        }
        // 값 선택은 종전과 같은 모델 필드·같은 쓰기 경로(저장 + 워치 동기화) — 하단 3칸, MAX 링 항목(종전 maxRingSection), MAX 링 색(공용 행).
        XCTAssertTrue(datum.contains("vm.settings.watchDisplayConfig.bottomCardFields = newFields vm.settings.watchDisplayConfig = vm.settings.watchDisplayConfig.validated() persistDisplayConfig()"))
        XCTAssertTrue(datum.contains("maxRingSection maxRingColorPickerRow(label: \"display.pick_color\".localized)"), "Datum 클래식 설정에 MAX 링 항목·색 선택이 없다")
        let ring = try slice(src, from: "private var maxRingSection: some View {", to: "private var resetSection: some View {")
        XCTAssertTrue(ring.contains("vm.settings.watchDisplayConfig.maxRingField = newField persistDisplayConfig()"))
        let row = try slice(src, from: "private func maxRingColorPickerRow(label: String) -> some View {", to: "private func bottomCardsSection(")
        XCTAssertTrue(row.contains("vm.settings.watchDisplayConfig.maxRingColorR = rgb.r vm.settings.watchDisplayConfig.maxRingColorG = rgb.g vm.settings.watchDisplayConfig.maxRingColorB = rgb.b vm.settings.watchDisplayConfig.markCustomIfNeeded() persistDisplayConfig()"),
                      "MAX 링 색 행이 종전 쓰기 경로(RGB + 사용자 지정 표시 + 저장·워치 동기화)가 아니다")
        // 종전 '개별 색상' 섹션(플래그 OFF)도 같은 행을 쓴다 — 쓰기 경로가 하나다.
        let individual = try slice(src, from: "private var individualColorsSection: some View {", to: "private func maxRingColorPickerRow(label: String) -> some View {")
        XCTAssertTrue(individual.contains("maxRingColorPickerRow(label: \"display.max_ring_color\".localized)"))
        XCTAssertTrue(src.contains("subtitle: (DatumClassicGate.isOn ? \"display.layout_classic_desc_datum\" : \"display.layout_classic_desc\").localized"),
                      "클래식 설명이 '색상 커스텀 가능'을 계속 약속한다")
    }

    // MARK: - 미리보기

    func testThePreviewDrawsTheDatumClassicWithTheLegacyRingOnly() throws {
        let preview = compact(try source("DiveComputer/WatchDisplayPreview.swift"))
        XCTAssertTrue(preview.contains("case .classic: if DatumClassicGate.isOn { DatumClassicHeroPreview(model: model) } else { ClassicHeroPreview(model: model) }"))
        let datum = compact(try source("DiveComputer/WatchDisplayPreviewDatum.swift"))
        // 사용자 색은 MAX 링 하나뿐이고, 그것도 종전 미리보기와 같은 ClassicRingPreview를 통해서만 읽는다(이 파일에 링 색·링 그림이 없다).
        for forbidden in ["model.accent", "model.depthColor", "model.ringColor", "card.color", "design: .rounded", "RoundedRectangle("] {
            XCTAssertFalse(datum.contains(forbidden), "Datum 클래식 미리보기가 \(forbidden)을 쓴다")
        }
        XCTAssertEqual(datum.components(separatedBy: "ClassicRingPreview(model: model)").count - 1, 1, "Datum 미리보기가 종전 링을 한 번 그리지 않는다")
        XCTAssertTrue(datum.contains("ClassicRingPreview(model: model) .frame(width: L.ringDiameter, height: L.ringDiameter) .offset(x: L.ringMinX, y: L.ringMinY)"))
        XCTAssertFalse(datum.contains("cell(model.ring"), "숫자 보조 칸이 남았다")
        // 종전 클래식 미리보기도 같은 링이다 — 링 색은 사용자 설정.
        XCTAssertTrue(preview.contains("ClassicRingPreview(model: model) .frame(width: 68, height: 68) .padding(.trailing, 4)"))
        let ring = try XCTUnwrap(preview.components(separatedBy: "struct ClassicRingPreview: View {").dropFirst().first, "ClassicRingPreview 없음")
        XCTAssertTrue(ring.contains("model.ringColor.color"), "링이 사용자 링 색을 읽지 않는다")
        for required in ["model.cards", "model.depthText", "\"display.preview.depth\".localized",
                         "\"display.preview.ascent_rate\".localized", "\"display.preview.ndl\".localized"] {
            XCTAssertTrue(datum.contains(required), "Datum 클래식 미리보기가 \(required)을 그리지 않는다")
        }
        // 아래 줄: 칸 내용이 밴드 세로 가운데, 점은 밴드 아래 4pt(워치와 같은 y 241). 링은 종전 자리(x 133, y 43).
        XCTAssertTrue(datum.contains("cardsBand .frame(width: L.contentWidth, height: L.pageBandHeight, alignment: .leading)"))
        XCTAssertTrue(datum.contains("HStack(alignment: .center, spacing: 0) { ForEach(Array(model.cards.prefix(3).enumerated())"))
        XCTAssertEqual(DatumClassicPreviewLayout.dotsTop, 241)
        XCTAssertEqual(DatumClassicPreviewLayout.ringMinX, 133)
        XCTAssertEqual(DatumClassicPreviewLayout.ringMinY, 43)
    }

    /// 미리보기 기하는 워치 DatumClassicLayout의 사본이다 — 숫자가 조용히 갈라지지 않게 두 소스를 대조한다.
    func testThePreviewGeometryMatchesTheWatchLayout() throws {
        let watch = try source("watch Watch App/Components/Datum/DatumClassicScreen.swift")
        let phone = try source("DiveComputer/WatchDisplayPreviewDatum.swift")
        func constant(_ name: String, in s: String) throws -> String {
            let r = try XCTUnwrap(s.range(of: "static let \(name): CGFloat = "), "\(name) 선언 없음")
            return String(s[r.upperBound...].prefix { $0.isNumber || $0 == "." })
        }
        let names = ["canvasWidth", "horizontalPadding", "topInset", "headerHeight", "depthBandHeight", "ruleBand",
                     "instrumentBandHeight", "pageBandHeight", "dotsTopGap", "dotSize", "headerMaxX", "headerIconSlot",
                     "split", "columnGap", "cellInset", "ringDiameter", "ringTrailingInset", "legacyDepthSectionHeight",
                     "pageRuleInset", "titleSize", "labelSize", "unitSize", "depthValueSize",
                     "instrumentValueSize", "pageValueSize", "reducedValueSize"]
        for n in names {
            XCTAssertEqual(try constant(n, in: phone), try constant(n, in: watch), "미리보기 \(n)이 워치와 다르다")
        }
        // 심박 잉크도 같은 값(#F07FC0).
        XCTAssertTrue(phone.contains("Color(red: 0xF0 / 255.0, green: 0x7F / 255.0, blue: 0xC0 / 255.0)"))
        XCTAssertTrue(try source("watch Watch App/Components/Datum/DatumWatchPalette.swift")
            .contains("static let heartRGB: (r: Double, g: Double, b: Double) = (0xF0 / 255.0, 0x7F / 255.0, 0xC0 / 255.0)"))
    }

    // MARK: - 문자열

    func testNewKeysExistInEveryLocale() throws {
        let phoneKeys = ["display.layout_classic_desc_datum", "display.section.classic_fields", "display.classic_fields_desc"]
        let watchKeys = ["ready.check.mode", "ready.check.water", "ready.alert.motion_off"]
        for loc in Self.locales {
            let phone = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let watch = try source("watch Watch App/\(loc).lproj/Localizable.strings")
            for (file, keys, name) in [(phone, phoneKeys, "phone"), (watch, watchKeys, "watch")] {
                for key in keys {
                    let count = file.components(separatedBy: "\n\"\(key)\" = \"").count - 1
                    XCTAssertEqual(count, 1, "\(name)/\(loc): \(key)가 \(count)번 있다(없거나 중복)")
                }
                // 2.2 추가 결정 5: 링이 돌아와 쓰이지 않는 '보조 칸' 문자열은 지웠다.
                for gone in ["display.section.side_field", "display.side_field_desc"] {
                    XCTAssertFalse(file.contains("\n\"\(gone)\" = \""), "\(name)/\(loc): 쓰이지 않는 \(gone)이 남았다")
                }
            }
            if loc != "en" {
                XCTAssertNotEqual(try valueOf("ready.alert.motion_off", in: watch), try valueOf("ready.alert.motion_off", in: try source("watch Watch App/en.lproj/Localizable.strings")),
                                  "\(loc): 안전 문구가 영어 그대로다")
            }
        }
    }

    /// 2.2 리뷰(2026-09-28): Datum 클래식 설정의 '하단 항목' 설명은 **아래 줄 세 칸의 색**만 고정이라고 말한다. 추가 결정 5로 바로 아래에서
    ///   MAX 링 색을 고를 수 있게 되자, 범위 없는 종전 문장('색은 고정이며 다이빙 상태만 따릅니다')이 화면 전체의 색처럼 읽혀 모순이었다.
    ///   종전 문장이 어느 언어에서도 돌아오지 않고, 한국어·영어는 범위를 밝힌 문장 그대로다.
    func testTheBottomFieldsDescriptionScopesItsFixedColoursToTheBottomRow() throws {
        let retired: [String: String] = [
            "de": "Wähle die 3 Werte in der unteren Zeile der ersten Seite. Die Farben sind fest und folgen nur dem Tauchstatus.",
            "en": "Choose the 3 values in the bottom row of the first page. Colors are fixed and follow the dive state only.",
            "es": "Elige los 3 valores de la fila inferior de la primera página. Los colores son fijos y solo siguen el estado de la inmersión.",
            "fr": "Choisissez les 3 valeurs de la ligne du bas de la première page. Les couleurs sont fixes et suivent uniquement l’état de la plongée.",
            "it": "Scegli i 3 valori della riga inferiore della prima pagina. I colori sono fissi e seguono solo lo stato dell’immersione.",
            "ja": "最初のページ下段の3項目に表示する値を選択します。色は固定で、ダイブの状態だけを表します。",
            "ko": "첫 페이지 아래 줄 3칸에 표시할 값을 고르세요. 색은 고정이며 다이빙 상태만 따릅니다.",
            "nl": "Kies de 3 waarden in de onderste rij van de eerste pagina. De kleuren liggen vast en volgen alleen de duikstatus.",
            "pl": "Wybierz 3 wartości w dolnym wierszu pierwszej strony. Kolory są stałe i zależą tylko od stanu nurkowania.",
            "pt-BR": "Escolha os 3 valores da linha inferior da primeira página. As cores são fixas e seguem apenas o estado do mergulho.",
            "ru": "Выберите 3 значения в нижней строке первой страницы. Цвета фиксированы и отражают только состояние погружения.",
            "tr": "İlk sayfanın alt satırındaki 3 değeri seçin. Renkler sabittir ve yalnızca dalış durumunu izler.",
            "zh-Hans": "选择第一页底行显示的 3 个数值。颜色固定，仅随潜水状态变化。",
            "zh-Hant": "選擇第一頁底列顯示的 3 個數值。顏色固定，只隨潛水狀態變化。",
        ]
        for loc in Self.locales {
            let file = try source("DiveComputer/\(loc).lproj/Localizable.strings")
            let line = try valueOf("display.classic_fields_desc", in: file)
            let value = String(line.dropFirst("\"display.classic_fields_desc\" = \"".count).dropLast(2))
            XCTAssertNotEqual(value, try XCTUnwrap(retired[loc]), "\(loc): 범위 없는 종전 문장이 돌아왔다 — 바로 아래 링 색 선택과 모순된다")
        }
        XCTAssertEqual(try valueOf("display.classic_fields_desc", in: try source("DiveComputer/ko.lproj/Localizable.strings")),
                       "\"display.classic_fields_desc\" = \"첫 페이지 아래 줄 3칸에 표시할 값을 고르세요. 이 칸들의 색은 고정이며 다이빙 상태만 따릅니다.\";")
        XCTAssertEqual(try valueOf("display.classic_fields_desc", in: try source("DiveComputer/en.lproj/Localizable.strings")),
                       "\"display.classic_fields_desc\" = \"Choose the 3 values in the bottom row of the first page. Their colors are fixed and follow the dive state only.\";")
        // 전제: 이 설명은 Datum 클래식의 하단 칸 섹션에 붙고, 그 섹션 바로 뒤에 링 섹션과 링 색 행이 온다.
        let view = compact(try source("DiveComputer/WatchDisplayConfigView.swift"))
        let section = try slice(view, from: "private var datumClassicFieldsSection: some View {", to: "static let presetColorNameKeys")
        XCTAssertTrue(section.contains("desc: \"display.classic_fields_desc\".localized,"))
        XCTAssertTrue(section.contains("maxRingSection maxRingColorPickerRow(label: \"display.pick_color\".localized)"))
    }

    private func valueOf(_ key: String, in file: String) throws -> String {
        let line = try XCTUnwrap(file.split(separator: "\n").first { $0.hasPrefix("\"\(key)\" = ") }, "\(key) 없음")
        return String(line)
    }
}
