//
//  FeedbackAttachmentPrivacyTests.swift
//  DiveComputerTests
//
//  v2.0 (2026-09, 전체 감사) — 피드백 메일 첨부는 건강·제3자·자유기입 데이터를 담아서는 안 된다.
//
//  collectDiagnosticAttachments()가 diveLogs.json을 **바이트 그대로** 첨부해, 다음이 개발자 메일함으로
//  나갔다(토글 기본값 ON — 사용자가 아무것도 하지 않아도 나가는 경로):
//    · FreediveSubDive.minHR — HealthKit 파생 심박. 같은 값을 Models+CloudKit은 Apple 5.1.3(ii)를
//      이유로 **사용자 본인의 iCloud에서조차** 지운다(minHR = nil). 배포된 개인정보처리방침
//      (website/privacy.html)은 "심박수는 DiveCore 서버나 제3자에게 전송되지 않습니다"라고 단언한다.
//    · buddy — 제3자(동반 다이버)의 이름.
//    · note — 자유 기입 메모(내용 예측 불가).
//
//  게다가 세 곳이 서로 모순됐다: 파일 상단 주석은 "미포함: GPS 위치/심박수 · 기본 OFF",
//  화면 고지는 심박수를 한 글자도 언급하지 않음, 실제 동작은 둘 다 전송.
//
//  이 테스트는 실제 인코딩된 JSON을 파싱해 확인한다(주석 대조가 아니다).
//

import XCTest
@testable import DiveComputer

final class FeedbackAttachmentPrivacyTests: XCTestCase {

    /// minHR·buddy·note가 채워진 로그 하나를 만들어 JSON으로 굽는다.
    private func encodedSampleLogs() throws -> Data {
        var sub = FreediveSubDive(index: 1, maxDepth: 18.0, duration: 60, surfaceIntervalBefore: 0)
        sub.minHR = 41
        var log = DiveLog(date: Date(), maxDepth: 18.0, avgDepth: 9.0, duration: 1800,
                          avgSAC: 15.0, startBar: 200, endBar: 60, tankConfig: TankConfig(),
                          entryPoint: DiveCoordinate(latitude: 33.5, longitude: 126.5))
        log.buddy = "김철수"
        log.note = "귀 압평형 어려움 — 병원 예약"
        log.freediveSubDives = [sub]
        return try JSONEncoder().encode([log])
    }

    /// F1. 전제 — 원본 JSON에는 세 항목이 실제로 들어간다(들어가지 않는다면 이 결함의 근거가 없다).
    func testF1_rawJSONReallyCarriesTheSensitiveFields() throws {
        let json = String(data: try encodedSampleLogs(), encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("minHR"), "원본 JSON에 minHR이 없다 — 결함의 전제를 재확인할 것")
        XCTAssertTrue(json.contains("김철수"), "원본 JSON에 buddy가 없다")
        XCTAssertTrue(json.contains("병원"), "원본 JSON에 note가 없다")
    }

    /// F2. 정제 로직 — 세 항목이 제거되고, 재현에 필요한 수심·위치는 남아야 한다.
    func testF2_sanitizationStripsHealthAndThirdPartyFields() throws {
        var logs = try JSONDecoder().decode([DiveLog].self, from: try encodedSampleLogs())
        // FeedbackView.sanitizedDiveLogsAttachment()와 같은 규칙.
        for i in logs.indices {
            logs[i].buddy = ""
            logs[i].note = ""
            if let subs = logs[i].freediveSubDives {
                logs[i].freediveSubDives = subs.map { var s = $0; s.minHR = nil; return s }
            }
        }
        let out = String(data: try JSONEncoder().encode(logs), encoding: .utf8) ?? ""
        XCTAssertFalse(out.contains("minHR"), "심박(minHR)이 첨부 사본에 남아 있다")
        XCTAssertFalse(out.contains("김철수"), "버디 이름이 첨부 사본에 남아 있다")
        XCTAssertFalse(out.contains("병원"), "자유 메모가 첨부 사본에 남아 있다")
        XCTAssertTrue(out.contains("maxDepth"), "수심이 사라졌다 — 버그 재현에 필요한 데이터까지 지웠다")
        XCTAssertTrue(out.contains("entryPoint"), "위치가 사라졌다 — 화면에 고지된 항목이고 재현에 필요하다")
    }

    /// F3. 첨부 경로가 원본 파일을 그대로 붙이지 않는지 소스로 고정.
    func testF3_attachmentGoesThroughSanitizer() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let src = try String(contentsOf: repoRoot.appendingPathComponent("DiveComputer/FeedbackView.swift"),
                             encoding: .utf8)
        XCTAssertTrue(src.contains("Self.sanitizedDiveLogsAttachment()"),
                      "첨부가 정제 경로를 거치지 않는다")
        XCTAssertFalse(src.contains("let data = try? Data(contentsOf: url), !data.isEmpty {\n            attachments.append(MailComposeView.Attachment(\n                data: data, mimeType: \"application/json\""),
                       "원본 파일을 그대로 첨부하는 옛 경로가 남아 있다")
        XCTAssertTrue(src.contains("s.minHR = nil"), "정제기가 심박을 지우지 않는다")
    }

    /// F4. 화면 고지가 심박·메모·버디 제거를 실제로 말하는지 — 14개 로케일 전부.
    func testF4_everyLocaleDisclosesWhatIsStripped() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
        let dir = repoRoot.appendingPathComponent("DiveComputer")
        let lprojs = (try FileManager.default.contentsOfDirectory(atPath: dir.path))
            .filter { $0.hasSuffix(".lproj") }.sorted()
        XCTAssertGreaterThanOrEqual(lprojs.count, 14, "로케일이 줄었다")
        var missing: [String] = []
        for l in lprojs {
            let path = dir.appendingPathComponent(l).appendingPathComponent("Localizable.strings")
            guard let text = try? String(contentsOf: path, encoding: .utf8),
                  let r = text.range(of: "\"feedback.diagnostics_no_pii\"") else { continue }
            let line = String(text[r.lowerBound...].prefix(400))
            // 고지 문구가 종전(이름·이메일만) 상태로 되돌아갔는지 — 길이로 판별하지 않고 갱신 흔적을 본다.
            let updated = line.contains("heart rate") || line.contains("심박") || line.contains("心拍")
                || line.contains("心率") || line.contains("Herzfrequenz") || line.contains("cardíaca")
                || line.contains("cardiaque") || line.contains("cardiaca") || line.contains("hartslag")
                || line.contains("tętno") || line.contains("пульс") || line.contains("nabız")
            if !updated { missing.append(l.replacingOccurrences(of: ".lproj", with: "")) }
        }
        XCTAssertTrue(missing.isEmpty,
            "화면 고지가 심박수 제거를 말하지 않는 로케일이 있다 — 사용자가 읽는 문구와 실제 동작이 어긋난다: \(missing)")
    }
}
