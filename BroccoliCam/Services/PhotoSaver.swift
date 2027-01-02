import Foundation
import Photos

enum PhotoSaveError: LocalizedError {
    case denied
    case unknown

    var errorDescription: String? {
        switch self {
        case .denied: return L("沒有照片圖庫的權限。請到「設定」開啟「加入照片」權限。")
        case .unknown: return L("儲存失敗，請再試一次。")
        }
    }
}

enum PhotoSaver {
    /// 存一張圖（封面，JPEG 或 PNG 的資料）。一樣只要「加入照片」權限，completion 在主執行緒回呼。
    static func save(imageData data: Data, completion: @escaping (Result<Void, Error>) -> Void) {
        #if targetEnvironment(simulator)
        // 測試用：跟存影片一樣看 debugPhotoResult。
        if let fake = UserDefaults.standard.string(forKey: "debugPhotoResult"), fake == "ok" || fake == "denied" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(fake == "ok" ? .success(()) : .failure(PhotoSaveError.denied))
            }
            return
        }
        #endif
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(.failure(PhotoSaveError.denied)) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }, completionHandler: { ok, error in
                DispatchQueue.main.async {
                    if ok {
                        completion(.success(()))
                    } else {
                        completion(.failure(error ?? PhotoSaveError.unknown))
                    }
                }
            })
        }
    }

    /// 只要求「加入照片」權限。completion 在主執行緒回呼。
    static func save(videoAt url: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        #if targetEnvironment(simulator)
        // 測試用（只在模擬器版）：debugPhotoResult 設 ok 就當存好了、denied 就當沒權限，不碰照片圖庫、不跳權限視窗。
        // CI 的畫面截圖測試用（匯出好了、存不進照片）。
        if let fake = UserDefaults.standard.string(forKey: "debugPhotoResult"), fake == "ok" || fake == "denied" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                completion(fake == "ok" ? .success(()) : .failure(PhotoSaveError.denied))
            }
            return
        }
        #endif
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { completion(.failure(PhotoSaveError.denied)) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }, completionHandler: { ok, error in
                DispatchQueue.main.async {
                    if ok {
                        completion(.success(()))
                    } else {
                        completion(.failure(error ?? PhotoSaveError.unknown))
                    }
                }
            })
        }
    }
}
