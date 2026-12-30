//  Copyright © 2019 Christian Tietze. All rights reserved. Distributed under the MIT License.
//  Copyright © 2026 Roberto Avanzi. All rights reserved. Distributed under the MIT License.

import Cocoa

/// Content of a document window: the area that utility panels dock around.
class ViewController: NSViewController {

    override func viewDidLoad() {
        super.viewDidLoad()

        // Label the content so docking is visible when panels carve out room.
        let label = NSTextField(labelWithString: "Document Area")
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }
}
