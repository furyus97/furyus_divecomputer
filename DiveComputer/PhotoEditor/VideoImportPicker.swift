//
//  VideoImportPicker.swift
//  DiveComputer
//
//  DiveCore Studio — 영상 선택 피커
//  PHPickerViewController 래퍼 (영상 전용)
//

#if os(iOS)

import SwiftUI
import PhotosUI

/// v2.1 (2026-09-22, 전체 점검): 영상 불러오기 실패의 종류 — 사용자에게 할 일이 다르다.
enum VideoImportFailure: Equatable {
    /// 보관함에서 파일을 받지 못했다(아이클라우드 원본 내려받기 실패 등).
    case load
    /// 받은 파일을 앱 임시 폴더로 복사하지 못했다(저장 공간 부족 등).
    case copy

    var messageKey: String {
        switch self {
        case .load: return "studio.import_failed_video_load"
        case .copy: return "studio.import_failed_video"
        }
    }
}

struct VideoImportPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    /// v2.1: 영상을 고른 직후(불러오기 시작) — 시트는 이미 닫혀 있어 호출부가 진행 표시를 켠다.
    var onLoadStarted: () -> Void
    var onVideoSelected: (URL) -> Void
    /// v2.1: 불러오기·복사 실패 — 호출부가 알린다.
    var onFailure: (VideoImportFailure) -> Void

    init(
        isPresented: Binding<Bool>,
        onLoadStarted: @escaping () -> Void = {},
        onVideoSelected: @escaping (URL) -> Void,
        onFailure: @escaping (VideoImportFailure) -> Void = { _ in }
    ) {
        self._isPresented = isPresented
        self.onLoadStarted = onLoadStarted
        self.onVideoSelected = onVideoSelected
        self.onFailure = onFailure
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .videos
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current

        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: VideoImportPicker

        init(parent: VideoImportPicker) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.isPresented = false

            guard let result = results.first else { return }
            let provider = result.itemProvider

            // v2.1 (2026-09-22, 전체 점검): 시트가 닫힌 뒤 긴 아이클라우드 내려받기 동안 아무 표시도 없었고,
            //   실패(내려받기·복사)는 dlog에만 남아 사용자는 '아무 일도 없었다'고 읽었다(사진 피커는 v2.0.1에서 실패를 센다).
            //   이제 시작·실패를 호출부에 알린다. 형식이 영상이 아닌 경우도 조용히 끝내지 않는다.
            guard provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) else {
                parent.onFailure(.load)
                return
            }
            parent.onLoadStarted()

            // 영상 파일 로드
            // v2.1: 코디네이터를 **강하게** 잡는다. 시트가 닫힌 뒤라 SwiftUI가 코디네이터를 놓으면 [weak self]는 nil이 돼
            //   성공한 복사본조차 버려지고 임시 파일이 남았다. 콜백이 끝나면 참조도 풀린다.
            provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, error in
                guard let url = url else {
                    dlog("❌ VideoImportPicker: Failed to load video — \(error?.localizedDescription ?? "unknown")")
                    DispatchQueue.main.async {
                        self.parent.onFailure(.load)
                    }
                    return
                }
                // 임시 파일을 앱 temp 디렉토리로 복사 (provider가 제공한 URL은 곧 삭제됨)
                let tempDir = FileManager.default.temporaryDirectory
                let tempURL = tempDir.appendingPathComponent(UUID().uuidString + ".mp4")
                do {
                    try FileManager.default.copyItem(at: url, to: tempURL)
                    DispatchQueue.main.async {
                        self.parent.onVideoSelected(tempURL)
                    }
                } catch {
                    dlog("❌ VideoImportPicker: Copy failed — \(error)")
                    try? FileManager.default.removeItem(at: tempURL)   // 부분 복사본(멀티-GB 가능) 정리
                    DispatchQueue.main.async {
                        self.parent.onFailure(.copy)
                    }
                }
            }
        }
    }
}

#endif
