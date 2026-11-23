import SwiftUI
import UIKit
import ComposeApp

/// Hosts the shared Compose UI (`App` in composeApp).
struct ContentView: UIViewControllerRepresentable {
    let container: AppContainer

    func makeUIViewController(context: Context) -> UIViewController {
        MainViewControllerKt.MainViewController(container: container)
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
