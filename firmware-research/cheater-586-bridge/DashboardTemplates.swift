import Foundation

// Only the offline replay builds installation templates.
extension DashboardBridge {
    // Placeholder labels only. No historical measurements enter the persistent template.
    static func template(_ card: Card) throws -> [String: Any] {
        let id = card.id, name = card.name
        var data = Data([84, 67, 69, 49, card == .aa ? 4 : 3, 0, 0, 0])
        func label(y: UInt8, font: UInt8, text: String) {
            let bytes = Array(text.utf8)
            data.append(contentsOf: [1, 12, y, 232, 40, font, 1, 0, UInt8(bytes.count), 0])
            data.append(contentsOf: bytes)
        }
        if card == .aa {
            label(y: 10, font: 20, text: name)
            label(y: 54, font: 16, text: "--")
            label(y: 92, font: 16, text: "--")
            label(y: 140, font: 24, text: "--")
        } else {
            label(y: 14, font: 20, text: name)
            label(y: 74, font: 28, text: "--")
            label(y: 132, font: 20, text: "--")
        }
        data[6] = UInt8(data.count)
        let catalog = "https://rayneo.com/a2ui/catalogs/glasses-base/v1/catalog.json"
        let root = ["id": "root", "component": "Text", "text": "TCE1:" + data.base64EncodedString(), "variant": "caption"]
        let ui: [String: Any] = ["createSurface": ["surfaceId": id, "catalogId": catalog],
                                 "updateComponents": ["surfaceId": id, "components": [root]] as [String: Any]]
        let extra = try json(["widgetId": id, "name": name, "uiContent": ui])
        let row = ["id": id, "type": "a2ui", "name": name, "extras": String(decoding: extra, as: UTF8.self)]
        return ["cmd": "widget_install", "payload": ["data": row]]
    }
}
