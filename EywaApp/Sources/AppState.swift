import Observation
import SwiftUI

@Observable
final class AppState {
    var homeserverURL: String = "https://matrix.eywa.chat"
    var isSignedIn: Bool = false
    var selectedRoomID: String?
}
