import CoreGraphics
import Foundation
import NetPluginCore

enum DisplayControlError: LocalizedError {
    case configurationUnavailable
    case configureFailed(CGError)
    case applyFailed(CGError)
    case mainDisplayDidNotChange
    case noExternalDisplay

    var errorDescription: String? {
        switch self {
        case .configurationUnavailable:
            return "无法开始显示器配置"
        case .configureFailed(let code):
            return "无法调整显示器位置（错误 \(code.rawValue)）"
        case .applyFailed(let code):
            return "显示器设置未能保存（错误 \(code.rawValue)）"
        case .mainDisplayDidNotChange:
            return "主显示器没有切换成功"
        case .noExternalDisplay:
            return "未检测到外接显示器"
        }
    }
}

struct DisplayController {
    func activeDisplays() -> [DisplayPlacement] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            return []
        }

        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else {
            return []
        }

        return ids.prefix(Int(count)).map { id in
            DisplayPlacement(
                id: id,
                identity: DisplayIdentity(
                    vendorNumber: CGDisplayVendorNumber(id),
                    modelNumber: CGDisplayModelNumber(id),
                    serialNumber: CGDisplaySerialNumber(id)
                ),
                isBuiltin: CGDisplayIsBuiltin(id) != 0,
                bounds: CGDisplayBounds(id)
            )
        }
    }

    func externalDisplay(among displays: [DisplayPlacement]) -> DisplayPlacement? {
        guard let id = DisplayArrangement.preferredExternalID(among: displays) else {
            return nil
        }
        return displays.first { $0.id == id }
    }

    /// Applies the given global origins. Returns true when at least one display
    /// was moved.
    @discardableResult
    func apply(origins: [UInt32: CGPoint]) throws -> Bool {
        let current = activeDisplays()
        guard !current.isEmpty else {
            throw DisplayControlError.configurationUnavailable
        }

        var config: CGDisplayConfigRef?
        let beginError = CGBeginDisplayConfiguration(&config)
        guard beginError == .success, let config else {
            throw DisplayControlError.configureFailed(beginError)
        }

        var changed = false
        for display in current {
            guard let origin = origins[display.id] else { continue }

            let x = Int32(origin.x.rounded())
            let y = Int32(origin.y.rounded())
            guard display.origin.x != CGFloat(x) || display.origin.y != CGFloat(y) else {
                continue
            }

            let error = CGConfigureDisplayOrigin(config, display.id, x, y)
            guard error == .success else {
                CGCancelDisplayConfiguration(config)
                throw DisplayControlError.configureFailed(error)
            }
            changed = true
        }

        guard changed else {
            CGCancelDisplayConfiguration(config)
            return false
        }

        let completeError = CGCompleteDisplayConfiguration(config, .permanently)
        guard completeError == .success else {
            throw DisplayControlError.applyFailed(completeError)
        }
        return true
    }
}
