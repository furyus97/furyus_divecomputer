//
//  PhotoImportPicker.swift
//  DiveComputer
//
//  DiveCore Studio — PHPickerViewController 래퍼
//  멀티 셀렉트 지원, UIImage 배열 반환
//

#if os(iOS)

import SwiftUI
import PhotosUI

struct PhotoImportPicker: UIViewControllerRepresentable {
    @Binding var isPresented: Bool
    let selectionLimit: Int
    /// (불러온 이미지, **불러오지 못한 장수**) — 실패를 조용히 버리지 않는다.
    let onImport: ([UIImage], Int) -> Void

    init(isPresented: Binding<Bool>, selectionLimit: Int = 10, onImport: @escaping ([UIImage], Int) -> Void) {
        self._isPresented = isPresented
        self.selectionLimit = selectionLimit
        self.onImport = onImport
    }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.selectionLimit = selectionLimit
        config.filter = .images
        config.preferredAssetRepresentationMode = .current

        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoImportPicker

        init(parent: PhotoImportPicker) {
            self.parent = parent
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.isPresented = false

            guard !results.isEmpty else { return }

            let itemProviders = results.map(\.itemProvider)
            // loadObject 콜백은 임의의 큐에서 동시 실행될 수 있어 append를 락으로 직렬화
            var images: [UIImage] = []
            // v2.0.1 (감사 3라운드): 불러오지 못한 장수를 센다. 종전에는 canLoadObject 실패와
            //   object == nil(아이클라우드 원본 내려받기 실패 등)이 조용히 continue돼, 10장을 고르고
            //   7장만 들어와도 아무 안내가 없었다. 저장 실패만 세던 기존 알럿과 같은 채널로 합친다.
            var failedLoads = 0
            let lock = NSLock()
            let group = DispatchGroup()

            for provider in itemProviders {
                guard provider.canLoadObject(ofClass: UIImage.self) else {
                    lock.lock(); failedLoads += 1; lock.unlock()
                    continue
                }
                group.enter()
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    lock.lock()
                    if let image = object as? UIImage { images.append(image) } else { failedLoads += 1 }
                    lock.unlock()
                    group.leave()
                }
            }

            group.notify(queue: .main) { [weak self] in
                self?.parent.onImport(images, failedLoads)
            }
        }
    }
}
#endif
