import SwiftUI
import UIKit

struct MenuView: View {
    let ball: Int

    var body: some View {
        VStack {
            Image("Logo")
            Image("ball_\(ball)")  // the name is built when the game runs
            Image("Spin")
            Image("Trophy")
            Image(uiImage: UIImage(named: "Chalk") ?? UIImage())
        }
        .background(Color(.felt))
    }

    // An older menu showed this: Image("OldBanner")

    func introURL() -> URL? {
        Bundle.main.url(forResource: "intro", withExtension: "mp4")
    }
}
