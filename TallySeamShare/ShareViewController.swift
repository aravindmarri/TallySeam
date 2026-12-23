import SwiftUI
import UIKit

/// "Share > TallySeam". It checks and copies what was shared into the protected hand-over folder (SharedImport) and says how
/// that went. It doesn't read what is in the files, has no access to TallySeam's records and never opens TallySeam: iOS has
/// no public way for a share extension to do that, so the screen says to open it.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        // A swipe can't stop a copy halfway; Cancel can.
        isModalInPresentation = true
        model.onClose = { [weak self] isDone in
            guard let context = self?.extensionContext else { return }
            if isDone {
                context.completeRequest(returningItems: nil, completionHandler: nil)
            } else {
                context.cancelRequest(withError: CocoaError(.userCancelled))
            }
        }
        let screen = UIHostingController(rootView: ShareScreen(model: model))
        addChild(screen)
        screen.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(screen.view)
        NSLayoutConstraint.activate([
            screen.view.topAnchor.constraint(equalTo: view.topAnchor),
            screen.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            screen.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            screen.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        screen.didMove(toParent: self)
        model.start((extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] })
    }
}
