import ARKit
import QuickLook
import UIKit

/// AR Quick Look for a character's figure: the USDZ is shown at its true size (about 18 cm)
/// so it can stand on the player's desk. On devices without AR, Quick Look falls back to its
/// own 3D object viewer automatically.
enum ARQuickLook {
    /// QLPreviewController holds its data source weakly, so the current one is kept alive here
    /// (it is tiny and simply replaced the next time a figure is shown).
    private static var activeSource: FigurePreviewSource?

    /// True when the character's model file is bundled.
    static func canShow(_ info: CharacterInfo) -> Bool {
        Catalog.shared.modelURL(info) != nil
    }

    /// Presents AR Quick Look from the top-most view controller of the foreground window.
    static func present(_ info: CharacterInfo) {
        guard let url = Catalog.shared.modelURL(info),
              let presenter = topViewController(),
              !(presenter is QLPreviewController) else { return }

        let item = ARQuickLookPreviewItem(fileAt: url)
        // Keep the real-world size: no pinch-to-scale in AR.
        item.allowsContentScaling = false

        let source = FigurePreviewSource(item: item)
        activeSource = source

        let controller = QLPreviewController()
        controller.dataSource = source
        controller.modalPresentationStyle = .fullScreen
        presenter.present(controller, animated: true)
    }

    /// The view controller currently on top: the key window of the foreground scene, then
    /// down the chain of presented controllers (SwiftUI sheets included).
    private static func topViewController() -> UIViewController? {
        let windowScenes: [UIWindowScene] = UIApplication.shared.connectedScenes.compactMap {
            (candidate: UIScene) -> UIWindowScene? in candidate as? UIWindowScene
        }
        let foreground: UIWindowScene? = windowScenes.first(where: { (candidate: UIWindowScene) -> Bool in
            candidate.activationState == .foregroundActive
        })
        guard let scene = foreground ?? windowScenes.first else { return nil }

        let window: UIWindow? = scene.keyWindow
            ?? scene.windows.first(where: { (candidate: UIWindow) -> Bool in candidate.isKeyWindow })
            ?? scene.windows.first
        var top: UIViewController? = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }
}

/// Supplies the single AR item to Quick Look. Nonisolated: it only hands back an item that
/// was created on the main actor, so it satisfies the data source protocol whatever the
/// protocol's own isolation is.
private nonisolated final class FigurePreviewSource: NSObject, QLPreviewControllerDataSource {
    private let item: ARQuickLookPreviewItem

    init(item: ARQuickLookPreviewItem) {
        self.item = item
        super.init()
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
        1
    }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
        item
    }
}
