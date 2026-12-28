import Foundation
import Photos
import ImageIO
import UIKit

enum PhotoCollector {
    static func collect(
        days: Int,
        metadataLimit: Int = 120,
        exifLimit: Int = 30,
        includeThumbnails: Bool = false,
        thumbnailLimit: Int = 12
    ) async -> [String: Any] {
        let authStatus: PHAuthorizationStatus = await withCheckedContinuation { (continuation: CheckedContinuation<PHAuthorizationStatus, Never>) in
            let guardFlag = ResumeGuard()
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                if guardFlag.claim() {
                    continuation.resume(returning: status)
                }
            }
        }

        switch authStatus {
        case .authorized, .limited:
            break
        default:
            return ["error": "相册未授权（状态 \(authStatus.rawValue)）"]
        }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = metadataLimit
        if let start = Calendar.current.date(byAdding: .day, value: -days, to: Date()) {
            options.predicate = NSPredicate(format: "creationDate >= %@", start as NSDate)
        }
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        let count = min(assets.count, metadataLimit)

        var items: [[String: Any]] = []
        for index in 0..<count {
            let asset = assets.object(at: index)
            var item: [String: Any] = [:]
            if let date = asset.creationDate {
                item["createdAt"] = ISODate.string(date)
            }
            if let modified = asset.modificationDate {
                item["modifiedAt"] = ISODate.string(modified)
            }
            item["pixelWidth"] = asset.pixelWidth
            item["pixelHeight"] = asset.pixelHeight
            item["isFavorite"] = asset.isFavorite
            item["isScreenshot"] = asset.mediaSubtypes.contains(.photoScreenshot)
            if let location = asset.location {
                item["latitude"] = location.coordinate.latitude
                item["longitude"] = location.coordinate.longitude
            }
            if let resource = PHAssetResource.assetResources(for: asset).first {
                item["fileName"] = resource.originalFilename
                item["uti"] = resource.uniformTypeIdentifier
            }
            if index < exifLimit {
                if let data = await imageData(for: asset) {
                    let exif = exifInfo(from: data)
                    if !exif.isEmpty {
                        item["exif"] = exif
                    }
                }
            }
            items.append(item)
        }

        var result: [String: Any] = [
            "authorizationStatus": authStatus.rawValue,
            "returned": items.count,
            "items": items
        ]

        if includeThumbnails {
            var thumbnails: [[String: Any]] = []
            let limit = min(count, thumbnailLimit)
            for index in 0..<limit {
                let asset = assets.object(at: index)
                if let data = await thumbnailData(for: asset, side: 320) {
                    thumbnails.append([
                        "index": index,
                        "mimeType": "image/jpeg",
                        "base64": data.base64EncodedString()
                    ])
                }
            }
            result["thumbnails"] = thumbnails
        }

        return result
    }

    private static func imageData(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let guardFlag = ResumeGuard()
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.version = .current
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: data)
                }
            }
        }
    }

    private static func thumbnailData(for asset: PHAsset, side: CGFloat) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            let guardFlag = ResumeGuard()
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                if guardFlag.claim() {
                    continuation.resume(returning: image?.jpegData(compressionQuality: 0.6))
                }
            }
        }
    }

    private static func exifInfo(from data: Data) -> [String: Any] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) else {
            return [:]
        }
        let props = raw as NSDictionary
        var info: [String: Any] = [:]

        if let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
            if let make = tiff[kCGImagePropertyTIFFMake as String] as? String {
                info["cameraMake"] = make
            }
            if let model = tiff[kCGImagePropertyTIFFModel as String] as? String {
                info["cameraModel"] = model
            }
        }
        if let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            if let lens = exif[kCGImagePropertyExifLensModel as String] as? String {
                info["lensModel"] = lens
            }
            if let number = exif[kCGImagePropertyExifFNumber as String] as? NSNumber {
                info["fNumber"] = number.doubleValue
            }
            if let number = exif[kCGImagePropertyExifExposureTime as String] as? NSNumber {
                info["exposureTime"] = number.doubleValue
            }
            if let list = exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber], let first = list.first {
                info["iso"] = first.doubleValue
            }
        }
        if let gps = props[kCGImagePropertyGPSDictionary as String] as? [String: Any] {
            if let lat = gps[kCGImagePropertyGPSLatitude as String] as? NSNumber,
               let ref = gps[kCGImagePropertyGPSLatitudeRef as String] as? String {
                info["gpsLatitude"] = (ref.uppercased() == "S" ? -1.0 : 1.0) * lat.doubleValue
            }
            if let lon = gps[kCGImagePropertyGPSLongitude as String] as? NSNumber,
               let ref = gps[kCGImagePropertyGPSLongitudeRef as String] as? String {
                info["gpsLongitude"] = (ref.uppercased() == "W" ? -1.0 : 1.0) * lon.doubleValue
            }
        }
        return info
    }
}
