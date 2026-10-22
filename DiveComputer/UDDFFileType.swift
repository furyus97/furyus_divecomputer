//
//  UDDFFileType.swift
//  DiveComputer (iPhone)
//
//  v2.2 (io lane, 오너 결정 2026-09-27 §9): `.uddf` 파일 형식의 **단일 권위** — 확장자·MIME·UTType·Info.plist 선언이
//  여기 한 곳의 상수와 같아야 한다(UDDFFileTypeTests가 빌드된 앱의 Info.plist와 이 상수를 대조한다).
//
//  식별자 — UDDF에는 등록된 UTI도 IANA에 등록된 미디어 형식도 없다. UDDF 3.2.3 문서가 정하는 것은
//    "An UDDF file is designated by the ending '.uddf'" 한 줄뿐이고, Subsurface-mobile의 iOS Info.plist도 형식을
//    선언하지 않는다(2026-09-27 확인). 형식의 주인이 이 앱이 아니므로 UTExportedTypeDeclarations가 아니라
//    **UTImportedTypeDeclarations**로 선언하고, 식별자는 형식 홈페이지(uddf.org)의 역DNS `org.uddf.uddf`다.
//    다른 앱이 같은 확장자를 다른 식별자로 선언하면 시스템이 그쪽 형식을 돌려줄 수 있다 — 그래서 URL 판정은
//    식별자가 아니라 **확장자**로 한다(`isUDDF`), 가져오기 선택기는 두 형식을 모두 받는다(`importableContentTypes`).
//  MIME — 등록된 형식이 없어 비공식 `application/x-uddf`를 태그로 둔다(x- 형식은 등록을 주장하지 않는다).
//    `application/xml`은 태그로 쓰지 않는다 — 그러면 모든 XML이 UDDF로 둔갑한다. UDDF가 XML이라는 사실은
//    UTTypeConformsTo(public.xml)가 말한다.
//

#if os(iOS)
import Foundation
import UniformTypeIdentifiers

nonisolated enum UDDFFileType {
    /// UTImportedTypeDeclarations의 UTTypeIdentifier.
    static let identifier = "org.uddf.uddf"
    /// public.filename-extension — 소문자, 점 없이.
    static let fileExtension = "uddf"
    /// public.mime-type — 비공식(등록된 형식 없음).
    static let mimeType = "application/x-uddf"
    /// UTTypeConformsTo — UDDF는 XML 문서다.
    static let conformsTo = "public.xml"
    /// UTTypeDescription — 형식의 고유 이름이라 번역하지 않는다.
    static let typeDescription = "Universal Dive Data Format"
    /// UTTypeReferenceURL.
    static let referenceURL = "https://www.uddf.org"
    /// CFBundleDocumentTypes의 CFBundleTypeName.
    static let documentTypeName = "UDDF"

    /// Info.plist에 선언한 형식(이 앱이 쓰지만 소유하지 않는 형식).
    static var declaredType: UTType { UTType(importedAs: identifier, conformingTo: .xml) }

    /// 가져오기 선택기의 허용 형식. 선언한 형식, 확장자에서 시스템이 고른 형식(다른 앱의 선언이 이길 때),
    /// 그리고 동적 형식을 Files가 다르게 해석하는 제공자를 위해 .xml·.data — 내용이 UDDF가 아니면 파서가 쉬운 말로 거절한다.
    static var importableContentTypes: [UTType] {
        var types: [UTType] = [declaredType]
        if let byExtension = UTType(filenameExtension: fileExtension, conformingTo: .xml), !types.contains(byExtension) {
            types.append(byExtension)
        }
        types.append(.xml)
        types.append(.data)
        return types
    }

    /// 파일 앱·공유 시트·AirDrop이 넘긴 URL이 UDDF 파일인가 — 확장자로 판정한다(대소문자 무시).
    /// 위젯 딥링크(divecore://…) 같은 파일이 아닌 URL은 false.
    static func isUDDF(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == fileExtension
    }

    /// 이 파일 이름이 UDDF 확장자인가(내보내기 파일 이름 검사용).
    static func hasUDDFExtension(_ fileName: String) -> Bool {
        (fileName as NSString).pathExtension.lowercased() == fileExtension
    }

    /// 시스템이 이 앱의 `Documents/Inbox`에 복사해 준 사본인가. 제자리 열기(LSSupportsOpeningDocumentsInPlace)를
    /// 지원해도 메일 첨부처럼 파일 제공자 밖에서 온 파일은 Inbox 사본으로 온다 — 가져온 뒤 지우지 않으면 쌓인다.
    /// 원본(파일 앱의 제자리 파일)은 절대 지우지 않는다: 이 앱 컨테이너의 Inbox 안에 있을 때만 true.
    static func isInboxCopy(_ url: URL, documentsDirectory: URL?) -> Bool {
        guard url.isFileURL, let documentsDirectory else { return false }
        let inbox = documentsDirectory.appendingPathComponent("Inbox", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath().path
        let parent = url.standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent().path
        return parent == inbox
    }

    static func defaultDocumentsDirectory() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
    }

    /// Inbox 사본이면 지운다(실패는 무시 — 다음 실행에서 시스템이 정리할 수도 있고, 가져오기 결과와 무관하다).
    static func removeIfInboxCopy(_ url: URL, documentsDirectory: URL? = defaultDocumentsDirectory()) {
        guard isInboxCopy(url, documentsDirectory: documentsDirectory) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
#endif
