//
//  SafetyWordingContractTests.swift
//  DiveComputerTests
//
//  v2.2 (오너 결정 2026-09-27 §16) — DiveCore는 계산과 경고를 제공할 뿐, 다이빙 안전을 보장한다고 말하지 않는다.
//
//  'safe', 'prevents', 'guarantees', 'protects from DCS', 'safe to fly'처럼 안전을 보장하는 것처럼 읽히는 표현을
//  앱(iPhone·Watch)·위젯·컴플리케이션 문자열, App Store 문구(copy.json·APPSTORE_COPY_CLEAN.md), 심사 노트,
//  웹사이트에서 걷어 냈다. 안전하게 행동하라는 **지시**('ascend safely', 'REDUCE PPO₂ WHEN SAFE'), 면책·경고,
//  '안전 정지' 같은 용어, 설정 섹션 이름은 대상이 아니다.
//
//   S1 이번에 고친 키는 14개 로케일 어디에서도 안전·보장 어근을 다시 갖지 않는다(키 단위, 번들 네 개).
//   S2 걷어 낸 문구가 다른 키로 되살아나지 않는다(로케일별 옛 문구, 번들 전체).
//   S3 App Store 문구(copy.json 14개 로케일 전 필드)에 안전 보장 문구와 40 m 지원 주장이 없다(§15).
//   S4 APPSTORE_COPY_CLEAN.md의 12개 번역 설명문은 copy.json과 글자 그대로 같고, 옛 문구가 없다.
//   S5 심사 노트(ASCII 규칙 포함)와 APPSTORE_SETUP.md의 예상 Q&A가 안전을 이유로 내세우지 않는다.
//   S6 웹사이트가 '비행 가능/안전 비행' 판정이나 '믿을 수 있는 계기'를 말하지 않는다.
//   S7 (리뷰 반영) 홍보 이미지·영상 생성기(screenshots/_promo*.mjs)와 옛 스크린샷 템플릿(screenshots/iphone*·watch*·promo/
//      *.html)에 'Dive Safer' 계열 슬로건·'SAFE ASCENT'·'Reliable'·'가장 믿을 수 있는 수심'이 없다 — 다시 렌더하면
//      그대로 스토어 첫 화면에 올라가는 문구라, 앱 문자열만 고쳐서는 §16을 지킨 것이 아니다.
//   S8 (리뷰 반영) 심사 자료 HTML(review-materials, EN·KO)이 REVIEW_NOTES_CLEAN.txt와 같은 논리를 쓴다.
//   S4b (리뷰 반영) APPSTORE_COPY_CLEAN.md의 로케일 제목에 적힌 글자 수가 copy.json 설명문 길이(코드 포인트)와 같다.
//
//  모두 저장소의 텍스트 파일을 읽는 소스 계약이다. 인자 없는 테스트 메서드만 둔다 — #filePath는 헬퍼에만.
//

import XCTest
@testable import DiveComputer

final class SafetyWordingContractTests: XCTestCase {

    static let locales = ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"]

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
    }

    private func raw(_ rel: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(rel), encoding: .utf8)
    }

    private func strings(_ dir: String, _ loc: String) throws -> [String: String] {
        let url = repoRoot().appendingPathComponent("\(dir)/\(loc).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], "\(dir)/\(loc) 파싱 실패")
    }

    /// 로케일별 '안전·보장·방지·보호' 어근. pl은 'synchronizacja'의 'chroni'를 빼려고 뒤돌아보기를 쓴다.
    static let guaranteeRoots: [String: String] = [
        "en": #"safe|secur|guarant|ensur|protect|prevent"#,
        "ko": #"안전|보장|방지|예방|안심"#,
        "ja": #"安全|保証|防止|安心"#,
        "zh-Hans": #"安全|保证|防止|放心"#,
        "zh-Hant": #"安全|保證|防止|放心"#,
        "de": #"sicher|garant|verhinder|schütz"#,
        "fr": #"sûr|sécur|garant|empêch|protég"#,
        "es": #"segur|garantiz|previen|proteg"#,
        "pt-BR": #"segur|garant|previn|proteg"#,
        "it": #"sicur|garant|preven|protegg"#,
        "nl": #"veilig|garand|voorkom|bescherm"#,
        "pl": #"bezpiecz|gwarant|zapobieg|(?<!syn)chroni"#,
        "ru": #"безопасн|гарант|предотвращ|защищ"#,
        "tr": #"güvenl|garanti|önle|koru"#,
    ]

    /// 번들별로 이번에 다시 쓴 키.
    static let rewordedKeys: [String: [String]] = [
        "DiveComputer": ["app.tagline", "signin.subtitle", "planner.description", "paywall.feature.cloud.desc",
                         "conservative.conservative_desc", "conservative.standard_desc", "conservative.aggressive_desc",
                         "settings.gf_explainer", "settings.watch_conservatism_footer", "log.no_fly.dan_standard",
                         "nofly.notification.clear_title", "nofly.notification.clear_body",
                         "delete_account.nofly_warning_message", "report.risk.safe", "analysis.rec.depth_oscillation",
                         "water_type.description"],
        "watch Watch App": ["conservative.conservative_desc", "conservative.standard_desc", "conservative.aggressive_desc",
                            "onboarding.ppo2.desc", "analysis.rec.depth_oscillation"],
        "NoFlyWidget": ["widget.min_wait.gallery_desc"],
        "DiveCoreComplications": ["widget.min_wait.gallery_desc"],
    ]

    /// 걷어 낸 옛 문구(로케일별). 옛 값에서 그대로 가져왔다 — 다른 키로 되살아나도 걸린다.
    static let removedPhrases: [String: [String]] = [
        "en": ["Dive Safer", "Safe Diving", "for a safe dive", "safely synced", "safety margin", "longer is safer",
               "adds safety", "actually safe", "improves safety", "ensures accurate", "shortens safe time"],
        "ko": ["더 안전하게", "안전한 다이빙", "안전 마진", "안전 여유", "기다릴수록 안전", "안전에 도움", "안전하게 동기화", "안전 시간"],
        "ja": ["もっと安全に", "安全なダイビング", "安全なダイブ", "安全マージン", "待つほど安全", "安全性が向上", "安全に同期",
               "安全時間", "実際に安全な値"],
        "zh-Hans": ["更安全地潜水", "为安全潜水", "安全余量", "越久越安全", "多等待更安全", "提升安全性", "安全同步", "安全时间",
                    "实际安全值"],
        "zh-Hant": ["更安全地潛水", "為安全潛水", "安全餘量", "安全餘裕", "越久越安全", "多等待更安全", "提升安全性", "安全同步",
                    "安全時間", "實際安全值"],
        "de": ["Sicherer tauchen", "sicheres Tauchen", "sicheren Tauchgang", "Sicherheitspuffer", "länger ist sicherer",
               "erhöht die Sicherheit", "tatsächlich sicher", "sicher synchronisiert", "sichere Zeit", "sorgt für genaue"],
        "fr": ["plus sûrement", "plonger en sécurité", "plongée sûre", "arge de sécurité", "plus long = plus sûr",
               "longtemps est plus sûr", "ajoute de la sécurité", "réellement sûr", "améliore la sécurité",
               "synchronisés en sécurité", "temps sûr", "garantit des mesures"],
        "es": ["con más seguridad", "bucear con seguridad", "inmersión segura", "argen de seguridad", "tiempo es más seguro",
               "añade seguridad", "realmente seguro", "mejora la seguridad", "sincronizados de forma segura", "tiempo seguro",
               "garantiza lecturas"],
        "pt-BR": ["com Segurança", "Mergulhos Seguros", "mergulho seguro", "argem de segurança", "tempo é mais seguro",
                  "aumenta a segurança", "realmente seguro", "sincronizados com segurança", "tempo seguro", "garante leituras"],
        "it": ["più sicuro", "immersioni sicure", "immersione sicura", "argine di sicurezza", "aumenta la sicurezza",
               "effettivamente sicuro", "migliora la sicurezza", "sincronizzati in sicurezza", "tempo sicuro",
               "garantisce letture"],
        "nl": ["Duik veiliger", "veilig duiken", "veilige duik", "veiligheidsmarge", "langer is veiliger", "wachten is veiliger",
               "werkelijk veilig", "verbetert de veiligheid", "veilig gesynchroniseerd", "veilige tijd"],
        "pl": ["Nurkuj bezpieczniej", "bezpiecznego nurkowania", "bezpieczne nurkowanie", "margines bezpieczeństwa",
               "znaczy bezpieczniej", "zwiększa bezpieczeństwo", "faktycznie bezpieczny", "poprawia bezpieczeństwo",
               "bezpiecznie zsynchronizowane", "bezpieczny czas", "zapewnia dokładne"],
        "ru": ["Ныряй безопаснее", "безопасного дайвинга", "безопасное погружение", "запас безопасности", "дольше безопаснее",
               "ожидание безопаснее", "безопасно на самом деле", "повышает безопасность", "надёжно синхронизированы",
               "безопасное время", "обеспечивает точные"],
        "tr": ["Daha Güvenli Dal", "Güvenli Dalış için", "Güvenli bir dalış", "güvenlik marjı", "o kadar güvenli",
               "beklemek daha güvenlidir", "gerçekte güvenli", "güvenliği artırır", "güvenle senkronize", "güvenli süreyi",
               "okumalarını sağlar"],
    ]

    // MARK: - S1

    func testS1_rewordedKeysCarryNoSafetyOrGuaranteeWord() throws {
        var hits: [String] = []
        var checked = 0
        for (dir, keys) in Self.rewordedKeys {
            for loc in Self.locales {
                let s = try strings(dir, loc)
                let root = try NSRegularExpression(pattern: try XCTUnwrap(Self.guaranteeRoots[loc]), options: [.caseInsensitive])
                for key in keys {
                    guard let v = s[key] else { hits.append("\(dir)/\(loc) \(key): 키 없음"); continue }
                    checked += 1
                    if root.firstMatch(in: v, range: NSRange(v.startIndex..., in: v)) != nil {
                        hits.append("\(dir)/\(loc) \(key): '\(v)'")
                    }
                }
            }
        }
        XCTAssertEqual(checked, (16 + 5 + 1 + 1) * 14, "검사한 값의 수가 줄었다 — 키 목록이나 로케일이 빠졌는지 확인")
        XCTAssertTrue(hits.isEmpty, "안전·보장 표현이 남아 있다: \(hits)")
    }

    /// S1b. 위험도 범례 1단계는 판정('SAFE')이 아니라 수준('LOW')이다 — 영어 원문이 번역 기준.
    func testS1b_riskLegendFirstStepIsALevelNotAVerdict() throws {
        let en = try strings("DiveComputer", "en")
        XCTAssertEqual(en["report.risk.safe"], "LOW")
        XCTAssertEqual(en["nofly.notification.clear_title"], "Minimum No-Fly Wait Ended")
    }

    // MARK: - S2

    func testS2_removedPhrasesDoNotComeBackUnderAnyKey() throws {
        var hits: [String] = []
        for dir in ["DiveComputer", "watch Watch App", "NoFlyWidget", "DiveCoreComplications"] {
            for loc in Self.locales {
                let text = try raw("\(dir)/\(loc).lproj/Localizable.strings")
                for p in Self.removedPhrases[loc] ?? [] where text.contains(p) { hits.append("\(dir)/\(loc): \(p)") }
                let s = try strings(dir, loc)
                if loc == "en" {
                    for (k, v) in s where v == "SAFE" { hits.append("\(dir)/en \(k) = SAFE") }
                }
            }
        }
        XCTAssertTrue(hits.isEmpty, "걷어 낸 안전 보장 문구가 되살아났다: \(hits)")
    }

    // MARK: - S3

    private func copyJSON() throws -> [String: [String: String]] {
        let data = try Data(contentsOf: repoRoot().appendingPathComponent("screenshots/asc/copy.json"))
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        return obj.mapValues { fields in fields.compactMapValues { $0 as? String } }
    }

    /// 스토어 문구에 쓰면 안 되는 표현 — 옛 문구 + 로케일 공통 판정/보장 표현.
    static let storeBanned: [String: [String]] = [
        "en": ["Dive Safer", "safer", "safely", "securely", "guarantee", "peace of mind", "safe to fly", "FLY OK",
               "risk-free", "prevents DCS", "protects you", "trusted"],
        "ko": ["더 안전", "안전하게 동기화", "안전을 보장", "보장합니다", "비행 가능", "신뢰할 수 있는"],
        "ja": ["より安全", "安全に同期", "信頼性の高い"],
        "zh-Hans": ["更安全", "安全同步", "备受信赖"],
        "zh-Hant": ["更安全", "安全同步", "備受信賴"],
        "de": ["sicherer", "Sichere Synchronisierung", "bewährten"],
        "fr": ["en toute sécurité", "Synchronisation sécurisée", "éprouvé", "Marge de sécurité"],
        "es": ["y segura", "de forma segura", "el fiable modelo"],
        "pt-BR": ["inteligência e segurança", "Sincronização segura", "confiável"],
        "it": ["e sicuro", "in modo sicuro", "collaudato"],
        "nl": ["veiliger", "veilig met", "beproefde"],
        "pl": ["bezpieczniej", "Bezpieczna synchronizacja", "sprawdzonym"],
        "ru": ["безопаснее", "Безопасная синхронизация", "проверенная"],
        "tr": ["daha güvenli", "güvenli şekilde", "Güvenilir"],
    ]

    /// 40 m 스쿠버 지원 주장(§15: 전체 수심 권한을 받기 전에는 광고하지 않는다).
    static let depthClaim = #"\b(40|130)\s?(m|м|ft|metr\w*|meter\w*|mètres|metros|metri)\b|\b40\s?미터"#

    func testS3_storeCopyMakesNoSafetyGuaranteeOrFortyMetreClaim() throws {
        let copy = try copyJSON()
        XCTAssertEqual(Set(copy.keys), Set(Self.locales), "copy.json 로케일이 바뀌었다")
        let depth = try NSRegularExpression(pattern: Self.depthClaim, options: [.caseInsensitive])
        var hits: [String] = []
        var fields = 0
        for loc in Self.locales {
            for (field, value) in try XCTUnwrap(copy[loc]) {
                fields += 1
                for b in Self.storeBanned[loc] ?? [] where value.contains(b) { hits.append("\(loc).\(field): \(b)") }
                if depth.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil {
                    hits.append("\(loc).\(field): 40 m 지원 주장")
                }
            }
        }
        XCTAssertGreaterThanOrEqual(fields, 30, "copy.json에서 읽은 필드가 너무 적다")
        XCTAssertTrue(hits.isEmpty, "스토어 문구에 안전 보장/40 m 주장이 있다: \(hits)")
    }

    // MARK: - S4

    func testS4_cleanCopyMatchesCopyJSONAndDropsTheOldPhrases() throws {
        let copy = try copyJSON()
        let clean = try raw("APPSTORE_COPY_CLEAN.md")
        var drift: [String] = []
        for loc in Self.locales where loc != "ko" && loc != "en" {
            let desc = try XCTUnwrap(copy[loc]?["desc"], "\(loc) desc 없음")
            if !clean.contains(desc) { drift.append(loc) }
        }
        XCTAssertTrue(drift.isEmpty, "APPSTORE_COPY_CLEAN.md의 설명문이 copy.json과 다르다: \(drift)")
        var hits: [String] = []
        for loc in Self.locales where loc != "en" && loc != "ko" {
            for b in Self.storeBanned[loc] ?? [] where clean.contains(b) { hits.append("\(loc): \(b)") }
        }
        for b in ["비행 가능 시각", "더 안전한 기본 보수도", "기기에 안전하게 저장"] where clean.contains(b) { hits.append("ko: \(b)") }
        XCTAssertTrue(hits.isEmpty, "APPSTORE_COPY_CLEAN.md에 옛 안전 보장 문구가 남아 있다: \(hits)")
    }

    /// S4b. 로케일 제목의 '·  N자'는 바로 아래 설명문의 길이다 — 문구를 고치고 숫자를 그대로 두면 다음 편집자가
    ///   4000자 한도까지 남은 여유를 잘못 읽는다. 숫자는 코드 포인트 수(파이썬 len과 같은 규칙)다.
    func testS4b_cleanCopyHeadingCountsMatchTheDescriptions() throws {
        let copy = try copyJSON()
        let clean = try raw("APPSTORE_COPY_CLEAN.md")
        let countRe = try NSRegularExpression(pattern: #"·\s+(\d+)자\s*$"#)
        var wrong: [String] = []
        var checked = 0
        for loc in Self.locales where loc != "ko" && loc != "en" {
            let desc = try XCTUnwrap(copy[loc]?["desc"], "\(loc) desc 없음")
            guard let at = clean.range(of: desc) else { wrong.append("\(loc): 설명문 없음"); continue }
            guard let h = clean.range(of: "\n### ", options: .backwards, range: clean.startIndex..<at.lowerBound) else {
                wrong.append("\(loc): 제목 없음"); continue
            }
            let lineEnd = clean[h.upperBound...].firstIndex(of: "\n") ?? clean.endIndex
            let heading = String(clean[h.upperBound..<lineEnd])
            guard let m = countRe.firstMatch(in: heading, range: NSRange(heading.startIndex..., in: heading)),
                  let r = Range(m.range(at: 1), in: heading), let n = Int(heading[r]) else {
                wrong.append("\(loc): 제목에 글자 수 없음 '\(heading)'"); continue
            }
            checked += 1
            if n != desc.unicodeScalars.count { wrong.append("\(loc): 제목 \(n)자 ≠ 설명문 \(desc.unicodeScalars.count)자") }
        }
        XCTAssertEqual(checked, 12, "12개 번역 설명문의 제목을 모두 찾지 못했다")
        XCTAssertTrue(wrong.isEmpty, "APPSTORE_COPY_CLEAN.md 제목의 글자 수가 설명문과 다르다: \(wrong)")
    }

    // MARK: - S5

    func testS5_reviewNotesStayASCIIAndDoNotArgueFromSafety() throws {
        let notes = try raw("REVIEW_NOTES_CLEAN.txt")
        let nonASCII = notes.unicodeScalars.filter { $0.value >= 128 }
        XCTAssertTrue(nonASCII.isEmpty, "REVIEW_NOTES_CLEAN.txt에 비ASCII 문자가 있다: \(nonASCII.prefix(5).map { String($0) })")
        for b in ["interconnected for safety", "would be dangerous"] {
            XCTAssertFalse(notes.contains(b), "심사 노트가 안전을 이유로 든다: \(b)")
        }
        XCTAssertTrue(notes.contains("it does not guarantee\ndiving safety"), "심사 노트에서 안전 비보장 문장이 빠졌다")
        // App Store Connect에 붙여 넣는 압축본도 같은 규칙이다.
        let asc = try raw("screenshots/asc/review_notes.txt")
        XCTAssertTrue(asc.unicodeScalars.allSatisfy { $0.value < 128 }, "screenshots/asc/review_notes.txt에 비ASCII 문자가 있다")
        for b in ["interconnected for safety", "would be dangerous", "safe to fly", "safer", "safely", "trusted", "reliable"] {
            XCTAssertFalse(asc.lowercased().contains(b), "ASC 심사 노트가 안전을 내세운다: \(b)")
        }
        let setup = try raw("APPSTORE_SETUP.md")
        XCTAssertFalse(setup.contains("부분 제한은 안전상 위험합니다"), "APPSTORE_SETUP.md 예상 Q&A가 안전을 이유로 든다")
    }

    // MARK: - S6

    func testS6_websiteMakesNoFlightVerdictOrTrustClaim() throws {
        let banned = ["FLIGHT SAFE", ">FLY AT<", "FLY OK", "‘비행 가능’", "divers can trust", "신뢰할 수 있는 계기",
                      "it is safer", "분리되는 게 안전", "Key safety contracts", "핵심 안전 계약"]
        var hits: [String] = []
        for page in ["website/index.html", "website/products/divecore.html", "website/support.html"] {
            let t = try raw(page)
            for b in banned where t.contains(b) { hits.append("\(page): \(b)") }
        }
        XCTAssertTrue(hits.isEmpty, "웹사이트에 비행 판정·신뢰 주장이 남아 있다: \(hits)")
        // 목업은 앱과 같은 '최소 대기' 표현을 쓴다.
        let product = try raw("website/products/divecore.html")
        XCTAssertTrue(product.contains("<div class=\"nofly-tflabel\">MIN. WAIT ENDS IN</div>"))
        XCTAssertTrue(product.contains("<div class=\"cell-label\">MIN. WAIT ENDS</div>"))
    }

    // MARK: - S7 (리뷰 반영)

    /// 홍보 이미지·영상 생성기와 옛 스크린샷 템플릿에 쓰면 안 되는 문구. 첫 묶음은 히어로 슬로건의 옛 둘째 줄(14개 로케일),
    ///   둘째 묶음은 판정·보장·신뢰 표현이다. 대소문자는 가리지 않는다(`Veiliger duiken`, `Daha güvenli dal`처럼 문장 첫 글자가
    ///   대문자인 슬로건이 S3의 스토어 목록을 빠져나갔다). '안전 정지'·'Safety stop'·'Sicherheitsstopp' 같은 용어는 걸리지 않는다.
    static let promoBanned: [String] = [
        "Dive Safer", "더 안전하게", "より安全に", "更安全", "Sicherer tauchen", "Bucea seguro", "Plongez sûr",
        "Immergiti sicuro", "Veiliger duiken", "Nurkuj bezpieczniej", "Mergulhe seguro", "Ныряй безопаснее", "Daha güvenli dal",
        "safer", "safely", "SAFE ASCENT", "안전한 상승", "안전하게", "reliable", "trusted", "신뢰할 수 있", "믿을 수 있는",
        "安全に浮上", "安全上升", "guarantee", "보장", "FLY OK", "safe to fly", "비행 가능", ">SAFE<",
    ]

    /// 주석을 걷어 낸 본문 — 스크립트 주석이 옛 문구를 인용해도(왜 뺐는지 적어 둔 기록) 검사가 흐려지지 않게 한다.
    ///   `//` 주석 줄을 먼저 지운다(`// 출력: …/*.png` 같은 줄의 `/*`가 블록 주석으로 읽히지 않게). HTML은 `<!-- -->`와 CSS `/* */`도 지운다.
    private func promoCode(_ rel: String) throws -> String {
        var t = try raw(rel).split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            .joined(separator: "\n")
        if rel.hasSuffix(".html") {
            for pattern in [#"<!--[\s\S]*?-->"#, #"/\*[\s\S]*?\*/"#] {
                t = t.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
            }
        }
        return t
    }

    private func promoSources() throws -> [String] {
        let fm = FileManager.default
        let dir = repoRoot().appendingPathComponent("screenshots")
        let top = try fm.contentsOfDirectory(atPath: dir.path)
        var files = top.filter { $0.hasPrefix("_promo") && $0.hasSuffix(".mjs") }.map { "screenshots/\($0)" }
        for sub in top where sub.hasPrefix("iphone") || sub.hasPrefix("watch") || sub.hasPrefix("promo") {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.appendingPathComponent(sub).path, isDirectory: &isDir), isDir.boolValue else { continue }
            let html = try fm.contentsOfDirectory(atPath: dir.appendingPathComponent(sub).path).filter { $0.hasSuffix(".html") }
            files += html.map { "screenshots/\(sub)/\($0)" }
        }
        return files.sorted()
    }

    func testS7_promoGeneratorsAndScreenshotTemplatesCarryNoSafetySlogan() throws {
        let files = try promoSources()
        // 아무것도 찾지 못해 통과하는 일이 없게 — 현재 스토어 세트·영상·IAP 심사 스크린샷의 원본이 반드시 들어 있어야 한다.
        for must in ["screenshots/_promo_v2.mjs", "screenshots/_promo_video_bg.mjs", "screenshots/_promo_images.mjs",
                     "screenshots/_promo4.mjs", "screenshots/iphone-en/0-paywall.html", "screenshots/iphone/1-hero.html"] {
            XCTAssertTrue(files.contains(must), "검사 대상에서 빠졌다: \(must)")
        }
        XCTAssertGreaterThanOrEqual(files.filter { $0.hasSuffix(".mjs") }.count, 5, "홍보 생성기를 거의 찾지 못했다")
        XCTAssertGreaterThanOrEqual(files.filter { $0.hasSuffix(".html") }.count, 30, "스크린샷 템플릿을 거의 찾지 못했다")
        var hits: [String] = []
        for f in files {
            let t = try promoCode(f)
            for b in Self.promoBanned where t.range(of: b, options: .caseInsensitive) != nil { hits.append("\(f): \(b)") }
        }
        XCTAssertTrue(hits.isEmpty, "홍보 이미지·영상 원본에 안전 보장/신뢰 문구가 있다: \(hits)")
    }

    /// S7b. 히어로 슬로건은 앱의 app.tagline과 같은 뜻 하나만 남긴다 — 둘째 줄을 다른 보장 문구로 채우지 않는다.
    func testS7b_heroSloganKeepsOnlyTheSmarterHalf() throws {
        for f in ["screenshots/_promo_v2.mjs", "screenshots/_promo_images.mjs"] {
            let t = try promoCode(f)
            XCTAssertTrue(t.contains("en: { hero:['Dive<br>Smarter.',"), "\(f): en 히어로가 'Dive Smarter.' 한 문장이 아니다")
            XCTAssertTrue(t.contains("ko: { hero:['더 똑똑한<br>다이빙.',"), "\(f): ko 히어로가 바뀌었다")
        }
        let video = try promoCode("screenshots/_promo_video_bg.mjs")
        XCTAssertTrue(video.contains("title: 'Dive<br>Smarter.'"), "홍보 영상 en 제목이 'Dive Smarter.' 한 문장이 아니다")
    }

    // MARK: - S8 (리뷰 반영)

    func testS8_reviewMaterialsMatchTheCleanReviewNotes() throws {
        let en = try raw("review-materials/DiveCore-Review-Notes.html")
        let ko = try raw("review-materials/DiveCore-심사안내-한국어.html")
        XCTAssertFalse(en.contains("interconnected for safety"), "영문 심사 자료가 안전을 이유로 든다")
        XCTAssertFalse(en.contains("more dangerous than no app"), "영문 심사 자료가 '앱이 없는 것보다 위험'을 쓴다")
        XCTAssertTrue(en.contains("it does not\nguarantee diving safety"), "영문 심사 자료에 안전 비보장 문장이 없다")
        XCTAssertFalse(ko.contains("안전을 위해 상호 연동"), "한국어 심사 자료가 안전을 이유로 든다")
        XCTAssertTrue(ko.contains("다이빙 안전을 보장하지 않습니다"), "한국어 심사 자료에 안전 비보장 문장이 없다")
    }
}
