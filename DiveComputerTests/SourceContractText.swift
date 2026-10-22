//
//  SourceContractText.swift
//  DiveComputerTests
//
//  소스 계약 테스트가 비교할 '코드만'의 텍스트. 문자열 리터럴 밖의 `//` 주석을 줄 끝까지 지운다(줄 전체 주석과 줄 끝 주석 모두).
//  줄 전체 주석만 지우면, 고정한 문장을 줄 끝 주석으로 붙여 둔 변이가 계약을 통과한다
//  (예: `let freshnessStamp = now // let freshnessStamp = DepthAvailabilityPolicy.hkFreshnessStamp(...)`).
//  검사하는 소스에 블록 주석(/* */)은 쓰지 않는다 — WorkoutStartupWiringContractTests가 그것을 따로 확인한다.
//  워치 테스트 타깃의 같은 이름 파일과 본문이 같다(두 테스트 타깃은 소스를 공유하지 않는다).
//

import Foundation

enum SourceContractText {

    // 주석을 지우고 공백(줄바꿈 포함)을 한 칸으로 접는다.
    static func compact(_ s: String) -> String {
        stripComments(s)
            .components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    // 줄 구조는 두고 주석만 지운다.
    static func stripComments(_ s: String) -> String {
        s.split(separator: "\n", omittingEmptySubsequences: false)
            .map { stripLineComment(String($0)) }
            .joined(separator: "\n")
    }

    // 한 줄에서 문자열 리터럴 밖의 첫 `//`부터 줄 끝까지 지운다. 따옴표는 이스케이프(`\"`)를 건너뛰며 짝을 센다.
    static func stripLineComment(_ line: String) -> String {
        var inString = false
        var escaped = false
        var previousWasSlash = false
        var index = line.startIndex
        while index < line.endIndex {
            let c = line[index]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
                previousWasSlash = false
            } else if c == "\"" {
                inString = true
                previousWasSlash = false
            } else if c == "/" {
                if previousWasSlash { return String(line[..<line.index(before: index)]) }
                previousWasSlash = true
            } else {
                previousWasSlash = false
            }
            index = line.index(after: index)
        }
        return line
    }
}
