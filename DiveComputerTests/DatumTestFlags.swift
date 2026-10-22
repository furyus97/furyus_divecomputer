//
//  DatumTestFlags.swift
//  DiveComputerTests
//
//  2.2 on/final (오너 추가 결정 3·5, 2026-09-28): Datum 화면별 플래그는 Release ON이고 DEBUG 기본값도 ON이다(출시본과 같다).
//  그래서 끈 경로(레거시)의 패리티 테스트는 테스트 프로세스의 기본값으로는 더 이상 실행되지 않는다 — 한 테스트 동안 한 화면만
//  DEBUG 전용 `UIRenewal.datumTestOverride`로 강제하고, 끝나면 이전 값으로 되돌린다. 런치 인자(-uirLegacy · -uirDatumOff)는
//  테스트 호스트에서 바꿀 수 없어서 이 길을 따로 둔다. 테스트는 메인 액터(타깃 기본 격리)에서 돈다.
//

import XCTest
@testable import DiveComputer

extension XCTestCase {
    /// `screen` 플래그를 `on`으로 강제한 채 `body`를 실행한다 — 끈 경로 패리티(`on: false`)가 쓴다.
    func withDatumScreen<T>(_ screen: UIRenewal.DatumScreen, on: Bool, _ body: () throws -> T) rethrows -> T {
        let previous = UIRenewal.datumTestOverride[screen]
        UIRenewal.datumTestOverride[screen] = on
        defer { UIRenewal.datumTestOverride[screen] = previous }
        return try body()
    }
}
